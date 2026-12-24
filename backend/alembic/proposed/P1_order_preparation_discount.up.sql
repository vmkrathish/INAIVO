-- P1 (PROPOSED, not numbered, never executed in production): order preparation, overall bill discount, REJECTED orders, guarded invoice generation.
--
-- Production facts this was written against (verified read-only on 2026-12-16): migrations 0013 / 0015 / 0029 / 0040 / 0041 / 0045 / 0049 are in place; 0018, 0042, 0055, 0057-0062 are NOT.
-- It is ADDITIVE and independent of 0057 / 0058 / 0059 / 0060 / 0061 / 0062. It never touches sale_post, app_salesman_has_customer, invoice_create_draft, invoice_write_lines,
-- invoice_set_discount, invoice_save_draft, invoice_issue(_draft), any tax object or any payment / stock-ledger function.
-- No tax is calculated anywhere in it: prices are tax-inclusive as supplied, and every invoice it generates is verified to carry zero tax (otherwise the whole transaction rolls back).
-- Everything is OFF until the app_settings key 'orders.preparation_flow' is set to true (absent = off). Nothing here enables it.
--
-- Workflow: Order created -> accepted (order_confirm, reserves the ordered quantity) -> PREPARATION (prepared quantities) -> OVERALL BILL DISCOUNT -> invoice generation -> dispatch -> delivery -> payment.

-- ---- 1. orders: new columns --------------------------------------------------------------------------------------------------------------------------------
-- discount_* / prepared_subtotal / final_amount are the CONFIRMED customer-facing figures (NULL until the discount step is confirmed). Internal reasons and approvers live in order_billing_internal.
alter table orders
  add column if not exists origin text,
  add column if not exists created_by_role text,
  add column if not exists preparation_status text,
  add column if not exists billing_rev integer not null default 0,
  add column if not exists prepared_subtotal numeric(14,2),
  add column if not exists discount_type text,
  add column if not exists discount_value numeric(14,2),
  add column if not exists discount_amount numeric(14,2),
  add column if not exists final_amount numeric(14,2),
  add column if not exists discount_confirmed_rev integer,
  add column if not exists rejected_by uuid references users(id),
  add column if not exists rejected_at timestamptz;

alter table orders drop constraint if exists orders_origin_check, drop constraint if exists orders_preparation_status_check, drop constraint if exists orders_billing_discount_check,
  drop constraint if exists orders_rejected_check;
alter table orders
  add constraint orders_origin_check check (origin is null or origin in ('CUSTOMER', 'OFFICE', 'SALESMAN')),
  add constraint orders_preparation_status_check check (preparation_status is null or preparation_status in ('IN_PREPARATION', 'PREPARED')),
  add constraint orders_billing_discount_check check ((discount_type is null or discount_type in ('PERCENT', 'FIXED')) and (discount_value is null or discount_value >= 0)
        and (discount_amount is null or (discount_amount >= 0 and (prepared_subtotal is null or discount_amount <= prepared_subtotal)))),
  add constraint orders_rejected_check check (status <> 'REJECTED' or (rejected_by is not null and rejected_at is not null));
-- the customer-facing reason is NOT a column of orders (anyone who can read an order would read it): it lives in order_rejection, readable by staff and by the order's creator only.
alter table orders drop column if exists rejection_reason;

-- REJECTED is a distinct outcome (agency declines a SUBMITTED order), separate from CANCELLED (customer / agency cancellation).
alter table orders drop constraint if exists orders_status_check;
alter table orders add constraint orders_status_check check (status::text in ('SUBMITTED', 'CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED', 'DELIVERED', 'CANCELLED', 'REJECTED'));
insert into status_transitions (entity, from_status, to_status) select 'order', 'SUBMITTED', 'REJECTED'
 where not exists (select 1 from status_transitions where entity = 'order' and from_status = 'SUBMITTED' and to_status = 'REJECTED');

alter table order_items add column if not exists prepared_pieces bigint;
alter table order_items drop constraint if exists order_items_prepared_pieces_check;
alter table order_items add constraint order_items_prepared_pieces_check check (prepared_pieces is null or (prepared_pieces >= 0 and prepared_pieces <= quantity_pieces));

