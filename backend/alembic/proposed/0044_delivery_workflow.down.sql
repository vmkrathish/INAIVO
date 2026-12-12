-- 0044_delivery_workflow rollback (idempotent). Refuses (no override) if any delivery workflow data exists.
-- DATA-PROTECTION GUARD (hardened in Phase 9.4): this rollback REFUSES (changes nothing) while ANY of the data it would destroy exists, and there is NO override: no setting, session variable or role
-- changes the outcome (earlier versions honoured app.delivery_rollback_ok, which a pooled connection could leak). It never archives or deletes records for you: restore from a verified backup instead.
-- The whole script runs in ONE transaction, so a refusal also stops every statement after the guard even in a client without ON_ERROR_STOP.
begin;
do $chk$
declare a bigint := 0; ai bigint := 0; ev bigint := 0; dl bigint := 0; di bigint := 0;
begin
  if to_regclass('public.delivery_attempts') is not null then execute 'select count(*) from delivery_attempts' into a; end if;
  if to_regclass('public.delivery_attempt_items') is not null then execute 'select count(*) from delivery_attempt_items' into ai; end if;
  if to_regclass('public.delivery_events') is not null then execute 'select count(*) from delivery_events' into ev; end if;
  select count(*) into dl from deliveries where invoice_id is not null or dispatch_id is not null or dispatch_invoice_id is not null or customer_id is not null or vehicle_id is not null
     or attempts_used > 0 or review_required or review_note is not null or pending_since is not null or closed_at is not null;
  select count(*) into di from delivery_items where invoice_item_id is not null;
  if a > 0 or ai > 0 or ev > 0 or dl > 0 or di > 0 then
    raise exception '0044 rollback refused: delivery workflow data exists (% attempts, % attempt lines, % events, % deliveries linked to invoices or dispatches, % delivery lines linked to invoice lines). Rolling back would destroy it irreversibly; restore from a verified backup instead.', a, ai, ev, dl, di using errcode = '55000';
  end if;
end $chk$;
drop trigger if exists trg_delivery_invoice_cancel on invoices;
drop function if exists delivery_on_invoice_cancel();
drop function if exists delivery_reminders_run(timestamptz);
drop function if exists delivery_reminder_ack(uuid,timestamptz);
drop function if exists delivery_reminder_ack(uuid);
drop function if exists delivery_dispatch_close(uuid,text);
drop function if exists delivery_review(uuid,text,text);
drop function if exists delivery_record(uuid,text,text,text,jsonb);
drop function if exists delivery_assign(uuid);
drop function if exists delivery_context(uuid);
drop function if exists delivery_notify_staff(uuid,text,text,text,text);
drop function if exists delivery_event(uuid,text,text,text,uuid,text);
drop function if exists delivery_setting_int(text,int,int,int);
create or replace function stop_reminders_on_delivery() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if new.status in ('DELIVERED','CANCELLED') and old.status is distinct from new.status then
    update delivery_reminders set status = 'STOPPED' where delivery_id = new.id and status in ('SCHEDULED','SENT','ACKNOWLEDGED');
  end if;
  return new;
end $$;
drop trigger if exists trg_stop_reminders on deliveries;
create trigger trg_stop_reminders after update of status on deliveries for each row execute function stop_reminders_on_delivery();
drop index if exists uq_sm_invoice_delivery_once;
drop policy if exists staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE',
   'SALE_OUT','SALE_ORDER_OUT','RETURN_IN'));
drop table if exists delivery_attempt_items;
drop table if exists delivery_attempts;
drop table if exists delivery_events;
drop function if exists delivery_history_guard();
drop function if exists delivery_attempt_item_guard();
drop index if exists uq_delivery_reminder_seq;
drop index if exists uq_delivery_reminder_first;
alter table delivery_reminders drop column if exists sequence;
drop index if exists uq_delivery_item_line;
alter table delivery_items drop column if exists invoice_item_id;
drop policy if exists scoped_read on deliveries; drop policy if exists scoped_read on delivery_items; drop policy if exists staff_read on delivery_reminders;
-- restore the pre-0044 delivery policies exactly as 0003_security created them (rollback must leave the tables readable by the application again, not deny-all)
drop policy if exists own on deliveries; drop policy if exists salesman_update on deliveries; drop policy if exists staff_all on deliveries;
create policy own on deliveries for select to inaivo_app using (exists (select 1 from orders o where o.id = order_id) or assigned_salesman_id = app_user_id());
create policy salesman_update on deliveries for update to inaivo_app using (assigned_salesman_id = app_user_id()) with check (assigned_salesman_id = app_user_id());
create policy staff_all on deliveries for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
drop policy if exists via_delivery on delivery_items; drop policy if exists salesman_update on delivery_items; drop policy if exists staff_all on delivery_items;
create policy via_delivery on delivery_items for select to inaivo_app using (exists (select 1 from deliveries d where d.id = delivery_id));
create policy salesman_update on delivery_items for update to inaivo_app using (exists (select 1 from deliveries d where d.id = delivery_id and d.assigned_salesman_id = app_user_id()));
create policy staff_all on delivery_items for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
drop policy if exists staff_all on delivery_reminders;
create policy staff_all on delivery_reminders for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
drop index if exists ix_delivery_dispatch; drop index if exists ix_delivery_vehicle; drop index if exists ix_delivery_item_invoice_item; drop index if exists uq_delivery_dispatch_stop; drop index if exists uq_delivery_open_invoice; drop index if exists ix_delivery_salesman; drop index if exists ix_delivery_customer;
alter table deliveries drop constraint if exists ck_delivery_closed;
alter table deliveries drop column if exists invoice_id, drop column if exists dispatch_id, drop column if exists dispatch_invoice_id, drop column if exists customer_id, drop column if exists vehicle_id,
  drop column if exists attempts_used, drop column if exists attempt_limit, drop column if exists review_required, drop column if exists review_note, drop column if exists pending_since,
  drop column if exists closed_at, drop column if exists updated_at;
alter table deliveries alter column order_id set not null;   -- refuses (whole script rolls back) if a delivery without an order exists
delete from status_transitions where entity='delivery' and (from_status,to_status) in (('FAILED','DELIVERED'),('FAILED','PARTIALLY_DELIVERED'),('FAILED','OUT_FOR_DELIVERY'),('PARTIALLY_DELIVERED','OUT_FOR_DELIVERY'),('OUT_FOR_DELIVERY','CANCELLED'));
grant insert, update, delete on deliveries, delivery_items, delivery_reminders to inaivo_app;   -- the 0044 up revoked these (changes then went through functions); the 0041 schema had given the runtime role arwd, so the rollback gives them back (select was never removed)
drop function if exists app_setting(text, jsonb);   -- created by the 0044 up (the delivery helpers above were its only callers); absent from the 0041 schema, so a full rollback must not leave it behind
commit;
