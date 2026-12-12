-- 0044_delivery_workflow (Deliveries): per-stop delivery records, attempts, outcomes, office review, reminders.  NOT applied to production.
-- Idempotent (safe to run twice). Additive: no invoice, order, stock, payment or dispatch row is changed.
--   * A delivery is one invoice stop on a route dispatch (deliveries.dispatch_invoice_id is unique); its attempts are append-only (delivery_attempts + items); every status
--     change is an append-only event (delivery_events). A failed delivery can be attempted again; the attempt limit comes from app_settings ('delivery.max_attempts', default 3);
--     after the last failed attempt the office must review it.
--   * STOCK: an order's stock leaves at order_fulfil (unchanged); a delivery NEVER posts stock for an order-linked invoice. For a MANUAL invoice the only stock path is
--     delivery_record(), only when app_settings 'delivery.stock_posting' is true (default OFF), once per attempt line (unique ledger reference), refused on negative stock.
--   * Reminders are produced by delivery_reminders_run(); the schedule lives outside this file (0044_delivery_reminders_schedule.sql / the admin "run now" endpoint).

-- 0. settings reader ------------------------------------------------------------------------------------------------------------------------------------
create or replace function app_setting(p_key text, p_default jsonb) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select nullif(setting_value, 'null'::jsonb) from app_settings where setting_key = p_key), p_default)
$$;

-- 1. deliveries: one record per invoice stop ----------------------------------------------------------------------------------------------------------
alter table deliveries alter column order_id drop not null;       -- a manual invoice has no order
alter table deliveries
  add column if not exists invoice_id uuid references invoices (id),
  add column if not exists dispatch_id uuid references route_dispatches (id),
  add column if not exists dispatch_invoice_id uuid references route_dispatch_invoices (id),
  add column if not exists customer_id uuid references customers (id),
  add column if not exists vehicle_id uuid references vehicles (id),
  add column if not exists attempts_used integer not null default 0 check (attempts_used >= 0),
  add column if not exists attempt_limit integer not null default 3 check (attempt_limit between 1 and 10),
  add column if not exists review_required boolean not null default false,
  add column if not exists review_note text,
  add column if not exists pending_since timestamptz,
  add column if not exists closed_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();
alter table deliveries drop constraint if exists ck_delivery_closed;
alter table deliveries add constraint ck_delivery_closed check (closed_at is null or status in ('DELIVERED','PARTIALLY_DELIVERED','FAILED','CANCELLED'));
create unique index if not exists uq_delivery_dispatch_stop on deliveries (dispatch_invoice_id) where dispatch_invoice_id is not null;
create unique index if not exists uq_delivery_open_invoice on deliveries (invoice_id) where invoice_id is not null and closed_at is null and status <> 'CANCELLED';
create index if not exists ix_delivery_salesman on deliveries (assigned_salesman_id, status);
create index if not exists ix_delivery_customer on deliveries (customer_id);
create index if not exists ix_delivery_dispatch on deliveries (dispatch_id);
create index if not exists ix_delivery_vehicle on deliveries (vehicle_id);

alter table delivery_items add column if not exists invoice_item_id uuid references invoice_items (id);
create unique index if not exists uq_delivery_item_line on delivery_items (delivery_id, invoice_item_id) where invoice_item_id is not null;
create index if not exists ix_delivery_item_invoice_item on delivery_items (invoice_item_id);

-- 2. history -----------------------------------------------------------------------------------------------------------------------------------------------
create table if not exists delivery_attempts (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references deliveries (id),
  attempt_no integer not null check (attempt_no >= 1),
  outcome varchar(10) not null check (outcome in ('DELIVERED','PARTIAL','FAILED')),
  reason text,
  dispatch_id uuid references route_dispatches (id),
  recorded_by uuid not null references users (id),
  client_key varchar(100) not null,
  recorded_at timestamptz not null default clock_timestamp(),
  unique (delivery_id, attempt_no)
);
create unique index if not exists uq_delivery_attempt_key on delivery_attempts (recorded_by, client_key);
create table if not exists delivery_attempt_items (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null references delivery_attempts (id),
  delivery_item_id uuid not null references delivery_items (id),
  delivered_pieces bigint not null default 0 check (delivered_pieces >= 0),
  returned_pieces bigint not null default 0 check (returned_pieces >= 0),
  stock_posted boolean not null default false,
  unique (attempt_id, delivery_item_id)
);
create table if not exists delivery_events (
  id uuid primary key default gen_random_uuid(),
  delivery_id uuid not null references deliveries (id),
  event varchar(30) not null check (event in ('CREATED','ASSIGNED','REASSIGNED','ATTEMPT','REVIEW_REQUIRED','REVIEW_RETRY','REVIEW_CLOSED','DISPATCH_RELEASED','CANCELLED','REMINDER_ACK')),
  from_status varchar(30),
  to_status varchar(30),
  actor_id uuid references users (id),
  note text,
  created_at timestamptz not null default clock_timestamp()
);
create index if not exists ix_delivery_events on delivery_events (delivery_id, created_at);
create index if not exists ix_delivery_attempts on delivery_attempts (delivery_id, attempt_no);
create index if not exists ix_delivery_attempt_dispatch on delivery_attempts (dispatch_id);
create index if not exists ix_delivery_attempt_item_item on delivery_attempt_items (delivery_item_id);
create index if not exists ix_delivery_events_actor on delivery_events (actor_id);

