-- 0046_delivery_semantics: delivery audit fixes.  NOT applied to production.
--   * closed_undelivered_pieces + closure_kind: closing a delivery after review no longer pretends the goods were RETURNED. Delivered, returned at the door, closed undelivered and
--     cancelled are four different business outcomes and are stored as such. Outstanding = quantity - delivered - returned - closed undelivered.
--   * delivery_record(): an order-linked invoice cannot be delivered while its order is cancelled/rejected, and delivered pieces (all deliveries of the order together) can never exceed
--     what order_fulfil released (order_items.fulfilled_pieces) - so a delivery cannot run ahead of the single stock deduction.  Failed attempts need no fulfilment.
--   * delivery_on_order_cancel(): cancelling an order cancels its open delivery (and refuses once goods were delivered), like the invoice-cancel trigger.
--   * delivery_reminders_run(): the agency time zone is the Agency Profile's (one source of truth); the duplicate 'agency.timezone' setting is no longer read.
alter table delivery_items add column if not exists closed_undelivered_pieces bigint not null default 0 check (closed_undelivered_pieces >= 0);
alter table delivery_items drop constraint if exists delivery_items_check;
alter table delivery_items add constraint delivery_items_check check (delivered_quantity_pieces + returned_quantity_pieces + closed_undelivered_pieces <= quantity_pieces);
alter table deliveries add column if not exists closure_kind varchar(30) check (closure_kind in ('DELIVERED', 'RETURNED_AT_DOOR', 'CLOSED_UNDELIVERED', 'CANCELLED'));

-- a delivery that is closed always says how: cancelled and delivered are derived here so every path (invoice cancel, dispatch cancel, order cancel) is covered
create or replace function delivery_closure_default() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if new.closed_at is not null and new.closure_kind is null then
    new.closure_kind := case when new.status = 'CANCELLED' then 'CANCELLED' when new.status = 'DELIVERED' then 'DELIVERED' else 'RETURNED_AT_DOOR' end;
  end if;
  return new;
end $$;
drop trigger if exists trg_delivery_closure on deliveries;
create trigger trg_delivery_closure before update on deliveries for each row execute function delivery_closure_default();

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
    update delivery_items set closed_undelivered_pieces = quantity_pieces - delivered_quantity_pieces - returned_quantity_pieces - closed_undelivered_pieces where delivery_id = d.id;   -- NOT returned: nothing came back; the office closed what was never delivered
    update deliveries set status = ns, review_required = false, review_note = note, closed_at = now(), closure_kind = 'CLOSED_UNDELIVERED', updated_at = now() where id = d.id;
    -- the stop is released whatever was delivered: the office has closed what could not be delivered, and a stop left DELIVERED would block (unique live stop per invoice) the authorised new dispatch for the remainder
    if d.dispatch_invoice_id is not null then update route_dispatch_invoices set state = 'RELEASED' where id = d.dispatch_invoice_id; end if;
    perform delivery_event(d.id, 'REVIEW_CLOSED', d.status, ns, actor, note);
  end if;
  return d.id;
end $$;

create or replace function delivery_record(p_delivery uuid, p_key text, p_outcome text, p_reason text, p_lines jsonb) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); k text := nullif(btrim(coalesce(p_key, '')), ''); why text := nullif(btrim(coalesce(p_reason, '')), '');
        d deliveries%rowtype; ex delivery_attempts%rowtype; inv invoices%rowtype; ord orders%rowtype; fl bigint; dv bigint; pname text; stp route_dispatch_invoices%rowtype; rd route_dispatches%rowtype;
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
  if inv.order_id is not null then                                                      -- an order-linked invoice: the order must be live, and only what order_fulfil released can be handed over
    select * into ord from orders where id = inv.order_id for update;
    if ord.status in ('CANCELLED', 'REJECTED') then raise exception 'the order is %; it cannot be delivered', lower(ord.status) using errcode = '55000'; end if;
  end if;
  if p_outcome <> 'DELIVERED' and why is null then raise exception 'a reason is required for a partial or failed delivery' using errcode = '22023'; end if;
  if p_outcome = 'PARTIAL' and exists (select 1 from jsonb_array_elements(coalesce(p_lines, '[]'::jsonb)) x where not exists (select 1 from delivery_items di where di.id = (x ->> 'itemId')::uuid and di.delivery_id = d.id)) then
    raise exception 'a line is not part of this delivery' using errcode = '22023'; end if;
  insert into delivery_attempts (id, delivery_id, attempt_no, outcome, reason, dispatch_id, recorded_by, client_key) values (aid, d.id, d.attempts_used + 1, p_outcome, why, d.dispatch_id, actor, k);
  for it in select di.id, di.product_id, di.quantity_pieces - di.delivered_quantity_pieces - di.returned_quantity_pieces - di.closed_undelivered_pieces as outstanding from delivery_items di where di.delivery_id = d.id order by di.id for update loop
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
  if inv.order_id is not null then                                                      -- fulfilment gate: delivered so far (all deliveries of this order) may never exceed what order_fulfil released
    for it in select di.product_id, sum(ai2.delivered_pieces)::bigint as pcs from delivery_attempt_items ai2 join delivery_items di on di.id = ai2.delivery_item_id where ai2.attempt_id = aid and ai2.delivered_pieces > 0 group by di.product_id order by di.product_id loop
      select coalesce(sum(fulfilled_pieces), 0) into fl from order_items where order_id = inv.order_id and product_id = it.product_id;
      select coalesce(sum(x.delivered_quantity_pieces), 0) into dv from delivery_items x join deliveries y on y.id = x.delivery_id where y.order_id = inv.order_id and x.product_id = it.product_id;
      if dv > fl then
        select coalesce(name, '') into pname from products where id = it.product_id;
        raise exception 'the office has fulfilled only % pieces of % on this order (% would be delivered); fulfil the order first, or record only what was released', fl, pname, dv using errcode = '55000';
      end if;
    end loop;
  end if;
  select coalesce(sum(quantity_pieces), 0), coalesce(sum(delivered_quantity_pieces), 0), coalesce(sum(returned_quantity_pieces), 0) into qty, del, ret from delivery_items where delivery_id = d.id;
  if p_outcome = 'PARTIAL' and not exists (select 1 from delivery_attempt_items where attempt_id = aid and delivered_pieces > 0) then raise exception 'enter what was delivered, or record a failed delivery' using errcode = '22023'; end if;
  if p_outcome = 'PARTIAL' and not exists (select 1 from delivery_attempt_items where attempt_id = aid) then raise exception 'enter the quantities' using errcode = '22023'; end if;
  outst := qty - del - ret - (select coalesce(sum(closed_undelivered_pieces), 0) from delivery_items where delivery_id = d.id);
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
         closed_at = case when closing then now() else null end, closure_kind = case when not closing then null when del = qty then 'DELIVERED' else 'RETURNED_AT_DOOR' end, delivered_at = case when ns = 'DELIVERED' then now() else delivered_at end where id = d.id;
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