-- ---- 2. staff-only internal record (discount reason, approver, timestamps, internal rejection note) -------------------------------------------------
create table if not exists order_billing_internal (
  order_id uuid primary key references orders(id),
  prepared_by uuid references users(id),
  prepared_at timestamptz,
  preparation_confirmed_by uuid references users(id),
  preparation_confirmed_at timestamptz,
  draft_discount_type text check (draft_discount_type is null or draft_discount_type in ('PERCENT', 'FIXED')),
  draft_discount_value numeric(14,2) check (draft_discount_value is null or draft_discount_value >= 0),
  draft_discount_amount numeric(14,2) check (draft_discount_amount is null or draft_discount_amount >= 0),
  discount_reason text,
  discount_applied_by uuid references users(id),
  discount_applied_at timestamptz,
  discount_confirmed_by uuid references users(id),
  discount_confirmed_at timestamptz,
  internal_rejection_note text,
  invoice_id uuid references invoices(id),
  invoice_generated_by uuid references users(id),
  invoice_generated_at timestamptz,
  updated_at timestamptz not null default now()
);
create unique index if not exists uq_order_billing_internal_invoice on order_billing_internal (invoice_id) where invoice_id is not null;
alter table order_billing_internal enable row level security;
drop policy if exists staff_select on order_billing_internal;
create policy staff_select on order_billing_internal for select to inaivo_app using (app_is_staff());      -- customers and salesmen read NOTHING here; writes happen only inside the functions below
grant select on order_billing_internal to inaivo_app;

-- ---- 3. helpers ------------------------------------------------------------------------------------------------------------------------------------------
create or replace function order_flow_enabled() returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select setting_value #>> '{}' from app_settings where setting_key = 'orders.preparation_flow') = 'true', false) $$;

-- the same amount rule as invoice_write_lines (cases at the case rate + loose pieces at the per-piece rate, never more than one case rate): the order's prepared subtotal can then
-- equal the invoice subtotal exactly (checked again, fail-closed, when the invoice is generated).
create or replace function bill_line_amount(p_pieces bigint, p_ppc bigint, p_rate numeric) returns numeric language sql immutable set search_path to 'public', 'pg_temp' as $$
  select (p_pieces / p_ppc) * p_rate + least((p_pieces % p_ppc) * round(p_rate / p_ppc, 2), p_rate) $$;

create or replace function order_prepared_subtotal(p_order uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(bill_line_amount(oi.prepared_pieces, pk.piece_quantity, round(oi.unit_price * pk.piece_quantity, 2))), 0)::numeric(14,2)
    from order_items oi join product_packaging_options pk on pk.product_id = oi.product_id and pk.unit_code = 'CASE' and pk.active
   where oi.order_id = p_order and oi.prepared_pieces > 0 $$;

-- ONE shared calculation (the backend is authoritative; clients never recompute it). PERCENT: round(subtotal * pct / 100, 2); FIXED: the amount. Never more than the eligible subtotal.
create or replace function bill_discount_amount(p_subtotal numeric, p_type text, p_value numeric) returns numeric language plpgsql immutable set search_path to 'public', 'pg_temp' as $$
declare t text := nullif(upper(btrim(coalesce(p_type, ''))), 'NONE'); v numeric := coalesce(p_value, 0); amt numeric;
begin
  if t is null or t = '' then return 0; end if;
  if t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  if v < 0 or v <> round(v, 2) then raise exception 'the discount must be a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  if t = 'PERCENT' and v > 100 then raise exception 'a percentage discount cannot be more than 100' using errcode = '22023'; end if;
  amt := case when t = 'PERCENT' then round(p_subtotal * v / 100, 2) else v end;
  if amt > p_subtotal then raise exception 'the discount (%) is more than the bill amount (%)', amt, p_subtotal using errcode = '22023'; end if;
  return amt;
end $$;

create or replace function p1_audit(p_actor uuid, p_action text, p_order uuid, p_data jsonb) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into audit_logs (actor_user_id, action, entity_type, entity_id, after_data) values (p_actor, p_action, 'order', p_order, coalesce(p_data, '{}'::jsonb)) $$;

