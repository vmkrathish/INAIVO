-- 0047 down: removes order reminders and the re-delivery link; delivery_assign goes back to its 0044 body.
-- Refuses (no override) if any order reminder or re-delivery link exists.
-- DATA-PROTECTION GUARD (hardened in Phase 9.4): this rollback REFUSES (changes nothing) while ANY of the data it would destroy exists, and there is NO override: no setting, session variable or role
-- changes the outcome (earlier versions honoured app.delivery_rollback_ok, which a pooled connection could leak). It never archives or deletes records for you: restore from a verified backup instead.
-- The whole script runs in ONE transaction, so a refusal also stops every statement after the guard even in a client without ON_ERROR_STOP.
begin;
do $chk$
declare orr bigint := 0; rd bigint;
begin
  if to_regclass('public.order_reminders') is not null then execute 'select count(*) from order_reminders' into orr; end if;
  select count(*) into rd from deliveries where previous_delivery_id is not null;
  if orr > 0 or rd > 0 then
    raise exception '0047 rollback refused: order reminders or re-deliveries exist (% order reminders, % re-delivery links). Rolling back would destroy them irreversibly; restore from a verified backup instead.', orr, rd using errcode = '55000';
  end if;
end $chk$;
drop trigger if exists trg_order_reminders_stop_delivery on deliveries;
drop trigger if exists trg_order_reminders_stop_status on orders;
drop function if exists order_reminders_stop_on_delivery();
drop function if exists order_reminders_stop_on_status();
drop function if exists order_reminders_run(timestamptz);
drop function if exists order_reminder_ack(uuid, timestamptz);
drop function if exists order_notify_staff(uuid, text, text, text);
drop function if exists order_awaits_dispatch(uuid);
drop table if exists order_reminders;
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
grant execute on function delivery_assign(uuid) to inaivo_app;
drop index if exists ix_deliveries_previous;
alter table deliveries drop column if exists previous_delivery_id;
alter table delivery_events drop constraint if exists delivery_events_event_check;
alter table delivery_events add constraint delivery_events_event_check check (event in ('CREATED','ASSIGNED','REASSIGNED','ATTEMPT','REVIEW_REQUIRED','REVIEW_RETRY','REVIEW_CLOSED','DISPATCH_RELEASED','CANCELLED','REMINDER_ACK')) not valid;
commit;