create or replace function delivery_history_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin raise exception 'delivery history is append-only' using errcode = '55000'; end $$;
drop trigger if exists trg_delivery_attempts_append_only on delivery_attempts;
create trigger trg_delivery_attempts_append_only before update or delete on delivery_attempts for each row execute function delivery_history_guard();
drop trigger if exists trg_delivery_attempt_items_append_only on delivery_attempt_items;
create or replace function delivery_attempt_item_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin   -- the only allowed change: marking a line as posted to stock, once, in the same transaction that wrote it
  if tg_op = 'UPDATE' and old.stock_posted = false and new.stock_posted = true and (new.id, new.attempt_id, new.delivery_item_id, new.delivered_pieces, new.returned_pieces) = (old.id, old.attempt_id, old.delivery_item_id, old.delivered_pieces, old.returned_pieces) then
    return new;
  end if;
  raise exception 'delivery history is append-only' using errcode = '55000';
end $$;
create trigger trg_delivery_attempt_items_append_only before update or delete on delivery_attempt_items for each row execute function delivery_attempt_item_guard();
drop trigger if exists trg_delivery_events_append_only on delivery_events;
create trigger trg_delivery_events_append_only before update or delete on delivery_events for each row execute function delivery_history_guard();

-- 3. reminders: one first reminder per delivery cycle, numbered repeats ------------------------------------------------------------------------------
alter table delivery_reminders add column if not exists sequence integer not null default 1;
create unique index if not exists uq_delivery_reminder_seq on delivery_reminders (delivery_id, sequence) where status <> 'STOPPED';
create unique index if not exists uq_delivery_reminder_first on delivery_reminders (delivery_id) where reminder_type = 'FIRST_DAY' and status <> 'STOPPED';

create or replace function stop_reminders_on_delivery() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if (new.status in ('DELIVERED','CANCELLED') and old.status is distinct from new.status) or (new.closed_at is not null and old.closed_at is null) or (new.review_required and not old.review_required) then
    update delivery_reminders set status = 'STOPPED' where delivery_id = new.id and status in ('SCHEDULED','SENT','ACKNOWLEDGED');
  end if;
  return new;
end $$;
drop trigger if exists trg_stop_reminders on deliveries;
create trigger trg_stop_reminders after update on deliveries for each row execute function stop_reminders_on_delivery();   -- also fires when review starts or the delivery closes

-- 4. status transitions the workflow uses ---------------------------------------------------------------------------------------------------------------
insert into status_transitions (entity, from_status, to_status) values
  ('delivery','FAILED','DELIVERED'), ('delivery','FAILED','PARTIALLY_DELIVERED'), ('delivery','FAILED','OUT_FOR_DELIVERY'),
  ('delivery','PARTIALLY_DELIVERED','OUT_FOR_DELIVERY'), ('delivery','OUT_FOR_DELIVERY','CANCELLED')
on conflict do nothing;

-- 5. the single stock rule: one posting per attempt line, never twice, never negative ------------------------------------------------------------
create unique index if not exists uq_sm_invoice_delivery_once on stock_movements (reference_type, reference_id, product_id, stock_location_id) where movement_type = 'SALE_INVOICE_OUT';

drop policy if exists staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE',
   'SALE_OUT','SALE_ORDER_OUT','RETURN_IN','SALE_INVOICE_OUT'));   -- only delivery_record() may write it

