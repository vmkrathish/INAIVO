-- E1 (PROPOSED, NOT APPLIED TO PRODUCTION): edit a SUBMITTED customer order, and make an APPROVED one immutable.
-- Sits on P1, P1b and W1; apply after W1, roll back before W1.down, in ONE transaction: psql -v ON_ERROR_STOP=1 -1 -f E1_order_edit_and_lock.up.sql
-- Existing approved orders get locked_at (nothing else on them changes).
do $$ begin
  if to_regclass('public.order_discount_requests') is null or to_regprocedure('p1_issue_permit(uuid)') is null then raise exception 'E1 needs P1, P1b and W1 applied first'; end if;
end $$;

alter table orders add column if not exists locked_at timestamptz;                       -- set once, when the order is approved
alter table orders add column if not exists replaces_order_id uuid references orders(id);  -- cancel-and-replace audit link
create index if not exists ix_orders_replaces on orders (replaces_order_id);
alter table order_billing_internal add column if not exists staff_note text;            -- staff only (row-level security of this table)

-- The lock holds for EVERY writer, including the security-definer order functions: status, delivery and invoicing progress may still move; what was approved may not.
create or replace function orders_lock_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if old.locked_at is null then
    if current_user = 'inaivo_app' and new.locked_at is not null then raise exception 'only approval locks an order' using errcode = '42501'; end if;
    return new;
  end if;
  if (new.order_number, new.created_by, new.origin, new.created_by_role, new.replaces_order_id, new.order_type) is distinct from (old.order_number, old.created_by, old.origin, old.created_by_role, old.replaces_order_id, old.order_type) then
    raise exception 'this order is approved and cannot be changed; cancel it and place a replacement' using errcode = '55000';
  end if;
  if (new.locked_at, new.customer_id, new.notes, new.subtotal, new.grand_total, new.prepared_subtotal, new.discount_type, new.discount_value, new.discount_amount, new.final_amount, new.preparation_status)
     is distinct from (old.locked_at, old.customer_id, old.notes, old.subtotal, old.grand_total, old.prepared_subtotal, old.discount_type, old.discount_value, old.discount_amount, old.final_amount, old.preparation_status) then
    raise exception 'this order is approved and cannot be changed; cancel it and place a replacement' using errcode = '55000';
  end if;
  return new;
end $$;
drop trigger if exists trg_orders_lock_guard on orders;
create trigger trg_orders_lock_guard before update on orders for each row execute function orders_lock_guard();

create or replace function order_items_lock_guard() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare locked boolean;
begin
  select locked_at is not null into locked from orders where id = case when tg_op = 'DELETE' then old.order_id else new.order_id end;
  if coalesce(locked, false) then
    if tg_op <> 'UPDATE' or (new.order_id, new.product_id, new.packaging_option_id, new.ordered_quantity, new.quantity_pieces, new.unit_price, new.line_total, new.prepared_pieces)
       is distinct from (old.order_id, old.product_id, old.packaging_option_id, old.ordered_quantity, old.quantity_pieces, old.unit_price, old.line_total, old.prepared_pieces) then
      raise exception 'this order is approved and cannot be changed; cancel it and place a replacement' using errcode = '55000';
    end if;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
drop trigger if exists trg_order_items_lock_guard on order_items;
create trigger trg_order_items_lock_guard before insert or update or delete on order_items for each row execute function order_items_lock_guard();

-- Order lines are normally never deleted. The one exception: order_replace_lines() rewriting an order that is still waiting for approval (the old lines are kept in the audit log).
-- The application role has no DELETE privilege on order_items, so only that security-definer function can reach this path.
create or replace function order_items_delete_guard() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if current_setting('inaivo.editing_order', true) = old.order_id::text
     and exists (select 1 from orders where id = old.order_id and status = 'SUBMITTED' and locked_at is null) then
    return old;
  end if;
  raise exception 'rows in order_items are never deleted; use a status change' using errcode = '42501';
end $$;
drop trigger if exists trg_no_delete on order_items;
create trigger trg_no_delete before delete on order_items for each row execute function order_items_delete_guard();

create or replace function e1_submitted(p_order uuid, p_expected integer) returns orders language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare o orders%rowtype;
begin
  if app_user_id() is null or not app_is_staff() then raise exception 'only agency staff can change a submitted order' using errcode = '42501'; end if;
  if not order_flow_enabled() then raise exception 'order preparation is not switched on' using errcode = '55000'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' or o.status <> 'SUBMITTED' or o.locked_at is not null then raise exception 'only an order waiting for approval can be changed' using errcode = '55000'; end if;
  if p_expected is not null and o.billing_rev <> p_expected then raise exception 'this order was changed by someone else; reload it' using errcode = '40001'; end if;
  return o;