create or replace function delivery_reminders_run(p_now timestamptz default now()) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare tz text := coalesce(nullif((select timezone from agency_profile limit 1), ''), 'Asia/Kolkata'); loc timestamp; lt time; qs time; qe time; wd jsonb; interval_h int; maxr int; d record; made int := 0; lastat timestamptz; seq int; rid uuid; quiet boolean;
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

create or replace function delivery_on_order_cancel() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare d record;
begin
  if new.status = 'CANCELLED' and old.status is distinct from 'CANCELLED' then
    if exists (select 1 from deliveries dl join delivery_items di on di.delivery_id = dl.id where dl.order_id = new.id and dl.status <> 'CANCELLED' and di.delivered_quantity_pieces > 0) then
      raise exception 'this order has delivered goods; it cannot be cancelled' using errcode = '55000'; end if;
    for d in select id, status, dispatch_invoice_id from deliveries where order_id = new.id and closed_at is null and status <> 'CANCELLED' loop
      update deliveries set status = 'CANCELLED', closed_at = now(), dispatch_invoice_id = null, updated_at = now() where id = d.id;
      if d.dispatch_invoice_id is not null then update route_dispatch_invoices set state = 'RELEASED' where id = d.dispatch_invoice_id and state = 'OUT_FOR_DELIVERY'; end if;
      perform delivery_event(d.id, 'CANCELLED', d.status, 'CANCELLED', app_user_id(), 'the order was cancelled');
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists trg_delivery_order_cancel on orders;
create trigger trg_delivery_order_cancel before update of status on orders for each row execute function delivery_on_order_cancel();

grant execute on function delivery_review(uuid, text, text), delivery_record(uuid, text, text, text, jsonb), delivery_reminders_run(timestamptz) to inaivo_app;

-- what of one delivery line may be handed over now: all that is outstanding for a manual invoice; for an order-linked invoice only what order_fulfil released (less what other deliveries of the order already took)
create or replace function delivery_item_deliverable(p_item uuid) returns bigint language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when d.order_id is null then out
              else greatest(0, least(out, (select coalesce(sum(oi.fulfilled_pieces), 0) from order_items oi where oi.order_id = d.order_id and oi.product_id = di.product_id)
                                        - (select coalesce(sum(x.delivered_quantity_pieces), 0) from delivery_items x join deliveries y on y.id = x.delivery_id where y.order_id = d.order_id and x.product_id = di.product_id))) end
  from (select di.*, di.quantity_pieces - di.delivered_quantity_pieces - di.returned_quantity_pieces - di.closed_undelivered_pieces as out from delivery_items di where di.id = p_item) di
  join deliveries d on d.id = di.delivery_id
  where app_is_staff() or d.assigned_salesman_id = app_user_id()
$$;
grant execute on function delivery_item_deliverable(uuid) to inaivo_app;

-- function privileges (hardening): every function this migration creates or replaces is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['delivery_closure_default', 'delivery_item_deliverable', 'delivery_on_order_cancel', 'delivery_record', 'delivery_reminders_run', 'delivery_review']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
