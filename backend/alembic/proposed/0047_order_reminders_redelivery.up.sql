-- 0047  Reminders for confirmed orders that have not been dispatched yet, and a properly linked new delivery after a closure.   PROPOSED (not applied to any real database)
--
--   * The requirement (Master Memory Capsule 5.8) is that reminders start the day after an order is placed. A delivery exists only once the order is on a dispatch, so an order that
--     has not been dispatched had no reminder at all. These reminders live in their own table (order_reminders): no delivery is invented to carry them.
--   * An order is covered while it is CONFIRMED / INVOICED / PARTIALLY_DELIVERED and has no delivery record (other than cancelled ones). The moment it is dispatched (a delivery is created), or
--     cancelled or delivered, its open order reminders are STOPPED and the delivery's own reminders take over (its clock still starts at the order date).
--   * The rules are the delivery ones: first reminder the day after, repeat only after acknowledgement every reminders.interval_hours up to reminders.max_repeats, quiet hours and working
--     days from app_settings (PROPOSED defaults), time zone from agency_profile. Safe to run as often as you like: unique indexes + advisory lock.
--   * A delivery that was closed (or fully delivered) is never reopened. When the office puts the invoice on a new dispatch, a NEW delivery is created, linked to the old one
--     (previous_delivery_id), and carries only what was not delivered before (invoice quantity less everything already delivered). Nothing left to deliver: refused.
--   No stock, invoice or payment is touched by anything in this file.

alter table deliveries add column if not exists previous_delivery_id uuid references deliveries(id);
create index if not exists ix_deliveries_previous on deliveries (previous_delivery_id) where previous_delivery_id is not null;
alter table delivery_events drop constraint if exists delivery_events_event_check;
alter table delivery_events add constraint delivery_events_event_check check (event in ('CREATED','ASSIGNED','REASSIGNED','ATTEMPT','REVIEW_REQUIRED','REVIEW_RETRY','REVIEW_CLOSED','DISPATCH_RELEASED','CANCELLED','REMINDER_ACK','REDELIVERY_CREATED'));

-- 1. a new delivery after a closure ---------------------------------------------------------------------------------------------------------------------------
create or replace function delivery_assign(p_stop uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); s record; ex deliveries%rowtype; inv invoices%rowtype; did uuid; num text; prev uuid; made int;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can assign a delivery' using errcode = '42501'; end if;
  select di.id as stop_id, di.dispatch_id, di.invoice_id, di.customer_id, rd.salesman_id, rd.vehicle_id, rd.status as dstatus into s
    from route_dispatch_invoices di join route_dispatches rd on rd.id = di.dispatch_id where di.id = p_stop;
  if not found then raise exception 'dispatch stop not found' using errcode = 'P0002'; end if;
  if s.dstatus <> 'OUT_FOR_DELIVERY' then raise exception 'the dispatch is not out for delivery' using errcode = '55000'; end if;
  select * into inv from invoices where id = s.invoice_id for update;
  select * into ex from deliveries where invoice_id = s.invoice_id and closed_at is null and status <> 'CANCELLED' for update;
  if found then
    if ex.dispatch_invoice_id = p_stop then return ex.id; end if;                                  -- replay
    if ex.review_required then raise exception 'this invoice has a delivery that needs office review first' using errcode = '55000'; end if;
    if ex.dispatch_invoice_id is not null then raise exception 'this invoice is already on an active dispatch' using errcode = '55000'; end if;
    update deliveries set dispatch_id = s.dispatch_id, dispatch_invoice_id = p_stop, vehicle_id = s.vehicle_id, assigned_salesman_id = s.salesman_id, status = 'OUT_FOR_DELIVERY', updated_at = now() where id = ex.id;
    perform delivery_event(ex.id, 'REASSIGNED', ex.status, 'OUT_FOR_DELIVERY', actor, 'put on a new dispatch for another attempt');
    return ex.id;
  end if;
  if inv.status = 'CANCELLED' then raise exception 'a cancelled invoice cannot be delivered' using errcode = '55000'; end if;
  -- the latest earlier (closed) delivery of this invoice, if any: the new record is linked to it and the old one is left exactly as it was
  select id into prev from deliveries where invoice_id = inv.id and status <> 'CANCELLED' order by created_at desc, id desc limit 1;
  did := gen_random_uuid(); num := next_doc_number('DELIVERY');
  insert into deliveries (id, order_id, delivery_number, assigned_salesman_id, status, invoice_id, dispatch_id, dispatch_invoice_id, customer_id, vehicle_id, attempt_limit, pending_since, previous_delivery_id)
  values (did, inv.order_id, num, s.salesman_id, 'OUT_FOR_DELIVERY', inv.id, s.dispatch_id, p_stop, inv.customer_id, s.vehicle_id,
          delivery_setting_int('delivery.max_attempts', 3, 1, 10), coalesce((select created_at from orders where id = inv.order_id), inv.issued_at, now()), prev);
  -- only what has not been delivered yet (a first delivery has nothing delivered, so it carries the whole invoice)
  insert into delivery_items (delivery_id, product_id, quantity_pieces, invoice_item_id)
    select did, ii.product_id, ii.quantity_pieces - coalesce(x.done, 0), ii.id
    from invoice_items ii
    left join lateral (select sum(di.delivered_quantity_pieces) as done from delivery_items di join deliveries dl on dl.id = di.delivery_id where di.invoice_item_id = ii.id and dl.id <> did) x on true
    where ii.invoice_version_id = inv.current_version_id and ii.quantity_pieces - coalesce(x.done, 0) > 0 order by ii.line_no;
  get diagnostics made = row_count;
  if made = 0 then raise exception 'everything on this invoice has already been delivered' using errcode = '55000'; end if;
  perform delivery_event(did, 'CREATED', null, 'OUT_FOR_DELIVERY', actor, case when prev is null then null else 'a new delivery after the earlier one was closed' end);
  perform delivery_event(did, 'ASSIGNED', null, 'OUT_FOR_DELIVERY', actor, null);
  if prev is not null then perform delivery_event(did, 'REDELIVERY_CREATED', null, 'OUT_FOR_DELIVERY', actor, (select delivery_number from deliveries where id = prev)); end if;
  return did;