-- 6. helpers -----------------------------------------------------------------------------------------------------------------------------------------------
create or replace function delivery_event(p_delivery uuid, p_event text, p_from text, p_to text, p_actor uuid, p_note text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into delivery_events (delivery_id, event, from_status, to_status, actor_id, note) values (p_delivery, p_event, p_from, p_to, p_actor, p_note)
$$;

create or replace function delivery_notify_staff(p_delivery uuid, p_type text, p_title text, p_body text, p_dedupe text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
  select u.id, p_title, p_body, p_type, 'DELIVERY', p_delivery, p_dedupe from users u where u.role in ('ADMIN','OFFICE_STAFF') and u.status = 'ACTIVE'
  on conflict do nothing
$$;

create or replace function delivery_setting_int(p_key text, p_default int, p_min int, p_max int) returns int language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v text := app_setting(p_key, to_jsonb(p_default)) #>> '{}'; n int;
begin
  begin n := v::int; exception when others then return p_default; end;
  return least(greatest(n, p_min), p_max);
end $$;

-- what a salesman may see about the shop and invoice of HIS delivery, although the shop is not on his own route list (customers and invoices are otherwise route-scoped)
create or replace function delivery_context(p_delivery uuid) returns table (customer_id uuid, shop_name varchar, owner_name varchar, phone varchar, address text, invoice_number varchar, invoice_source varchar)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select c.id, c.shop_name, c.owner_name, c.phone, c.address, i.invoice_number, i.source_type
  from deliveries d join customers c on c.id = d.customer_id left join invoices i on i.id = d.invoice_id
  where d.id = p_delivery and (app_is_staff() or d.assigned_salesman_id = app_user_id())
$$;

-- 7. create / re-assign a delivery when an invoice is put on a dispatch (staff only; called by the dispatch service in the same transaction) -------------
create or replace function delivery_assign(p_stop uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); s record; ex deliveries%rowtype; inv invoices%rowtype; did uuid; num text;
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
  did := gen_random_uuid(); num := next_doc_number('DELIVERY');
  insert into deliveries (id, order_id, delivery_number, assigned_salesman_id, status, invoice_id, dispatch_id, dispatch_invoice_id, customer_id, vehicle_id, attempt_limit, pending_since)
  values (did, inv.order_id, num, s.salesman_id, 'OUT_FOR_DELIVERY', inv.id, s.dispatch_id, p_stop, inv.customer_id, s.vehicle_id,
          delivery_setting_int('delivery.max_attempts', 3, 1, 10), coalesce((select created_at from orders where id = inv.order_id), inv.issued_at, now()));
  insert into delivery_items (delivery_id, product_id, quantity_pieces, invoice_item_id)
    select did, ii.product_id, ii.quantity_pieces, ii.id from invoice_items ii where ii.invoice_version_id = inv.current_version_id and ii.quantity_pieces > 0 order by ii.line_no;
  perform delivery_event(did, 'CREATED', null, 'OUT_FOR_DELIVERY', actor, null);
  perform delivery_event(did, 'ASSIGNED', null, 'OUT_FOR_DELIVERY', actor, null);
  return did;
end $$;

-- 8. record one attempt (the assigned salesman, or office/admin on his behalf) -------------------------------------------------------------------------
create or replace function delivery_record(p_delivery uuid, p_key text, p_outcome text, p_reason text, p_lines jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); k text := nullif(btrim(coalesce(p_key, '')), ''); why text := nullif(btrim(coalesce(p_reason, '')), '');
        d deliveries%rowtype; ex delivery_attempts%rowtype; inv invoices%rowtype; stp route_dispatch_invoices%rowtype; rd route_dispatches%rowtype;
        aid uuid := gen_random_uuid(); it record; wd bigint; wr bigint; ai uuid; qty bigint; del bigint; ret bigint; outst bigint; closing boolean; lim_hit boolean; ns text; loc uuid; cu uuid; on_behalf boolean;
begin
  if actor is null or app_role() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if p_outcome is null or p_outcome not in ('DELIVERED','PARTIAL','FAILED') then raise exception 'choose delivered, partly delivered or failed' using errcode = '22023'; end if;
  if k is null then raise exception 'an idempotency key is required' using errcode = '22023'; end if;
  select * into ex from delivery_attempts where recorded_by = actor and client_key = k;
  if found then
    if ex.delivery_id <> p_delivery or ex.outcome <> p_outcome then raise exception 'this idempotency key was already used for a different attempt' using errcode = '55000'; end if;
    return ex.id;                                                                                   -- replay: nothing is recorded or posted twice
  end if;
  select * into d from deliveries where id = p_delivery for update;
  if not found then raise exception 'delivery not found' using errcode = 'P0002'; end if;
  if not app_is_staff() and (app_role() <> 'SALESMAN' or d.assigned_salesman_id is distinct from actor) then raise exception 'this delivery is not assigned to you' using errcode = '42501'; end if;
  on_behalf := app_is_staff() and d.assigned_salesman_id is distinct from actor;
  if d.closed_at is not null or d.status in ('DELIVERED','CANCELLED') then raise exception 'this delivery is already %', lower(replace(d.status, '_', ' ')) using errcode = '55000'; end if;
  if d.review_required then raise exception 'this delivery needs office review before another attempt' using errcode = '55000'; end if;
  if d.attempts_used >= d.attempt_limit then raise exception 'the maximum number of attempts was used; the office must review this delivery' using errcode = '55000'; end if;
  select * into stp from route_dispatch_invoices where id = d.dispatch_invoice_id;
  select * into rd from route_dispatches where id = stp.dispatch_id;
  if d.dispatch_invoice_id is null or stp.state <> 'OUT_FOR_DELIVERY' or rd.status <> 'OUT_FOR_DELIVERY' then raise exception 'this delivery is not on an active dispatch' using errcode = '55000'; end if;
  select * into inv from invoices where id = d.invoice_id for update;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') then raise exception 'the invoice is %; it cannot be delivered', lower(inv.status) using errcode = '55000'; end if;
  if p_outcome <> 'DELIVERED' and why is null then raise exception 'a reason is required for a partial or failed delivery' using errcode = '22023'; end if;
  if p_outcome = 'PARTIAL' and exists (select 1 from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) x where not exists (select 1 from delivery_items di where di.id = (x ->> 'itemId')::uuid and di.delivery_id = d.id)) then
    raise exception 'a line is not part of this delivery' using errcode = '22023'; end if;
  insert into delivery_attempts (id, delivery_id, attempt_no, outcome, reason, dispatch_id, recorded_by, client_key) values (aid, d.id, d.attempts_used + 1, p_outcome, why, d.dispatch_id, actor, k);
  for it in select di.id, di.product_id, di.quantity_pieces - di.delivered_quantity_pieces - di.returned_quantity_pieces as outstanding from delivery_items di where di.delivery_id = d.id order by di.id for update loop
    wd := 0; wr := 0;
    if p_outcome = 'DELIVERED' then wd := it.outstanding;
    elsif p_outcome = 'PARTIAL' then
      select coalesce(sum((x ->> 'delivered')::bigint), 0), coalesce(sum((x ->> 'returned')::bigint), 0) into wd, wr from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) x where (x ->> 'itemId')::uuid = it.id;
    end if;
    if wd < 0 or wr < 0 then raise exception 'quantities cannot be negative' using errcode = '22023'; end if;
    if wd + wr > it.outstanding then raise exception 'more than the quantity still to deliver on a line' using errcode = '22023'; end if;
    if wd + wr = 0 then continue; end if;
    ai := gen_random_uuid();
    insert into delivery_attempt_items (id, attempt_id, delivery_item_id, delivered_pieces, returned_pieces) values (ai, aid, it.id, wd, wr);
    update delivery_items set delivered_quantity_pieces = delivered_quantity_pieces + wd, returned_quantity_pieces = returned_quantity_pieces + wr where id = it.id;
    if wr > 0 and why is null then raise exception 'a reason is required when goods come back' using errcode = '22023'; end if;
  end loop;
  select coalesce(sum(quantity_pieces), 0), coalesce(sum(delivered_quantity_pieces), 0), coalesce(sum(returned_quantity_pieces), 0) into qty, del, ret from delivery_items where delivery_id = d.id;
  if p_outcome = 'PARTIAL' and not exists (select 1 from delivery_attempt_items where attempt_id = aid and delivered_pieces > 0) then raise exception 'enter what was delivered, or record a failed delivery' using errcode = '22023'; end if;
  if p_outcome = 'PARTIAL' and not exists (select 1 from delivery_attempt_items where attempt_id = aid) then raise exception 'enter the quantities' using errcode = '22023'; end if;
  outst := qty - del - ret;
  closing := outst = 0;
  ns := case when del = qty then 'DELIVERED' when del > 0 then 'PARTIALLY_DELIVERED' else 'FAILED' end;
  lim_hit := not closing and d.attempts_used + 1 >= d.attempt_limit;
  -- the one stock rule: a MANUAL invoice posts what was delivered, from the dispatch vehicle, once per attempt line, and only when the setting is on (default off)
  if inv.source_type = 'MANUAL' and inv.order_id is null and app_setting('delivery.stock_posting', 'false'::jsonb) = 'true'::jsonb and exists (select 1 from delivery_attempt_items where attempt_id = aid and delivered_pieces > 0) then
    select sl.id into loc from stock_locations sl where sl.vehicle_id = d.vehicle_id and sl.active;
    if loc is null then raise exception 'the dispatch vehicle has no stock location; the delivery cannot post stock' using errcode = '55000'; end if;
    for it in select ai2.id, di.product_id, ai2.delivered_pieces from delivery_attempt_items ai2 join delivery_items di on di.id = ai2.delivery_item_id where ai2.attempt_id = aid and ai2.delivered_pieces > 0 order by ai2.id loop
      perform inv_post(it.product_id, loc, 'SALE_INVOICE_OUT', -it.delivered_pieces, 'INVOICE_DELIVERY', it.id, null, actor, null);
      update delivery_attempt_items set stock_posted = true where id = it.id;
    end loop;
  end if;
  update deliveries set status = ns, attempts_used = d.attempts_used + 1, review_required = lim_hit, updated_at = now(),
         closed_at = case when closing then now() else null end, delivered_at = case when ns = 'DELIVERED' then now() else delivered_at end where id = d.id;
  if closing then update route_dispatch_invoices set state = case when del > 0 then 'DELIVERED' else 'RELEASED' end where id = d.dispatch_invoice_id; end if;
  perform delivery_event(d.id, 'ATTEMPT', d.status, ns, actor, concat('attempt ', d.attempts_used + 1, ': ', lower(p_outcome), coalesce(' - ' || why, ''), case when on_behalf then ' (recorded by the office)' else '' end));
  if lim_hit then
    perform delivery_event(d.id, 'REVIEW_REQUIRED', ns, ns, actor, concat('attempt limit of ', d.attempt_limit, ' reached'));
    perform delivery_notify_staff(d.id, 'DELIVERY_REVIEW', 'Delivery needs review', concat(d.delivery_number, ' used all ', d.attempt_limit, ' attempts and is not complete.'), 'dlv-review:' || d.id || ':' || (d.attempts_used + 1));
  elsif p_outcome = 'FAILED' then
    perform delivery_notify_staff(d.id, 'DELIVERY_FAILED', 'Delivery attempt failed', concat(d.delivery_number, ' attempt ', d.attempts_used + 1, ' failed: ', why), 'dlv-failed:' || aid);
  end if;
  select user_id into cu from customers where id = d.customer_id;
  if cu is not null and (closing or p_outcome in ('PARTIAL', 'DELIVERED')) then
    insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
    values (cu, case when ns = 'DELIVERED' then 'Your order was delivered' else 'Part of your order was delivered' end, concat('Delivery ', d.delivery_number, ' - ', replace(lower(ns), '_', ' '), '.'), 'DELIVERY_UPDATE', 'DELIVERY', d.id, 'dlv-cust:' || aid) on conflict do nothing;
  end if;
  return aid;
