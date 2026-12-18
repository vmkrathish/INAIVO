-- P1 rollback. Refuses while any order uses preparation or REJECTED (that data would be lost) unless  set local inaivo.p1_down_force = 'on'  (test databases only).
-- Roll P1b back first: it makes order_fulfil read order_items.prepared_pieces, which this script drops.
do $$ begin
  if coalesce(current_setting('inaivo.p1_down_force', true), '') <> 'on' and to_regclass('public.order_billing_internal') is not null then
    if exists (select 1 from orders where status = 'REJECTED' or preparation_status is not null) or exists (select 1 from order_billing_internal where invoice_id is not null) then
      raise exception 'P1 rollback refused: orders already use order preparation or rejection';
    end if;
  end if;
end $$;

drop policy if exists salesman_create_order on orders;
drop trigger if exists trg_orders_p1_guard on orders;
drop trigger if exists trg_order_items_p1_guard on order_items;
drop trigger if exists trg_invoices_p1_order_guard on invoices;
drop trigger if exists trg_invoices_p1_issue_guard on invoices;
drop function if exists p1_issue_permit(uuid), p1_clear_permit(uuid), order_invoice_mismatch(uuid), order_invoice_sync(uuid, integer), order_generate_invoice(uuid, integer, text), p1_invoice_lines(uuid), order_discount_confirm(uuid, integer),
  order_discount_set(uuid, text, numeric, text, integer), order_prepare_confirm(uuid, integer), order_prepare_set(uuid, jsonb, integer), order_prepare_start(uuid), order_reject(uuid, text, text),
  invoices_p1_issue_guard(), p1_invoice_mismatch(uuid, uuid), p1_apply_reservations(uuid, uuid), p1_lock_order(uuid, integer), invoices_p1_order_guard(), order_items_p1_guard(), orders_p1_guard(),
  order_customer_picker(text, integer), app_salesman_can_order_for(uuid), p1_audit(uuid, text, uuid, jsonb), bill_discount_amount(numeric, text, numeric), order_prepared_subtotal(uuid),
  bill_line_amount(bigint, bigint, numeric), order_flow_enabled();
drop table if exists order_billing_internal;
drop table if exists order_rejection;
drop function if exists app_is_order_creator(uuid);
drop table if exists p1_invoice_permit;

alter table order_items drop constraint if exists order_items_prepared_pieces_check;
alter table order_items drop column if exists prepared_pieces;
alter table orders drop constraint if exists orders_origin_check, drop constraint if exists orders_preparation_status_check, drop constraint if exists orders_billing_discount_check,
  drop constraint if exists orders_rejected_check;
alter table orders drop column if exists origin, drop column if exists created_by_role, drop column if exists preparation_status, drop column if exists billing_rev, drop column if exists prepared_subtotal,
  drop column if exists discount_type, drop column if exists discount_value, drop column if exists discount_amount, drop column if exists final_amount, drop column if exists discount_confirmed_rev,
  drop column if exists rejected_by, drop column if exists rejected_at, drop column if exists rejection_reason;

alter table orders drop constraint if exists orders_status_check;
do $$ begin
  if coalesce(current_setting('inaivo.p1_down_force', true), '') = 'on' then   -- test databases only: REJECTED rows may remain, so the old check is added without validating them
    alter table orders add constraint orders_status_check check (status::text in ('SUBMITTED', 'CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED', 'CANCELLED')) not valid;
  else
    alter table orders add constraint orders_status_check check (status::text in ('SUBMITTED', 'CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED', 'CANCELLED'));
  end if;
end $$;
delete from status_transitions where entity = 'order' and from_status = 'SUBMITTED' and to_status = 'REJECTED';