end $$;
grant execute on function delivery_assign(uuid) to inaivo_app;

-- 2. order reminders -------------------------------------------------------------------------------------------------------------------------------------------
create table if not exists order_reminders (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references orders(id),
  reminder_type varchar(30) not null check (reminder_type in ('FIRST_DAY','REPEAT_3H')), sequence integer not null default 1,
  scheduled_at timestamptz not null, sent_at timestamptz, acknowledged_by uuid references users(id), acknowledged_at timestamptz,
  status varchar(30) not null default 'SENT' check (status in ('SCHEDULED','SENT','ACKNOWLEDGED','STOPPED'))
);
create unique index if not exists uq_order_reminder_seq on order_reminders (order_id, sequence) where status <> 'STOPPED';
create unique index if not exists uq_order_reminder_first on order_reminders (order_id) where reminder_type = 'FIRST_DAY' and status <> 'STOPPED';
create index if not exists ix_order_reminders_open on order_reminders (status, order_id);
alter table order_reminders enable row level security;   -- not forced: the SECURITY DEFINER functions (owner) write, the app role can only read
drop policy if exists staff_read on order_reminders;
create policy staff_read on order_reminders for select to inaivo_app using (app_is_staff());
revoke insert, update, delete on order_reminders from inaivo_app;
grant select on order_reminders to inaivo_app;

-- is this order one that is waiting to be dispatched? (confirmed, alive, and no delivery record other than cancelled ones)
create or replace function order_awaits_dispatch(p_order uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from orders o where o.id = p_order and o.status in ('CONFIRMED','INVOICED','PARTIALLY_DELIVERED')
                 and not exists (select 1 from deliveries d where d.order_id = o.id and d.status <> 'CANCELLED')
                 -- an order whose every invoice was cancelled has nothing dispatchable: the office must decide (re-bill or cancel the order), so a dispatch reminder would be wrong
                 and not (exists (select 1 from invoices i where i.order_id = o.id) and not exists (select 1 from invoices i where i.order_id = o.id and i.status <> 'CANCELLED')))
$$;