end $$;

-- 9. office review after the attempt limit -----------------------------------------------------------------------------------------------------------
create or replace function delivery_review(p_delivery uuid, p_decision text, p_note text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); note text := nullif(btrim(coalesce(p_note, '')), ''); d deliveries%rowtype; del bigint; ns text; extra int := delivery_setting_int('delivery.review_extra_attempts', 1, 1, 5);
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can review a delivery' using errcode = '42501'; end if;
  if p_decision is null or p_decision not in ('RETRY','CLOSE') then raise exception 'choose another attempt or close the delivery' using errcode = '22023'; end if;
  if note is null then raise exception 'a note is required for the review' using errcode = '22023'; end if;
  select * into d from deliveries where id = p_delivery for update;
  if not found then raise exception 'delivery not found' using errcode = 'P0002'; end if;
  if not d.review_required or d.closed_at is not null then raise exception 'this delivery is not waiting for review' using errcode = '55000'; end if;
  if p_decision = 'RETRY' then
    update deliveries set review_required = false, review_note = note, attempt_limit = d.attempts_used + extra, updated_at = now() where id = d.id;
    perform delivery_event(d.id, 'REVIEW_RETRY', d.status, d.status, actor, note);
  else
    select coalesce(sum(delivered_quantity_pieces), 0) into del from delivery_items where delivery_id = d.id;
    ns := case when del > 0 then 'PARTIALLY_DELIVERED' else 'FAILED' end;
    update delivery_items set returned_quantity_pieces = quantity_pieces - delivered_quantity_pieces where delivery_id = d.id;       -- what was not delivered is closed as returned / unfulfilled
    update deliveries set status = ns, review_required = false, review_note = note, closed_at = now(), updated_at = now() where id = d.id;
    if d.dispatch_invoice_id is not null then update route_dispatch_invoices set state = case when del > 0 then 'DELIVERED' else 'RELEASED' end where id = d.dispatch_invoice_id; end if;
    perform delivery_event(d.id, 'REVIEW_CLOSED', d.status, ns, actor, note);
  end if;
  return d.id;