end $$;

-- p_lines is the WHOLE order as it should read: {"itemId", "quantity", "pieces", "lineTotal"} for a line that stays, {"productId", "packagingOptionId", "quantity", "pieces", "unitPrice", "lineTotal",
-- "name", "code"} for a new one. A line that stays and keeps its quantity is not touched at all; its unit, pack size and agreed price can never be changed here.
create or replace function order_edit_lines(p_order uuid, p_lines jsonb, p_note text, p_staff_note text, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; before jsonb; removed jsonb; total numeric; x jsonb;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := e1_submitted(p_order, p_expected);
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'an order needs at least one product' using errcode = '22023'; end if;
  if exists (select 1 from jsonb_array_elements(p_lines) l where l ->> 'itemId' is not null and not exists (select 1 from order_items i where i.id = (l ->> 'itemId')::uuid and i.order_id = p_order)) then
    raise exception 'a line does not belong to this order' using errcode = '22023'; end if;
  select jsonb_agg(to_jsonb(i) order by i.id) into before from order_items i where i.order_id = p_order;
  select coalesce(jsonb_agg(to_jsonb(i) order by i.id), '[]'::jsonb) into removed from order_items i
   where i.order_id = p_order and not exists (select 1 from jsonb_array_elements(p_lines) l where (l ->> 'itemId')::uuid = i.id);
  perform set_config('inaivo.editing_order', p_order::text, true);
  delete from order_items i where i.order_id = p_order and not exists (select 1 from jsonb_array_elements(p_lines) l where (l ->> 'itemId')::uuid = i.id);
  perform set_config('inaivo.editing_order', '', true);
  for x in select * from jsonb_array_elements(p_lines) loop
    if x ->> 'itemId' is not null then
      update order_items set ordered_quantity = (x ->> 'quantity')::integer, quantity_pieces = (x ->> 'pieces')::bigint, line_total = (x ->> 'lineTotal')::numeric
       where id = (x ->> 'itemId')::uuid and ordered_quantity is distinct from (x ->> 'quantity')::integer;
    else
      insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot)
      values (p_order, (x ->> 'productId')::uuid, (x ->> 'packagingOptionId')::uuid, (x ->> 'quantity')::integer, (x ->> 'pieces')::bigint, (x ->> 'unitPrice')::numeric, (x ->> 'lineTotal')::numeric, x ->> 'name', x ->> 'code');
    end if;
  end loop;
  select coalesce(sum(line_total), 0) into total from order_items where order_id = p_order;
  update orders set subtotal = total, grand_total = total, notes = nullif(btrim(coalesce(p_note, '')), ''), billing_rev = billing_rev + 1 where id = p_order;
  insert into order_billing_internal (order_id, staff_note) values (p_order, nullif(btrim(coalesce(p_staff_note, '')), ''))
    on conflict (order_id) do update set staff_note = excluded.staff_note, updated_at = now();
  update order_discount_requests set status = 'SUPERSEDED', decided_at = now(), decision_note = 'the order was edited' where order_id = p_order and status = 'PENDING';
  perform p1_audit(actor, 'order.edited', p_order, jsonb_build_object('before', before, 'removed', removed, 'totalBefore', o.subtotal, 'totalAfter', total,
    'after', (select jsonb_agg(to_jsonb(i) order by i.id) from order_items i where i.order_id = p_order)));
end $$;

-- Staff read of the edit history (removed lines included, exactly as they were).
create or replace function order_edit_history(p_order uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_user_id() is null or not app_is_staff() then raise exception 'only agency staff read the edit history' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('at', a.created_at, 'by', u.full_name, 'detail', a.after_data) order by a.created_at), '[]'::jsonb)
            from audit_logs a left join users u on u.id = a.actor_user_id where a.entity_type = 'order' and a.entity_id = p_order and a.action = 'order.edited');
end $$;

-- Cancel and replace: the approved order stays on record as CANCELLED; the copy keeps the customer, creator, source and every line exactly (unit, pieces, agreed price).
create or replace function order_replace(p_order uuid, p_reason text, p_number text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; nid uuid;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff replace an order' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' or o.status <> 'CONFIRMED' then raise exception 'only an approved order with no invoice and no delivery can be replaced' using errcode = '55000'; end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice' using errcode = '55000'; end if;
  perform order_cancel(p_order, p_reason);
  insert into orders (order_number, customer_id, salesman_id, status, subtotal, grand_total, notes, created_by, order_type, replaces_order_id, origin, created_by_role)
  values (p_number, o.customer_id, o.salesman_id, 'SUBMITTED', o.subtotal, o.grand_total, o.notes, o.created_by, 'CUSTOMER_ORDER', p_order, o.origin, o.created_by_role) returning id into nid;
  insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot)
    select nid, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot from order_items where order_id = p_order order by id;
  perform p1_audit(actor, 'order.replaced', p_order, jsonb_build_object('reason', p_reason, 'replacementId', nid));
  return nid;