create or replace function order_notify_staff(p_order uuid, p_title text, p_body text, p_dedupe text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
  select u.id, p_title, p_body, 'DELIVERY_REMINDER', 'ORDER', p_order, p_dedupe from users u
  where u.role in ('ADMIN','OFFICE_STAFF') and u.status = 'ACTIVE' and app_setting('notifications.delivery_reminder', 'true'::jsonb) <> 'false'::jsonb
  on conflict do nothing
$$;

-- stop an order's open reminders as soon as it is dispatched, cancelled or delivered
create or replace function order_reminders_stop_on_delivery() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if new.order_id is not null then update order_reminders set status = 'STOPPED' where order_id = new.order_id and status in ('SCHEDULED','SENT','ACKNOWLEDGED'); end if;
  return new;
end $$;
drop trigger if exists trg_order_reminders_stop_delivery on deliveries;
create trigger trg_order_reminders_stop_delivery after insert on deliveries for each row execute function order_reminders_stop_on_delivery();

create or replace function order_reminders_stop_on_status() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if new.status in ('CANCELLED','DELIVERED') and old.status is distinct from new.status then
    update order_reminders set status = 'STOPPED' where order_id = new.id and status in ('SCHEDULED','SENT','ACKNOWLEDGED'); end if;
  return new;
end $$;
drop trigger if exists trg_order_reminders_stop_status on orders;
create trigger trg_order_reminders_stop_status after update of status on orders for each row execute function order_reminders_stop_on_status();

create or replace function order_reminder_ack(p_order uuid, p_now timestamptz default now()) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r order_reminders%rowtype;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can acknowledge a reminder' using errcode = '42501'; end if;
  select * into r from order_reminders where order_id = p_order and status = 'SENT' order by sequence desc limit 1 for update;
  if not found then raise exception 'there is no open reminder for this order' using errcode = '55000'; end if;
  update order_reminders set status = 'ACKNOWLEDGED', acknowledged_by = actor, acknowledged_at = p_now where id = r.id;
  return r.id;
end $$;

-- Creates the order reminders due at p_now and returns how many (same rules and settings as delivery_reminders_run).
create or replace function order_reminders_run(p_now timestamptz default now()) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare tz text := coalesce(nullif((select timezone from agency_profile limit 1), ''), 'Asia/Kolkata'); loc timestamp; lt time; qs time; qe time; wd jsonb; interval_h int; maxr int; o record; made int := 0; lastat timestamptz; seq int; rid uuid; quiet boolean;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('order_reminders_run', 0)) then return 0; end if;
  update order_reminders r set status = 'STOPPED' where r.status in ('SCHEDULED','SENT','ACKNOWLEDGED') and not order_awaits_dispatch(r.order_id);   -- never keep nagging about an order that moved on
  begin loc := p_now at time zone tz; exception when others then tz := 'Asia/Kolkata'; loc := p_now at time zone tz; end;
  lt := loc::time;
  begin qs := (app_setting('reminders.quiet_start', '"21:00"'::jsonb) #>> '{}')::time; qe := (app_setting('reminders.quiet_end', '"08:00"'::jsonb) #>> '{}')::time; exception when others then qs := '21:00'; qe := '08:00'; end;
  wd := app_setting('reminders.working_days', '[1,2,3,4,5,6]'::jsonb);
  if jsonb_typeof(wd) <> 'array' or not (wd @> to_jsonb(extract(isodow from loc)::int)) then return 0; end if;
  quiet := case when qs = qe then false when qs < qe then lt >= qs and lt < qe else lt >= qs or lt < qe end;
  if quiet then return 0; end if;
  interval_h := delivery_setting_int('reminders.interval_hours', 3, 1, 24);
  maxr := delivery_setting_int('reminders.max_repeats', 20, 1, 200);
  for o in select x.id, x.order_number, x.created_at from orders x where order_awaits_dispatch(x.id) order by x.id loop
    if (loc::date) < ((o.created_at at time zone tz)::date + 1) then continue; end if;                                -- the first reminder is the day after the order was placed
    if not exists (select 1 from order_reminders r where r.order_id = o.id and r.status <> 'STOPPED') then
      insert into order_reminders (order_id, reminder_type, scheduled_at, sent_at, status, sequence) values (o.id, 'FIRST_DAY', p_now, p_now, 'SENT', 1) returning id into rid;
      perform order_notify_staff(o.id, 'Order not dispatched yet', concat(o.order_number, ' has not been put on a dispatch yet. Please acknowledge it.'), 'ord-rem:' || rid);
      made := made + 1; continue;
    end if;
    if exists (select 1 from order_reminders r where r.order_id = o.id and r.status = 'ACKNOWLEDGED') or exists (select 1 from order_reminders r where r.order_id = o.id and r.status = 'SENT' and r.sequence > 1) then
      select max(greatest(coalesce(r.sent_at, 'epoch'), coalesce(r.acknowledged_at, 'epoch'))), max(r.sequence) into lastat, seq from order_reminders r where r.order_id = o.id and r.status <> 'STOPPED';
      if seq <= maxr and p_now >= lastat + make_interval(hours => interval_h) then
        insert into order_reminders (order_id, reminder_type, scheduled_at, sent_at, status, sequence) values (o.id, 'REPEAT_3H', p_now, p_now, 'SENT', seq + 1) returning id into rid;
        perform order_notify_staff(o.id, 'Order not dispatched yet', concat(o.order_number, ' is still not dispatched (reminder ', seq + 1, ').'), 'ord-rem:' || rid);
        made := made + 1;
      end if;
    end if;
  end loop;
  return made;
end $$;

do $$ declare f text; begin
  foreach f in array array['order_awaits_dispatch(uuid)','order_notify_staff(uuid,text,text,text)','order_reminder_ack(uuid,timestamptz)','order_reminders_run(timestamptz)','delivery_assign(uuid)'] loop
    execute format('revoke execute on function %s from public', f);
  end loop; end $$;
grant execute on function order_awaits_dispatch(uuid), order_reminder_ack(uuid, timestamptz), order_reminders_run(timestamptz), delivery_assign(uuid) to inaivo_app;

-- function privileges (hardening): every function this migration creates or replaces is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['delivery_assign', 'order_awaits_dispatch', 'order_notify_staff', 'order_reminder_ack', 'order_reminders_run', 'order_reminders_stop_on_delivery', 'order_reminders_stop_on_status']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