end $$;

-- 10. dispatch completion / cancellation keep deliveries and stops consistent ----------------------------------------------------------------------
create or replace function delivery_dispatch_close(p_dispatch uuid, p_mode text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); d record; n int;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can close a dispatch' using errcode = '42501'; end if;
  if p_mode not in ('COMPLETE','CANCEL') then raise exception 'unknown mode' using errcode = '22023'; end if;
  if p_mode = 'COMPLETE' then
    select count(*) into n from deliveries dl join route_dispatch_invoices di on di.id = dl.dispatch_invoice_id where di.dispatch_id = p_dispatch and di.state = 'OUT_FOR_DELIVERY' and dl.closed_at is null and dl.attempts_used = 0;
    if n > 0 then raise exception '% stop(s) have no delivery outcome yet; record each one, or cancel the dispatch', n using errcode = '55000'; end if;
  end if;
  for d in select dl.id, dl.status, dl.attempts_used, dl.closed_at, dl.dispatch_invoice_id from deliveries dl join route_dispatch_invoices di on di.id = dl.dispatch_invoice_id where di.dispatch_id = p_dispatch and di.state = 'OUT_FOR_DELIVERY' and dl.closed_at is null order by dl.id for update of dl loop
    if p_mode = 'CANCEL' and d.attempts_used = 0 then
      update deliveries set status = 'CANCELLED', closed_at = now(), dispatch_invoice_id = null, updated_at = now() where id = d.id;
      perform delivery_event(d.id, 'CANCELLED', d.status, 'CANCELLED', actor, 'the dispatch was cancelled before any attempt');
    else
      update deliveries set dispatch_invoice_id = null, updated_at = now() where id = d.id;                      -- an unfinished delivery keeps its history and waits for the next dispatch
      perform delivery_event(d.id, 'DISPATCH_RELEASED', d.status, d.status, actor, case when p_mode = 'CANCEL' then 'the dispatch was cancelled' else 'the dispatch was completed with this delivery unfinished' end);
    end if;
  end loop;
  -- stops: delivered if their delivery delivered something (set at the outcome); the rest go back to the pool. A legacy stop with no delivery record keeps the old rule.
  update route_dispatch_invoices di set state = case when p_mode = 'COMPLETE' and not exists (select 1 from deliveries dl where dl.invoice_id = di.invoice_id and dl.dispatch_id = di.dispatch_id) then 'DELIVERED' else 'RELEASED' end
   where di.dispatch_id = p_dispatch and di.state = 'OUT_FOR_DELIVERY';