-- A salesman may create an order only for an ACTIVE customer on a route he works today: the existing assignment policy (0008): salesman_route_assignments ALL or SPECIFIC route, customer_route_assignments
-- current row, active route). That is exactly app_salesman_has_customer, which is deliberately NOT changed here (it also gates invoices, payments, collections, returns, bill requests, direct sales and
-- customer reads). A customer with no current route, or on a route he does not work, is not eligible for him; administrators and office staff can still place that order. 0061 (view-only widening of
-- customer profiles) does not change this: it re-points read policies only.
create or replace function app_salesman_can_order_for(p_customer uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select app_role() = 'SALESMAN' and exists (select 1 from customers c where c.id = p_customer and c.status = 'ACTIVE') and app_salesman_has_customer(p_customer) $$;

create or replace function order_customer_picker(p_search text default null, p_limit integer default 100) returns table (id uuid, shop_name text, owner_name text, city text, phone text)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_user_id() is null or app_role() not in ('ADMIN', 'OFFICE_STAFF', 'SALESMAN') then raise exception 'only agency staff and salesmen can choose a customer for an order' using errcode = '42501'; end if;
  return query select c.id, c.shop_name::text, c.owner_name::text, c.city::text, c.phone::text from customers c
   where c.status = 'ACTIVE' and (app_role() <> 'SALESMAN' or app_salesman_has_customer(c.id))      -- a salesman is offered only the customers on his routes
     and (nullif(btrim(coalesce(p_search, '')), '') is null or c.shop_name ilike '%' || btrim(p_search) || '%' or c.owner_name ilike '%' || btrim(p_search) || '%' or c.phone ilike '%' || btrim(p_search) || '%')
   order by c.shop_name limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $$;

-- ---- 4. database column guards (row-level security does not restrict columns; inaivo_app holds table-level INSERT / UPDATE) ----------------------------------------------
-- SECURITY INVOKER on purpose: current_user is the runtime role only for statements issued directly by the application; the definer functions below run as the owner and pass.
create or replace function orders_p1_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if current_user <> 'inaivo_app' then return new; end if;
  if tg_op = 'INSERT' then
    if new.order_type = 'CUSTOMER_ORDER' then   -- origin and creator role come from the session, never from the client
      new.origin := case app_role() when 'CUSTOMER' then 'CUSTOMER' when 'SALESMAN' then 'SALESMAN' else 'OFFICE' end;
      new.created_by_role := app_role();
    end if;
    if new.preparation_status is not null or new.billing_rev <> 0 or new.prepared_subtotal is not null or new.discount_type is not null or new.discount_value is not null
       or new.discount_amount is not null or new.final_amount is not null or new.discount_confirmed_rev is not null or new.rejected_by is not null or new.rejected_at is not null
       or new.status = 'REJECTED' then
      raise exception 'only the order functions can set preparation, discount or rejection fields' using errcode = '42501';
    end if;
    return new;
  end if;
  if (new.origin, new.created_by_role, new.preparation_status, new.billing_rev, new.prepared_subtotal, new.discount_type, new.discount_value, new.discount_amount, new.final_amount,
      new.discount_confirmed_rev, new.rejected_by, new.rejected_at)
     is distinct from (old.origin, old.created_by_role, old.preparation_status, old.billing_rev, old.prepared_subtotal, old.discount_type, old.discount_value, old.discount_amount, old.final_amount,
      old.discount_confirmed_rev, old.rejected_by, old.rejected_at)
     or (new.status = 'REJECTED' and old.status is distinct from 'REJECTED') then
    raise exception 'only the order functions can change preparation, discount or rejection fields' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_orders_p1_guard on orders;
create trigger trg_orders_p1_guard before insert or update on orders for each row execute function orders_p1_guard();

create or replace function order_items_p1_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if current_user <> 'inaivo_app' then return new; end if;
  if (tg_op = 'INSERT' and new.prepared_pieces is not null) or (tg_op = 'UPDATE' and new.prepared_pieces is distinct from old.prepared_pieces) then
    raise exception 'only the order preparation functions can set prepared quantities' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_order_items_p1_guard on order_items;
create trigger trg_order_items_p1_guard before insert or update on order_items for each row execute function order_items_p1_guard();

-- a salesman may place a CUSTOMER order for any active customer while the flow is on; the guard above pins origin / role, the policy pins everything else.
drop policy if exists salesman_create_order on orders;
create policy salesman_create_order on orders for insert to inaivo_app with check (app_role() = 'SALESMAN' and order_type = 'CUSTOMER_ORDER' and status = 'SUBMITTED' and salesman_id = app_user_id()
  and created_by = app_user_id() and order_flow_enabled() and app_salesman_can_order_for(customer_id));

-- ---- 4a. the customer-facing rejection reason: staff and the order's creator only ---------------------------------------------------------------------------------
-- app_is_order_creator is a definer helper so the policy does not depend on what the caller may read of `orders`. Another user of the same customer, or a salesman who did not place the
-- order, can read the order row but gets NO row here (and no error): the reason cannot be retrieved through the API or through a direct query.
create or replace function app_is_order_creator(p_order uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select app_user_id() is not null and exists (select 1 from orders where id = p_order and created_by = app_user_id()) $$;
create table if not exists order_rejection (order_id uuid primary key references orders(id) on delete cascade, reason text not null check (length(btrim(reason)) > 0), created_at timestamptz not null default now());
alter table order_rejection enable row level security;
revoke all on order_rejection from public;
grant select on order_rejection to inaivo_app;
drop policy if exists creator_or_staff_select on order_rejection;
create policy creator_or_staff_select on order_rejection for select to inaivo_app using (app_is_staff() or app_is_order_creator(order_id));
grant execute on function app_is_order_creator(uuid) to inaivo_app;

-- ---- 4b. the invoicing permit (replaces a forgeable session setting) --------------------------------------------------------------------------------------------
-- Any session can set a custom setting such as `inaivo.p1_invoice`, so a setting cannot prove that order_generate_invoice is the caller. The permit is a row that only the table owner
-- (through the internal function below, which only order_generate_invoice / order_invoice_sync call) can write: the runtime role has NO privilege on the table and no execute right on the
-- function, so ordinary application SQL cannot create one. A permit names one order and the current transaction id and is deleted again before the function returns.
create table if not exists p1_invoice_permit (order_id uuid not null, txid bigint not null, primary key (order_id, txid));
alter table p1_invoice_permit enable row level security;
alter table p1_invoice_permit force row level security;
revoke all on p1_invoice_permit from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute 'revoke all on p1_invoice_permit from inaivo_app'; end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on p1_invoice_permit from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on p1_invoice_permit from authenticated'; end if;
end $$;
drop policy if exists owner_only_permit on p1_invoice_permit;
create policy owner_only_permit on p1_invoice_permit using (current_user = (select tableowner from pg_tables where schemaname = 'public' and tablename = 'p1_invoice_permit'));
create or replace function p1_issue_permit(p_order uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  insert into p1_invoice_permit (order_id, txid) values (p_order, txid_current()) on conflict do nothing;
end $$;
create or replace function p1_clear_permit(p_order uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  delete from p1_invoice_permit where order_id = p_order and txid = txid_current();
end $$;

-- ---- 5. invoice safeguards ---------------------------------------------------------------------------------------------------------------------------------
-- (a) never an invoice for a REJECTED order (invoice_create_draft only refuses SUBMITTED / CANCELLED), whichever insert path is used; (b) while the flow is on, or once an order has been
-- prepared, the only way to invoice an order is order_generate_invoice (it names the order in a transaction-local setting). MANUAL invoices (order_id NULL) are never touched.
create or replace function invoices_p1_order_guard() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare o record;
begin
  if new.order_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.order_id is not distinct from old.order_id then return new; end if;
  select status, preparation_status into o from orders where id = new.order_id;
  if o.status = 'REJECTED' then raise exception 'a rejected order cannot be invoiced' using errcode = '55000'; end if;
  if exists (select 1 from p1_invoice_permit where order_id = new.order_id and txid = txid_current()) then return new; end if;   -- a permit only order_generate_invoice / order_invoice_sync can issue
  if o.preparation_status is not null or order_flow_enabled() then
    raise exception 'with order preparation on, an order is invoiced from its Order Preparation screen' using errcode = '55000';
  end if;
  return new;
end $$;
drop trigger if exists trg_invoices_p1_order_guard on invoices;
create trigger trg_invoices_p1_order_guard before insert or update of order_id on invoices for each row execute function invoices_p1_order_guard();

-- ---- 6. shared internals (not executable by the runtime role; the public functions below call them) ----------------------------------------------------------------
-- Locks the order and checks who may touch it. Order of locks everywhere: order row -> reservation rows of the order (by line) -> stock balance row (increases only, by product).
create or replace function p1_lock_order(p_order uuid, p_expected integer) returns orders language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare o orders%rowtype;
begin
  if app_user_id() is null or not app_is_staff() then raise exception 'only agency staff can prepare an order' using errcode = '42501'; end if;
  if not order_flow_enabled() then raise exception 'order preparation is not switched on' using errcode = '55000'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' then raise exception 'only customer orders are prepared' using errcode = '55000'; end if;
  if o.status <> 'CONFIRMED' then raise exception 'this order is %; only an accepted order can be prepared', lower(o.status) using errcode = '55000'; end if;
  if exists (select 1 from order_fulfilments where order_id = p_order) or exists (select 1 from order_items where order_id = p_order and fulfilled_pieces > 0) then
    raise exception 'part of this order has already been delivered' using errcode = '55000'; end if;
  if exists (select 1 from invoices where order_id = p_order and status not in ('DRAFT', 'CANCELLED')) then raise exception 'the invoice has already been issued' using errcode = '55000'; end if;
  if p_expected is not null and o.billing_rev <> p_expected then raise exception 'this order was changed by someone else; reload it' using errcode = '40001'; end if;
  return o;
end $$;

-- Moves each line's reservation to exactly its prepared quantity: a lower target releases the difference (no stock movement, no ledger or balance change), a higher one takes it
-- back under the balance lock and the availability rule. Target-based, so repeating it is a no-op.
create or replace function p1_apply_reservations(p_order uuid, p_actor uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare i record; rs stock_reservations%rowtype; rem bigint; d bigint; bal bigint; res bigint;
begin
  for i in select oi.id, oi.product_id, coalesce(oi.prepared_pieces, 0) as tgt, oi.fulfilled_pieces from order_items oi where oi.order_id = p_order order by oi.product_id, oi.id loop
    select * into rs from stock_reservations where order_item_id = i.id for update;
    if not found then raise exception 'a line of this order holds no reservation' using errcode = '55000'; end if;
    if rs.consumed_pieces > 0 or i.fulfilled_pieces > 0 then raise exception 'part of this order has already been delivered' using errcode = '55000'; end if;
    rem := rs.reserved_pieces - rs.consumed_pieces - rs.released_pieces;
    d := i.tgt - rem;
    if d < 0 then
      update stock_reservations set released_pieces = released_pieces - d, status = case when i.tgt = 0 then 'RELEASED' else 'ACTIVE' end, updated_at = now() where id = rs.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (rs.id, p_order, 'RELEASED', -d, 'prepared quantity lowered', p_actor);
    elsif d > 0 then
      select quantity_pieces into bal from stock_balances where product_id = i.product_id and stock_location_id = rs.stock_location_id for update;
      select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0) into res from stock_reservations where product_id = i.product_id and stock_location_id = rs.stock_location_id and status = 'ACTIVE';
      if coalesce(bal, 0) - res < d then raise exception 'insufficient_stock' using errcode = '23514'; end if;
      update stock_reservations set released_pieces = released_pieces - d, status = 'ACTIVE', updated_at = now() where id = rs.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (rs.id, p_order, 'RESERVED', d, 'prepared quantity raised', p_actor);
    end if;
  end loop;
end $$;

-- NULL when the draft invoice is exactly what the order approved; otherwise the reason it is not. Used before generation, on synchronisation and by the issue-time trigger.
create or replace function p1_invoice_mismatch(p_order uuid, p_invoice uuid) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare o orders%rowtype; v invoice_versions%rowtype; bad integer;
begin
  select * into o from orders where id = p_order;
  select vv.* into v from invoices i join invoice_versions vv on vv.id = i.current_version_id where i.id = p_invoice;
  if not found then return 'the invoice has no current version'; end if;
  if o.status = 'REJECTED' then return 'the order was rejected'; end if;
  if o.preparation_status is distinct from 'PREPARED' then return 'the order is not prepared'; end if;
  if o.discount_confirmed_rev is distinct from o.billing_rev then return 'the discount is not confirmed for the current quantities'; end if;
  select count(*) into bad from (select oi.id, oi.prepared_pieces as p from order_items oi where oi.order_id = p_order and coalesce(oi.prepared_pieces, 0) > 0) a
    full join (select order_item_id, quantity_pieces from invoice_items where invoice_version_id = v.id and line_type = 'ORDERED') b on b.order_item_id = a.id
   where a.id is null or b.order_item_id is null or a.p <> b.quantity_pieces;
  if bad > 0 then return 'the invoice lines do not match the prepared quantities'; end if;
  if v.subtotal <> o.prepared_subtotal then return 'the invoice amount does not match the prepared amount'; end if;
  if v.discount_total <> coalesce(o.discount_amount, 0) or coalesce(v.discount_type, '') <> coalesce(o.discount_type, '') or coalesce(v.discount_value, 0) <> coalesce(o.discount_value, 0) then
    return 'the invoice discount does not match the approved discount'; end if;
  if v.grand_total <> o.final_amount then return 'the invoice total does not match the approved final amount'; end if;
  if v.cgst_total + v.sgst_total + v.igst_total <> 0 then return 'the invoice carries tax; prices are tax-inclusive and no tax is added'; end if;
  return null;
end $$;

-- hard guarantee for R5: an order-generated draft cannot be ISSUED unless it matches the order's approved quantities and discount, however its lines were edited.
create or replace function invoices_p1_issue_guard() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare oid uuid; m text;
begin
  if not (old.status = 'DRAFT' and new.status = 'ISSUED') then return new; end if;
  select order_id into oid from order_billing_internal where invoice_id = new.id;
  if oid is null then return new; end if;
  m := p1_invoice_mismatch(oid, new.id);
  if m is not null then raise exception 'this invoice no longer matches its order: %', m using errcode = '55000'; end if;
  return new;
end $$;
drop trigger if exists trg_invoices_p1_issue_guard on invoices;
create trigger trg_invoices_p1_issue_guard before update of status on invoices for each row execute function invoices_p1_issue_guard();

-- ---- 7. rejection ------------------------------------------------------------------------------------------------------------------------------------------
-- The agency declines a SUBMITTED order. p_reason is shown to the order's creator; p_internal_note stays with the staff.
create or replace function order_reject(p_order uuid, p_reason text, p_internal_note text default null) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can reject an order' using errcode = '42501'; end if;
  if not order_flow_enabled() then raise exception 'order preparation is not switched on' using errcode = '55000'; end if;
  if why is null then raise exception 'a reason is required to reject an order' using errcode = '22023'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' then raise exception 'only customer orders can be rejected' using errcode = '55000'; end if;
  if o.status = 'REJECTED' then return; end if;                                                                  -- repeating the request changes nothing
  if o.status <> 'SUBMITTED' then raise exception 'this order is %; only a submitted order can be rejected', lower(o.status) using errcode = '55000'; end if;
  update orders set status = 'REJECTED', rejected_by = actor, rejected_at = now() where id = p_order;
  insert into order_rejection (order_id, reason) values (p_order, why) on conflict (order_id) do nothing;
  insert into order_billing_internal (order_id, internal_rejection_note) values (p_order, nullif(btrim(coalesce(p_internal_note, '')), ''))
    on conflict (order_id) do update set internal_rejection_note = excluded.internal_rejection_note, updated_at = now();
  perform p1_audit(actor, 'order.rejected', p_order, jsonb_build_object('reason', why));
end $$;

-- ---- 8. preparation ----------------------------------------------------------------------------------------------------------------------------------------
create or replace function order_prepare_start(p_order uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype;
begin
  o := p1_lock_order(p_order, null);
  if o.preparation_status is not null then return; end if;                                                       -- already started: nothing to do
  if exists (select 1 from order_items where order_id = p_order and unit_price is null) then raise exception 'some products on this order have no approved price yet' using errcode = '55000'; end if;
  update order_items set prepared_pieces = quantity_pieces where order_id = p_order;
  update orders set preparation_status = 'IN_PREPARATION', billing_rev = billing_rev + 1, prepared_subtotal = order_prepared_subtotal(p_order) where id = p_order;
  insert into order_billing_internal (order_id, prepared_by, prepared_at) values (p_order, actor, now()) on conflict (order_id) do update set prepared_by = actor, prepared_at = now(), updated_at = now();
  perform p1_audit(actor, 'order.preparation_started', p_order, '{}'::jsonb);
end $$;

-- p_lines: [{"orderItemId": uuid, "preparedPieces": n}]. Lines not listed keep their current prepared quantity. Any change clears the discount confirmation.
create or replace function order_prepare_set(p_order uuid, p_lines jsonb, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; l record; oi order_items%rowtype; seen uuid[] := '{}'; changed boolean := false; sub numeric; amt numeric := 0; d record;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is null then raise exception 'start the preparation first' using errcode = '55000'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'send at least one line' using errcode = '22023'; end if;
  for l in select (x ->> 'orderItemId')::uuid as item_id, (x ->> 'preparedPieces')::bigint as pieces from jsonb_array_elements(p_lines) x order by 1 loop
    if l.pieces is null or l.pieces < 0 then raise exception 'the prepared quantity must be zero or more' using errcode = '22023'; end if;
    if l.item_id = any (seen) then raise exception 'each line can appear only once' using errcode = '22023'; end if;
    seen := seen || l.item_id;
    select * into oi from order_items where id = l.item_id and order_id = p_order for update;
    if not found then raise exception 'that line is not on this order' using errcode = '22023'; end if;
    if l.pieces > oi.quantity_pieces then raise exception 'you cannot prepare more than the % pieces ordered', oi.quantity_pieces using errcode = '22023'; end if;
    if oi.prepared_pieces is distinct from l.pieces then update order_items set prepared_pieces = l.pieces where id = oi.id; changed := true; end if;
  end loop;
  if not changed then return; end if;                                                                           -- same quantities again: nothing changes, no new revision
  sub := order_prepared_subtotal(p_order);
  select * into d from order_billing_internal where order_id = p_order;
  if d.draft_discount_type is not null then                                                                      -- the draft discount follows the new quantities (and must be confirmed again)
    amt := bill_discount_amount(sub, d.draft_discount_type, d.draft_discount_value);
    update order_billing_internal set draft_discount_amount = amt, updated_at = now() where order_id = p_order;
  end if;
  update orders set preparation_status = 'IN_PREPARATION', billing_rev = billing_rev + 1, prepared_subtotal = sub, discount_type = null, discount_value = null, discount_amount = null,
         final_amount = null, discount_confirmed_rev = null where id = p_order;
  perform p1_audit(actor, 'order.prepared_changed', p_order, jsonb_build_object('lines', jsonb_array_length(p_lines), 'preparedSubtotal', sub));
end $$;

create or replace function order_prepare_confirm(p_order uuid, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status = 'PREPARED' then return; end if;                                                      -- already confirmed at this revision
  if o.preparation_status is null then raise exception 'start the preparation first' using errcode = '55000'; end if;
  if not exists (select 1 from order_items where order_id = p_order and prepared_pieces > 0) then raise exception 'prepare at least one piece, or reject or cancel the order' using errcode = '22023'; end if;
  perform p1_apply_reservations(p_order, actor);                                                                 -- same transaction: release (or take back) exactly the difference
  update orders set preparation_status = 'PREPARED', billing_rev = billing_rev + 1 where id = p_order;
  update order_billing_internal set preparation_confirmed_by = actor, preparation_confirmed_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.preparation_confirmed', p_order, jsonb_build_object('preparedSubtotal', o.prepared_subtotal));
end $$;

-- ---- 9. overall bill discount (ADMIN / OFFICE_STAFF; one discount per bill; percentage or fixed; no product-level discounts; no approval thresholds) ------------------------
-- Step 1 stores a DRAFT discount (with the internal reason and who / when); step 2 confirms it for the current quantities and publishes the customer-facing figures on the order.
create or replace function order_discount_set(p_order uuid, p_type text, p_value numeric, p_reason text, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; t text := nullif(upper(btrim(coalesce(p_type, ''))), 'NONE'); v numeric := coalesce(p_value, 0); amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before entering a discount' using errcode = '55000'; end if;
  if t = '' then t := null; end if;
  if t is not null and t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  amt := bill_discount_amount(o.prepared_subtotal, t, v);                                                        -- validates the value and the limit against the eligible subtotal
  if t is not null and v = 0 then t := null; end if;
  update order_billing_internal set draft_discount_type = t, draft_discount_value = case when t is null then null else v end, draft_discount_amount = amt,
         discount_reason = nullif(btrim(coalesce(p_reason, '')), ''), discount_applied_by = actor, discount_applied_at = now(), discount_confirmed_by = null, discount_confirmed_at = null, updated_at = now()
   where order_id = p_order;
  update orders set billing_rev = billing_rev + 1, discount_type = null, discount_value = null, discount_amount = null, final_amount = null, discount_confirmed_rev = null where id = p_order;
  perform p1_audit(actor, 'order.discount_set', p_order, jsonb_build_object('type', t, 'value', case when t is null then null else v end, 'amount', amt, 'reason', nullif(btrim(coalesce(p_reason, '')), '')));
end $$;

create or replace function order_discount_confirm(p_order uuid, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; d order_billing_internal%rowtype; amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities first' using errcode = '55000'; end if;
  select * into d from order_billing_internal where order_id = p_order;
  amt := bill_discount_amount(o.prepared_subtotal, d.draft_discount_type, d.draft_discount_value);                -- recomputed here: the stored draft amount is never trusted
  update orders set discount_type = d.draft_discount_type, discount_value = d.draft_discount_value, discount_amount = amt, final_amount = round(o.prepared_subtotal - amt, 0),
         billing_rev = billing_rev + 1, discount_confirmed_rev = billing_rev + 1 where id = p_order;
  update order_billing_internal set draft_discount_amount = amt, discount_confirmed_by = actor, discount_confirmed_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.discount_confirmed', p_order, jsonb_build_object('type', d.draft_discount_type, 'value', d.draft_discount_value, 'amount', amt, 'finalAmount', round(o.prepared_subtotal - amt, 0)));
end $$;

-- ---- 10. invoice generation and synchronisation (one transaction each; the invoice is verified against the order before the transaction can commit) ---------------------
create or replace function p1_invoice_lines(p_order uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_agg(jsonb_build_object('product_id', oi.product_id, 'packaging_option_id', oi.packaging_option_id, 'quantity_pieces', oi.prepared_pieces,
           'rate_per_case', round(oi.unit_price * (select pk.piece_quantity from product_packaging_options pk where pk.product_id = oi.product_id and pk.unit_code = 'CASE' and pk.active), 2),
           'line_type', 'ORDERED', 'order_item_id', oi.id) order by oi.id)
    from order_items oi where oi.order_id = p_order and oi.prepared_pieces > 0 $$;

create or replace function order_generate_invoice(p_order uuid, p_expected integer, p_key text default null) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid; known uuid; m text;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before generating the invoice' using errcode = '55000'; end if;
  if o.discount_confirmed_rev is distinct from o.billing_rev then raise exception 'confirm the discount (or no discount) for these quantities before generating the invoice' using errcode = '55000'; end if;
  select b.invoice_id into known from order_billing_internal b join invoices i on i.id = b.invoice_id and i.status <> 'CANCELLED' where b.order_id = p_order;
  if known is not null then                                                                                      -- repeating the request returns the same invoice, after proving it is still right
    m := p1_invoice_mismatch(p_order, known);
    if m is not null then raise exception 'the invoice draft is out of step with the order (%); synchronise it', m using errcode = '55000'; end if;
    return known;
  end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice that was not made from its preparation' using errcode = '55000'; end if;
  perform p1_issue_permit(p_order);                                                                               -- lets invoices_p1_order_guard through for THIS order, this transaction only
  inv := invoice_create_draft(o.customer_id, p_order, p_key, p1_invoice_lines(p_order), null, null);
  perform p1_clear_permit(p_order);
  if (select order_id from invoices where id = inv) is distinct from p_order then raise exception 'that idempotency key belongs to another invoice' using errcode = '22023'; end if;
  if o.discount_type is not null then perform invoice_set_discount(inv, o.discount_type, o.discount_value, null, 'INVOICE'); end if;   -- no internal reason is ever copied onto the invoice
  m := p1_invoice_mismatch(p_order, inv);
  if m is not null then raise exception 'the invoice could not be generated: %', m using errcode = '55000'; end if;   -- rolls the whole transaction back: no half-built invoice, no tax ever added
  update order_billing_internal set invoice_id = inv, invoice_generated_by = actor, invoice_generated_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.invoice_generated', p_order, jsonb_build_object('invoiceId', inv, 'finalAmount', o.final_amount));
  return inv;
end $$;

-- brings a DRAFT invoice back in line with the order after the prepared quantities or the discount changed (never touches an issued invoice). Target-based, so repeating it is a no-op.
create or replace function order_invoice_sync(p_order uuid, p_expected integer) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid; st text; m text;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' or o.discount_confirmed_rev is distinct from o.billing_rev then
    raise exception 'confirm the prepared quantities and the discount first' using errcode = '55000'; end if;
  select b.invoice_id, i.status into inv, st from order_billing_internal b join invoices i on i.id = b.invoice_id where b.order_id = p_order;
  if inv is null or st is distinct from 'DRAFT' then raise exception 'there is no draft invoice to synchronise' using errcode = '55000'; end if;
  if p1_invoice_mismatch(p_order, inv) is null then return inv; end if;
  perform p1_issue_permit(p_order);
  perform invoice_set_discount(inv, 'NONE', 0, null, 'INVOICE');                                                 -- a fixed discount from the old quantities must not exceed the new bill while it is rewritten
  perform invoice_write_lines(inv, p1_invoice_lines(p_order));
  perform p1_clear_permit(p_order);
  if o.discount_type is not null then perform invoice_set_discount(inv, o.discount_type, o.discount_value, null, 'INVOICE'); end if;
  update invoices set updated_at = clock_timestamp(), updated_by = actor where id = inv;
  m := p1_invoice_mismatch(p_order, inv);
  if m is not null then raise exception 'the invoice could not be synchronised: %', m using errcode = '55000'; end if;
  perform p1_audit(actor, 'order.invoice_synchronised', p_order, jsonb_build_object('invoiceId', inv, 'finalAmount', o.final_amount));
  return inv;
end $$;

-- what the screen needs to know without being able to call the owner-only checker: staff only, NULL when there is nothing to report.
create or replace function order_invoice_mismatch(p_order uuid) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare inv uuid;
begin
  if app_user_id() is null or not app_is_staff() then return null; end if;
  select b.invoice_id into inv from order_billing_internal b join invoices i on i.id = b.invoice_id and i.status = 'DRAFT' where b.order_id = p_order;
  if inv is null then return null; end if;
  return p1_invoice_mismatch(p_order, inv);
end $$;

-- ---- 11. privileges: the runtime role runs only the public entry points; internals stay owner-only ----------------------------------------------------------------------
revoke all on function order_flow_enabled(), bill_line_amount(bigint, bigint, numeric), order_prepared_subtotal(uuid), bill_discount_amount(numeric, text, numeric), p1_audit(uuid, text, uuid, jsonb),
  app_salesman_can_order_for(uuid), order_customer_picker(text, integer), p1_lock_order(uuid, integer), p1_issue_permit(uuid), p1_clear_permit(uuid), p1_apply_reservations(uuid, uuid), p1_invoice_mismatch(uuid, uuid), p1_invoice_lines(uuid),
  order_invoice_mismatch(uuid), order_reject(uuid, text, text), order_prepare_start(uuid), order_prepare_set(uuid, jsonb, integer), order_prepare_confirm(uuid, integer), order_discount_set(uuid, text, numeric, text, integer),
  order_discount_confirm(uuid, integer), order_generate_invoice(uuid, integer, text), order_invoice_sync(uuid, integer) from public;
grant execute on function order_flow_enabled(), order_invoice_mismatch(uuid), app_salesman_can_order_for(uuid), order_customer_picker(text, integer), order_reject(uuid, text, text), order_prepare_start(uuid),
  order_prepare_set(uuid, jsonb, integer), order_prepare_confirm(uuid, integer), order_discount_set(uuid, text, numeric, text, integer), order_discount_confirm(uuid, integer),
  order_generate_invoice(uuid, integer, text), order_invoice_sync(uuid, integer), bill_discount_amount(numeric, text, numeric) to inaivo_app;
