-- 0046 down: restore the 0044 definitions.  Refuses (no override) while any delivery was closed (that information cannot be represented in 0044).
-- DATA-PROTECTION GUARD (hardened in Phase 9.4): this rollback REFUSES (changes nothing) while ANY of the data it would destroy exists, and there is NO override: no setting, session variable or role
-- changes the outcome (earlier versions honoured app.delivery_rollback_ok, which a pooled connection could leak). It never archives or deletes records for you: restore from a verified backup instead.
-- The whole script runs in ONE transaction, so a refusal also stops every statement after the guard even in a client without ON_ERROR_STOP.
begin;
do $chk$
declare cu bigint; ck bigint;
begin
  select count(*) into cu from delivery_items where closed_undelivered_pieces > 0;
  select count(*) into ck from deliveries where closure_kind is not null;
  if cu > 0 or ck > 0 then
    raise exception '0046 rollback refused: closed deliveries exist (% lines closed undelivered, % deliveries with a recorded closure kind). The 0044 schema cannot represent them (it would call undelivered goods "returned"); restore from a verified backup instead.', cu, ck using errcode = '55000';
  end if;
end $chk$;
drop trigger if exists trg_delivery_order_cancel on orders;
drop function if exists delivery_on_order_cancel();
drop function if exists delivery_item_deliverable(uuid);
drop trigger if exists trg_delivery_closure on deliveries;
drop function if exists delivery_closure_default();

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

alter table delivery_items drop constraint if exists delivery_items_check;
update delivery_items set returned_quantity_pieces = returned_quantity_pieces + closed_undelivered_pieces, closed_undelivered_pieces = 0 where closed_undelivered_pieces > 0;
alter table delivery_items add constraint delivery_items_check check (delivered_quantity_pieces + returned_quantity_pieces <= quantity_pieces);
alter table delivery_items drop column if exists closed_undelivered_pieces;
alter table deliveries drop column if exists closure_kind;
grant execute on function delivery_review(uuid, text, text), delivery_record(uuid, text, text, text, jsonb), delivery_reminders_run(timestamptz) to inaivo_app;
commit;