end $$;

-- 11. an invoice cannot be cancelled once goods were delivered; otherwise its open delivery is cancelled with it -----------------------------------------
create or replace function delivery_on_invoice_cancel() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare d record;
begin
  if new.status = 'CANCELLED' and old.status is distinct from 'CANCELLED' then
    if exists (select 1 from deliveries dl join delivery_items di on di.delivery_id = dl.id where dl.invoice_id = new.id and dl.status <> 'CANCELLED' and di.delivered_quantity_pieces > 0) then
      raise exception 'this invoice has delivered goods; it cannot be cancelled' using errcode = '55000'; end if;
    for d in select id, status, dispatch_invoice_id from deliveries where invoice_id = new.id and closed_at is null and status <> 'CANCELLED' loop
      update deliveries set status = 'CANCELLED', closed_at = now(), dispatch_invoice_id = null, updated_at = now() where id = d.id;
      if d.dispatch_invoice_id is not null then update route_dispatch_invoices set state = 'RELEASED' where id = d.dispatch_invoice_id and state = 'OUT_FOR_DELIVERY'; end if;
      perform delivery_event(d.id, 'CANCELLED', d.status, 'CANCELLED', app_user_id(), 'the invoice was cancelled');
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists trg_delivery_invoice_cancel on invoices;
create trigger trg_delivery_invoice_cancel before update of status on invoices for each row execute function delivery_on_invoice_cancel();