end $$;

-- An order approved before order preparation has nothing "prepared": it is invoiced from its approved lines, without changing the order.
create or replace function order_invoice_approved(p_order uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can issue an invoice' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  select id into inv from invoices where order_id = p_order and status <> 'CANCELLED';   -- repeating the request returns the same invoice
  if found then return inv; end if;
  if o.locked_at is null or o.preparation_status is not null or o.status not in ('CONFIRMED', 'PARTIALLY_DELIVERED', 'DELIVERED') then
    raise exception 'this order cannot be invoiced this way' using errcode = '55000'; end if;
  if exists (select 1 from order_items where order_id = p_order and unit_price is null) then raise exception 'some products on this order have no approved price; cancel and replace it' using errcode = '55000'; end if;
  perform p1_issue_permit(p_order);
  inv := invoice_create_draft(null, p_order, null, null, null, null);
  perform invoice_issue_draft(inv);
  perform p1_clear_permit(p_order);
  perform p1_audit(actor, 'order.invoiced', p_order, jsonb_build_object('invoiceId', inv));
  return inv;
end $$;

-- Office staff cannot set a discount (W1): on a submitted order they propose one and the administrator approves the order with it.
create or replace function order_discount_propose(p_order uuid, p_type text, p_value numeric, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; t text := upper(btrim(coalesce(p_type, ''))); amt numeric; rid uuid;
begin
  o := e1_submitted(p_order, null);
  if t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  if coalesce(p_value, 0) <= 0 then raise exception 'enter a discount greater than zero' using errcode = '22023'; end if;
  amt := bill_discount_amount(o.subtotal, t, p_value);
  update order_discount_requests set status = 'SUPERSEDED', decided_at = now(), decision_note = 'replaced by a newer request' where order_id = p_order and status = 'PENDING';
  insert into order_discount_requests (order_id, requested_by, discount_type, discount_value, requested_amount, reason, billing_rev)
  values (p_order, actor, t, p_value, amt, nullif(btrim(coalesce(p_reason, '')), ''), o.billing_rev) returning id into rid;
  perform p1_audit(actor, 'order.discount_requested', p_order, jsonb_build_object('requestId', rid, 'type', t, 'value', p_value, 'amount', amt));
  return rid;
end $$;

create or replace function order_discount_proposal_close(p_order uuid, p_status text, p_note text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_role() is distinct from 'ADMIN' then raise exception 'only an administrator decides a discount request' using errcode = '42501'; end if;
  if p_status not in ('APPROVED', 'REJECTED', 'SUPERSEDED') then raise exception 'unknown decision' using errcode = '22023'; end if;
  update order_discount_requests set status = p_status, decided_by = app_user_id(), decided_at = now(), decision_note = nullif(btrim(coalesce(p_note, '')), '') where order_id = p_order and status = 'PENDING';
end $$;

-- Every route to "approved" locks the order, at COMMIT, so the approval transaction can still record the discount first.
create or replace function orders_autolock() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  update orders set locked_at = now() where id = new.id and locked_at is null and status::text in ('CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED');
  return null;
end $$;
drop trigger if exists trg_orders_autolock on orders;
create constraint trigger trg_orders_autolock after insert or update of status on orders deferrable initially deferred for each row execute function orders_autolock();

-- Orders approved before E1 become immutable too. Only locked_at is written; no order value changes. A cancelled order that had been approved is locked as well.
update orders set locked_at = coalesce(confirmed_at, now()) where locked_at is null and (status::text in ('CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED') or (status::text = 'CANCELLED' and confirmed_at is not null));

revoke all on function order_items_delete_guard(), orders_lock_guard(), order_items_lock_guard(), e1_submitted(uuid, integer), order_edit_lines(uuid, jsonb, text, text, integer), order_edit_history(uuid), order_replace(uuid, text, text), order_invoice_approved(uuid), order_discount_propose(uuid, text, numeric, text),
  order_discount_proposal_close(uuid, text, text), orders_autolock() from public;
grant execute on function order_edit_lines(uuid, jsonb, text, text, integer), order_edit_history(uuid), order_replace(uuid, text, text), order_invoice_approved(uuid), order_discount_propose(uuid, text, numeric, text), order_discount_proposal_close(uuid, text, text) to inaivo_app;