-- 12. reminders --------------------------------------------------------------------------------------------------------------------------------------------
drop function if exists delivery_reminder_ack(uuid);   -- earlier draft signature
create or replace function delivery_reminder_ack(p_delivery uuid, p_now timestamptz default now()) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r delivery_reminders%rowtype;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can acknowledge a reminder' using errcode = '42501'; end if;
  select * into r from delivery_reminders where delivery_id = p_delivery and status = 'SENT' order by sequence desc limit 1 for update;
  if not found then raise exception 'there is no open reminder for this delivery' using errcode = '55000'; end if;
  update delivery_reminders set status = 'ACKNOWLEDGED', acknowledged_by = actor, acknowledged_at = p_now where id = r.id;
  perform delivery_event(p_delivery, 'REMINDER_ACK', null, null, actor, 'seen and taken responsibility (not delivered)');
  return r.id;
end $$;

-- Creates the reminders that are due at p_now and returns how many. Safe to call as often as you like: a due reminder is created once (unique indexes), two overlapping
-- runs cannot both create it (advisory lock), and nothing is created in quiet hours or on a non-working day. Everything is read from app_settings:
--   agency.timezone (Asia/Kolkata), reminders.quiet_start / reminders.quiet_end ("21:00"/"08:00"), reminders.working_days (ISO weekdays, default 1-6),
--   reminders.interval_hours (3), reminders.max_repeats (20).  First reminder: the day after the delivery became pending. Repeats: only after the office acknowledged.
create or replace function delivery_reminders_run(p_now timestamptz default now()) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare tz text := coalesce(nullif(app_setting('agency.timezone', '"Asia/Kolkata"'::jsonb) #>> '{}', ''), 'Asia/Kolkata'); loc timestamp; lt time; qs time; qe time; wd jsonb; interval_h int; maxr int; d record; made int := 0; lastat timestamptz; seq int; rid uuid; quiet boolean;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('delivery_reminders_run', 0)) then return 0; end if;
  begin loc := p_now at time zone tz; exception when others then tz := 'Asia/Kolkata'; loc := p_now at time zone tz; end;
  lt := loc::time;
  begin qs := (app_setting('reminders.quiet_start', '"21:00"'::jsonb) #>> '{}')::time; qe := (app_setting('reminders.quiet_end', '"08:00"'::jsonb) #>> '{}')::time; exception when others then qs := '21:00'; qe := '08:00'; end;
  wd := app_setting('reminders.working_days', '[1,2,3,4,5,6]'::jsonb);
  if jsonb_typeof(wd) <> 'array' or not (wd @> to_jsonb(extract(isodow from loc)::int)) then return 0; end if;       -- not a working day
  quiet := case when qs = qe then false when qs < qe then lt >= qs and lt < qe else lt >= qs or lt < qe end;
  if quiet then return 0; end if;
  interval_h := delivery_setting_int('reminders.interval_hours', 3, 1, 24);
  maxr := delivery_setting_int('reminders.max_repeats', 20, 1, 200);
  for d in select dl.id, dl.delivery_number, dl.pending_since from deliveries dl
            where dl.closed_at is null and dl.status not in ('DELIVERED','CANCELLED') and not dl.review_required and dl.pending_since is not null order by dl.id loop
    if (loc::date) < ((d.pending_since at time zone tz)::date + 1) then continue; end if;                                -- the first reminder is the day after
    if not exists (select 1 from delivery_reminders r where r.delivery_id = d.id and r.status <> 'STOPPED') then
      insert into delivery_reminders (delivery_id, reminder_type, scheduled_at, sent_at, status, sequence) values (d.id, 'FIRST_DAY', p_now, p_now, 'SENT', 1) returning id into rid;
      perform delivery_notify_staff(d.id, 'DELIVERY_REMINDER', 'Delivery still pending', concat(d.delivery_number, ' has not been delivered yet. Please acknowledge it.'), 'dlv-rem:' || rid);
      made := made + 1; continue;
    end if;
    if exists (select 1 from delivery_reminders r where r.delivery_id = d.id and r.status = 'ACKNOWLEDGED') or exists (select 1 from delivery_reminders r where r.delivery_id = d.id and r.status = 'SENT' and r.sequence > 1) then
      select max(greatest(coalesce(r.sent_at, 'epoch'), coalesce(r.acknowledged_at, 'epoch'))), max(r.sequence) into lastat, seq from delivery_reminders r where r.delivery_id = d.id and r.status <> 'STOPPED';
      if seq <= maxr and p_now >= lastat + make_interval(hours => interval_h) then
        insert into delivery_reminders (delivery_id, reminder_type, scheduled_at, sent_at, status, sequence) values (d.id, 'REPEAT_3H', p_now, p_now, 'SENT', seq + 1) returning id into rid;
        perform delivery_notify_staff(d.id, 'DELIVERY_REMINDER', 'Delivery still pending', concat(d.delivery_number, ' is still not delivered (reminder ', seq + 1, ').'), 'dlv-rem:' || rid);
        made := made + 1;
      end if;
    end if;
  end loop;
  return made;
end $$;

-- 13. row-level security and grants -----------------------------------------------------------------------------------------------------------------------
drop policy if exists own on deliveries; drop policy if exists salesman_update on deliveries; drop policy if exists staff_all on deliveries; drop policy if exists scoped_read on deliveries;
create policy scoped_read on deliveries for select to inaivo_app using (app_is_staff() or assigned_salesman_id = app_user_id() or (customer_id is not null and customer_id = app_customer_id()));
drop policy if exists salesman_update on delivery_items; drop policy if exists staff_all on delivery_items; drop policy if exists via_delivery on delivery_items; drop policy if exists scoped_read on delivery_items;
create policy scoped_read on delivery_items for select to inaivo_app using (exists (select 1 from deliveries d where d.id = delivery_id));
drop policy if exists staff_all on delivery_reminders; drop policy if exists staff_read on delivery_reminders;
create policy staff_read on delivery_reminders for select to inaivo_app using (app_is_staff());
alter table delivery_attempts enable row level security; alter table delivery_attempt_items enable row level security; alter table delivery_events enable row level security;
drop policy if exists staff_or_assigned on delivery_attempts; create policy staff_or_assigned on delivery_attempts for select to inaivo_app using (app_role() <> 'CUSTOMER' and exists (select 1 from deliveries d where d.id = delivery_id));
drop policy if exists staff_or_assigned on delivery_attempt_items; create policy staff_or_assigned on delivery_attempt_items for select to inaivo_app using (app_role() <> 'CUSTOMER' and exists (select 1 from delivery_attempts a where a.id = attempt_id));
drop policy if exists staff_or_assigned on delivery_events; create policy staff_or_assigned on delivery_events for select to inaivo_app using (app_role() <> 'CUSTOMER' and exists (select 1 from deliveries d where d.id = delivery_id));

revoke insert, update, delete on deliveries, delivery_items, delivery_reminders from inaivo_app;      -- every change goes through the functions above
grant select on deliveries, delivery_items, delivery_reminders, delivery_attempts, delivery_attempt_items, delivery_events to inaivo_app;
do $g$
declare f text;
begin
  for f in select unnest(array['app_setting(text,jsonb)','delivery_setting_int(text,int,int,int)','delivery_event(uuid,text,text,text,uuid,text)','delivery_notify_staff(uuid,text,text,text,text)','delivery_assign(uuid)',
                               'delivery_record(uuid,text,text,text,jsonb)','delivery_review(uuid,text,text)','delivery_dispatch_close(uuid,text)','delivery_reminder_ack(uuid,timestamptz)','delivery_reminders_run(timestamptz)','delivery_context(uuid)']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon, authenticated', f); end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on delivery_attempts, delivery_attempt_items, delivery_events from anon, authenticated; end if;
end $g$;
grant execute on function app_setting(text,jsonb), delivery_context(uuid), delivery_assign(uuid), delivery_record(uuid,text,text,text,jsonb), delivery_review(uuid,text,text), delivery_dispatch_close(uuid,text), delivery_reminder_ack(uuid,timestamptz), delivery_reminders_run(timestamptz) to inaivo_app;

-- function privileges (hardening): every function this migration creates or replaces is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['app_setting', 'delivery_assign', 'delivery_attempt_item_guard', 'delivery_context', 'delivery_dispatch_close', 'delivery_event', 'delivery_history_guard', 'delivery_notify_staff', 'delivery_on_invoice_cancel', 'delivery_record', 'delivery_reminder_ack', 'delivery_reminders_run', 'delivery_review', 'delivery_setting_int', 'stop_reminders_on_delivery']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
