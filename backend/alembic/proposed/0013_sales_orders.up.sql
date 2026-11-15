-- 0013_sales_orders: Phase 2 — salesman sales, customer orders, stock reservations, fulfilment, returns, daily vehicle closing.
-- Additive: new columns/tables/functions only; nothing is dropped. Stock still changes ONLY through SECURITY DEFINER functions that write the append-only ledger.

-- ---- orders / order_items ---------------------------------------------------------------------------------------------------------------------------------
alter table orders
  add column order_type varchar(20) not null default 'CUSTOMER_ORDER',
  add column source_location_id uuid references stock_locations(id),
  add column client_key varchar(100),
  add column confirmed_by uuid references users(id), add column confirmed_at timestamptz,
  add column cancelled_by uuid references users(id), add column cancelled_at timestamptz, add column cancel_reason text;
alter table orders add constraint orders_type_check check (order_type in ('CUSTOMER_ORDER', 'FIELD_SALE'));
create unique index uq_orders_client_key on orders (created_by, client_key) where client_key is not null;
create index ix_orders_source_loc on orders (source_location_id) where source_location_id is not null;
create index ix_orders_confirmed_by on orders (confirmed_by) where confirmed_by is not null;
create index ix_orders_cancelled_by on orders (cancelled_by) where cancelled_by is not null;
create index ix_orders_type on orders (order_type, order_date desc);

alter table order_items add column fulfilled_pieces bigint not null default 0;
alter table order_items add constraint order_items_fulfilled_check check (fulfilled_pieces >= 0 and fulfilled_pieces <= quantity_pieces);

-- An UPDATE that only moves fulfilled_pieces must not re-run the ordering-unit rules.
create or replace function check_order_item() returns trigger language plpgsql set search_path = public, pg_temp as $$
declare o record; p product_status;
begin
  if tg_op = 'UPDATE' and new.product_id = old.product_id and new.packaging_option_id = old.packaging_option_id
     and new.ordered_quantity = old.ordered_quantity and new.quantity_pieces = old.quantity_pieces then return new; end if;
  select piece_quantity, customer_order_allowed, office_order_allowed into o from product_packaging_options
   where id = new.packaging_option_id and product_id = new.product_id and active;
  if not found then raise exception 'packaging option is not available for this product' using errcode = '23514'; end if;
  if new.quantity_pieces <> new.ordered_quantity * o.piece_quantity then
    raise exception 'quantity_pieces (%) must equal ordered quantity x pieces per unit (% x %)', new.quantity_pieces, new.ordered_quantity, o.piece_quantity using errcode = '23514';
  end if;
  if app_role() = 'CUSTOMER' and not o.customer_order_allowed then raise exception 'this unit cannot be ordered by customers' using errcode = '42501'; end if;
  if app_role() <> 'CUSTOMER' and not o.office_order_allowed then raise exception 'this unit cannot be ordered by staff' using errcode = '42501'; end if;
  select status into p from products where id = new.product_id;
  if p is distinct from 'APPROVED' then raise exception 'product is not in the active catalogue' using errcode = '55000'; end if;
  return new;
end $$;

-- Orders may be delivered straight from CONFIRMED: an invoice is a separate document and never a precondition for moving stock.
insert into status_transitions (entity, from_status, to_status) values ('order', 'CONFIRMED', 'DELIVERED'), ('order', 'CONFIRMED', 'PARTIALLY_DELIVERED') on conflict do nothing;
create unique index uq_invoices_order_active on invoices (order_id) where order_id is not null and status <> 'CANCELLED';

-- ---- reservations ----------------------------------------------------------------------------------------------------------------------------------------
create table stock_reservations (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  order_item_id uuid not null unique references order_items(id),
  product_id uuid not null references products(id),
  stock_location_id uuid not null references stock_locations(id),
  reserved_pieces bigint not null check (reserved_pieces > 0),
  consumed_pieces bigint not null default 0 check (consumed_pieces >= 0),
  released_pieces bigint not null default 0 check (released_pieces >= 0),
  status varchar(20) not null default 'ACTIVE' check (status in ('ACTIVE', 'CONSUMED', 'RELEASED')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (consumed_pieces + released_pieces <= reserved_pieces)
);
create index ix_res_order on stock_reservations (order_id);
create index ix_res_active on stock_reservations (product_id, stock_location_id) where status = 'ACTIVE';
create index ix_res_location on stock_reservations (stock_location_id);
create table stock_reservation_events (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references stock_reservations(id),
  order_id uuid not null references orders(id),
  event varchar(20) not null check (event in ('RESERVED', 'RELEASED', 'CONSUMED')),
  pieces bigint not null check (pieces > 0),
  note text,
  created_by uuid not null references users(id),
  created_at timestamptz not null default now()
);
create index ix_resev_reservation on stock_reservation_events (reservation_id, created_at);
create index ix_resev_order on stock_reservation_events (order_id, created_at);
create index ix_resev_user on stock_reservation_events (created_by);

create table order_fulfilments (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  client_key varchar(100) not null unique,
  source_type varchar(10) not null check (source_type in ('GODOWN', 'VEHICLE')),
  source_location_id uuid not null references stock_locations(id),
  created_by uuid not null references users(id),
  created_at timestamptz not null default now()
);
create index ix_ful_order on order_fulfilments (order_id);
create index ix_ful_source on order_fulfilments (source_location_id);
create index ix_ful_user on order_fulfilments (created_by);
create table order_fulfilment_items (
  id uuid primary key default gen_random_uuid(),
  fulfilment_id uuid not null references order_fulfilments(id),
  order_item_id uuid not null references order_items(id),
  product_id uuid not null references products(id),
  pieces bigint not null check (pieces > 0)
);
create index ix_fulitem_fulfilment on order_fulfilment_items (fulfilment_id);
create index ix_fulitem_orderitem on order_fulfilment_items (order_item_id);
create index ix_fulitem_product on order_fulfilment_items (product_id);

-- ---- returns ---------------------------------------------------------------------------------------------------------------------------------------------
alter table returns add column order_id uuid references orders(id), add column evidence_file_id uuid references file_assets(id), add column review_note text, add column completed_at timestamptz;
create index ix_returns_order on returns (order_id) where order_id is not null;
create index ix_returns_evidence on returns (evidence_file_id) where evidence_file_id is not null;
create index ix_returns_reviewer on returns (reviewed_by) where reviewed_by is not null;
create table return_item_outcomes (
  id uuid primary key default gen_random_uuid(),
  return_item_id uuid not null unique references return_items(id),
  outcome varchar(25) not null check (outcome in ('RESTOCK', 'DAMAGED', 'REJECTED', 'PENDING_INSPECTION')),
  stock_location_id uuid references stock_locations(id),
  note text,
  decided_by uuid not null references users(id),
  decided_at timestamptz not null default now(),
  posted_at timestamptz,
  check ((outcome in ('RESTOCK', 'DAMAGED')) = (posted_at is not null and stock_location_id is not null))
);
create index ix_rio_location on return_item_outcomes (stock_location_id) where stock_location_id is not null;
create index ix_rio_user on return_item_outcomes (decided_by);

-- ---- daily vehicle closing -------------------------------------------------------------------------------------------------------------------------------
create sequence seq_closing;
create table vehicle_closings (
  id uuid primary key default gen_random_uuid(),
  closing_number varchar(50) not null unique,
  vehicle_id uuid not null references vehicles(id),
  stock_location_id uuid not null references stock_locations(id),
  salesman_id uuid not null references users(id),
  closing_date date not null,
  status varchar(20) not null default 'SUBMITTED' check (status in ('SUBMITTED', 'REVIEWED', 'REJECTED')),
  notes text,
  submitted_at timestamptz not null default now(),
  reviewed_by uuid references users(id),
  reviewed_at timestamptz,
  review_note text,
  check (status = 'SUBMITTED' or (reviewed_by is not null and reviewed_at is not null))
);
create unique index uq_closing_vehicle_day on vehicle_closings (vehicle_id, closing_date) where status <> 'REJECTED';
create index ix_closing_location on vehicle_closings (stock_location_id);
create index ix_closing_salesman on vehicle_closings (salesman_id, closing_date desc);
create index ix_closing_status on vehicle_closings (status, closing_date desc);
create index ix_closing_reviewer on vehicle_closings (reviewed_by) where reviewed_by is not null;
create table vehicle_closing_items (
  id uuid primary key default gen_random_uuid(),
  closing_id uuid not null references vehicle_closings(id),
  product_id uuid not null references products(id),
  expected_pieces bigint not null check (expected_pieces >= 0),
  actual_pieces bigint not null check (actual_pieces >= 0),
  variance_pieces bigint generated always as (actual_pieces - expected_pieces) stored,
  adjustment_id uuid references stock_adjustments(id),
  unique (closing_id, product_id)
);
create index ix_closingitem_product on vehicle_closing_items (product_id);
create index ix_closingitem_adjustment on vehicle_closing_items (adjustment_id) where adjustment_id is not null;
grant usage, select on seq_closing to inaivo_app;
grant usage, select on doc_order_seq, doc_invoice_seq, doc_return_seq to inaivo_app;

-- ---- row-level security: the app can read what its role may see; every write goes through the functions below ------------------------------------------------
alter table stock_reservations enable row level security;
alter table stock_reservation_events enable row level security;
alter table order_fulfilments enable row level security;
alter table order_fulfilment_items enable row level security;
alter table return_item_outcomes enable row level security;
alter table vehicle_closings enable row level security;
alter table vehicle_closing_items enable row level security;
create policy staff_read on stock_reservations for select to inaivo_app using (app_is_staff());
create policy own_read on stock_reservations for select to inaivo_app using (exists (select 1 from orders o where o.id = order_id));
create policy staff_read on stock_reservation_events for select to inaivo_app using (app_is_staff());
create policy staff_read on order_fulfilments for select to inaivo_app using (app_is_staff());
create policy own_read on order_fulfilments for select to inaivo_app using (exists (select 1 from orders o where o.id = order_id));
create policy staff_read on order_fulfilment_items for select to inaivo_app using (app_is_staff());
create policy own_read on order_fulfilment_items for select to inaivo_app using (exists (select 1 from order_fulfilments f where f.id = fulfilment_id));
create policy staff_read on return_item_outcomes for select to inaivo_app using (app_is_staff());
create policy own_read on return_item_outcomes for select to inaivo_app using (exists (select 1 from return_items i where i.id = return_item_id));
create policy staff_read on vehicle_closings for select to inaivo_app using (app_is_staff());
create policy salesman_read on vehicle_closings for select to inaivo_app using (salesman_id = app_user_id() or app_salesman_has_location(stock_location_id));
create policy staff_read on vehicle_closing_items for select to inaivo_app using (app_is_staff());
create policy salesman_read on vehicle_closing_items for select to inaivo_app using (exists (select 1 from vehicle_closings c where c.id = closing_id));
grant select on stock_reservations, stock_reservation_events, order_fulfilments, order_fulfilment_items, return_item_outcomes, vehicle_closings, vehicle_closing_items to inaivo_app;
create trigger trg_events_append_only before update or delete on stock_reservation_events for each row execute function forbid_mutation();
create trigger trg_res_no_delete before delete on stock_reservations for each row execute function forbid_delete();
create trigger trg_audit after insert or update on stock_reservations for each row execute function audit_row_change();
create trigger trg_audit after insert or update on order_fulfilments for each row execute function audit_row_change();
create trigger trg_audit after insert or update on vehicle_closings for each row execute function audit_row_change();
create trigger trg_audit after insert or update on return_item_outcomes for each row execute function audit_row_change();

-- ---- ledger guard: staff can never hand-write the new movement types ----------------------------------------------------------------------------------------
drop policy staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE',
   'SALE_OUT','SALE_ORDER_OUT','RETURN_IN'));
create unique index uq_sm_ref_once_p2 on stock_movements (reference_type, reference_id, product_id, stock_location_id, movement_type)
  where movement_type in ('SALE_OUT', 'SALE_ORDER_OUT', 'RETURN_IN');

-- =====================================================================================================================================================
-- Functions. All SECURITY DEFINER, search_path pinned, executable by inaivo_app only. They check the caller's role themselves (app_role()/app_user_id()
-- come from the request's session settings), lock the rows they change, and write the ledger through inv_post (trigger-guarded, never negative).
-- =====================================================================================================================================================

-- Availability: the one calculation. physical (active godowns) - reserved (ACTIVE reservations). Pending inwards are not stock; damaged stock is never in a balance.
create or replace function inventory_availability(p_products uuid[])
returns table (product_id uuid, physical_pieces bigint, reserved_pieces bigint, available_pieces bigint)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with phys as (
    select b.product_id, sum(b.quantity_pieces)::bigint q from stock_balances b join stock_locations sl on sl.id = b.stock_location_id
     where sl.active and sl.location_type = 'GODOWN' and b.product_id = any (p_products) group by b.product_id),
  res as (
    select r.product_id, sum(r.reserved_pieces - r.consumed_pieces - r.released_pieces)::bigint q from stock_reservations r join stock_locations sl on sl.id = r.stock_location_id
     where r.status = 'ACTIVE' and sl.active and sl.location_type = 'GODOWN' and r.product_id = any (p_products) group by r.product_id)
  select p.id, coalesce(phys.q, 0), coalesce(res.q, 0), greatest(coalesce(phys.q, 0) - coalesce(res.q, 0), 0)
    from unnest(p_products) as p(id) left join phys on phys.product_id = p.id left join res on res.product_id = p.id
   where app_role() is not null
$$;

-- What customers see (status only) now reflects reservations: sellable = physical - reserved.
create or replace function inventory_sellable(p_products uuid[])
returns table (product_id uuid, sellable_pieces bigint)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select a.product_id, a.available_pieces from inventory_availability(p_products) a
$$;

-- Invoice record (internal). Never touches stock. Refuses until the agency invoice settings exist and no tax rules would have to be invented.
create or replace function invoice_issue(p_order uuid, p_actor uuid) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare o orders%rowtype; ap record; n bigint; v uuid; inv uuid;
begin
  select * into o from orders where id = p_order;
  select invoice_prefix, tax_enabled into ap from agency_profile limit 1;
  if not found or ap.invoice_prefix is null or btrim(ap.invoice_prefix) = '' then
    raise exception 'invoice setup is incomplete: set the invoice prefix in Agency Profile first' using errcode = '55000'; end if;
  if ap.tax_enabled then
    raise exception 'invoice setup is incomplete: tax invoicing is switched on but no GST/HSN rules are configured, so no invoice can be issued yet' using errcode = '55000'; end if;
  n := nextval('doc_invoice_seq');
  insert into invoices (invoice_number, customer_id, order_id, created_by)
  values (btrim(ap.invoice_prefix) || '-' || to_char(now(), 'YYMM') || '-' || lpad(n::text, 5, '0'), o.customer_id, p_order, p_actor) returning id into inv;
  insert into invoice_versions (invoice_id, version_number, subtotal, discount_total, grand_total, created_by) values (inv, 1, o.subtotal, 0, o.subtotal, p_actor) returning id into v;
  insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total)
  select v, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total from order_items where order_id = p_order;
  update invoices set current_version_id = v where id = inv;
  return inv;
end $$;

create or replace function order_invoice(p_order uuid) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can issue an invoice' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.status in ('SUBMITTED', 'CANCELLED') then raise exception 'an invoice can only be issued for a confirmed order' using errcode = '55000'; end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice' using errcode = '55000'; end if;
  inv := invoice_issue(p_order, actor);
  if o.status = 'CONFIRMED' then update orders set status = 'INVOICED' where id = p_order; end if;   -- delivered orders keep their status
  return inv;
end $$;

-- ---- reserve at confirmation ----------------------------------------------------------------------------------------------------------------------------
create or replace function order_confirm(p_order uuid, p_godown uuid default null) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; g uuid; ng int; i record; bal bigint; res bigint; rid uuid;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can confirm an order' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' then raise exception 'only customer orders are confirmed' using errcode = '55000'; end if;
  if o.status <> 'SUBMITTED' then raise exception 'this order is already %, it cannot be confirmed again', lower(o.status) using errcode = '55000'; end if;
  if p_godown is not null then
    select id into g from stock_locations where id = p_godown and location_type = 'GODOWN' and active;
    if g is null then raise exception 'that godown does not exist or is inactive' using errcode = '22023'; end if;
  else
    select count(*) into ng from stock_locations where location_type = 'GODOWN' and active;
    if ng = 0 then raise exception 'no active godown is set up yet' using errcode = '22023'; end if;
    if ng > 1 then raise exception 'choose which godown to reserve from' using errcode = '22023'; end if;
    select id into g from stock_locations where location_type = 'GODOWN' and active;
  end if;
  for i in select oi.id, oi.product_id, oi.quantity_pieces from order_items oi where oi.order_id = p_order order by oi.product_id, oi.id loop
    select quantity_pieces into bal from stock_balances where product_id = i.product_id and stock_location_id = g for update;    -- serialises competing confirmations
    select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0) into res from stock_reservations
     where product_id = i.product_id and stock_location_id = g and status = 'ACTIVE';
    if coalesce(bal, 0) - res < i.quantity_pieces then raise exception 'insufficient_stock' using errcode = '23514'; end if;
    insert into stock_reservations (order_id, order_item_id, product_id, stock_location_id, reserved_pieces) values (p_order, i.id, i.product_id, g, i.quantity_pieces) returning id into rid;
    insert into stock_reservation_events (reservation_id, order_id, event, pieces, created_by) values (rid, p_order, 'RESERVED', i.quantity_pieces, actor);
  end loop;
  update orders set status = 'CONFIRMED', confirmed_by = actor, confirmed_at = now(), source_location_id = g where id = p_order;
end $$;

-- ---- cancel: release exactly once ---------------------------------------------------------------------------------------------------------------------
create or replace function order_cancel(p_order uuid, p_reason text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; r record; rem bigint; who text := app_role();
begin
  if actor is null or who is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if who = 'CUSTOMER' then
    if o.customer_id is distinct from app_customer_id() then raise exception 'order not found' using errcode = 'P0002'; end if;
  elsif not app_is_staff() then raise exception 'you cannot cancel orders' using errcode = '42501';
  elsif p_reason is null or length(btrim(p_reason)) = 0 then raise exception 'a reason is required to cancel an order' using errcode = '22023';
  end if;
  if o.order_type <> 'CUSTOMER_ORDER' then raise exception 'only customer orders can be cancelled' using errcode = '55000'; end if;
  if o.status = 'CANCELLED' then raise exception 'this order is already cancelled' using errcode = '55000'; end if;
  if who = 'CUSTOMER' and o.status <> 'SUBMITTED' then raise exception 'this order has been confirmed by the agency; please contact the agency to cancel it' using errcode = '55000'; end if;
  if o.status not in ('SUBMITTED', 'CONFIRMED') then raise exception 'an order that is already invoiced or being delivered cannot be cancelled' using errcode = '55000'; end if;
  for r in select * from stock_reservations where order_id = p_order and status = 'ACTIVE' order by id for update loop
    rem := r.reserved_pieces - r.consumed_pieces - r.released_pieces;
    if rem > 0 then
      update stock_reservations set released_pieces = released_pieces + rem, status = 'RELEASED', updated_at = now() where id = r.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (r.id, p_order, 'RELEASED', rem, 'order cancelled', actor);
    end if;
  end loop;
  update orders set status = 'CANCELLED', cancelled_by = actor, cancelled_at = now(), cancel_reason = nullif(btrim(coalesce(p_reason, '')), '') where id = p_order;
end $$;

-- ---- fulfilment: convert reservation to deduction exactly once -------------------------------------------------------------------------------------------
create or replace function order_fulfil(p_order uuid, p_key text, p_source text, p_vehicle uuid, p_lines jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; src uuid; fid uuid; l record; oi order_items%rowtype; rs stock_reservations%rowtype; rem bigint; m record; left_over bigint; ex record;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can fulfil an order' using errcode = '42501'; end if;
  if p_key is null or btrim(p_key) = '' then raise exception 'an idempotency key is required' using errcode = '22023'; end if;
  select id, order_id into ex from order_fulfilments where client_key = p_key;
  if found then
    if ex.order_id <> p_order then raise exception 'this idempotency key was already used for another order' using errcode = '22023'; end if;
    return ex.id;                                                           -- replay: nothing is posted twice
  end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.order_type <> 'CUSTOMER_ORDER' then raise exception 'only customer orders are fulfilled here' using errcode = '55000'; end if;
  if o.status not in ('CONFIRMED', 'INVOICED', 'PARTIALLY_DELIVERED') then raise exception 'this order is %; it cannot be fulfilled', lower(o.status) using errcode = '55000'; end if;
  if p_source = 'VEHICLE' then
    select sl.id into src from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.vehicle_id = p_vehicle and sl.active and v.active;
    if src is null then raise exception 'that vehicle is not active' using errcode = '22023'; end if;
  elsif p_source = 'GODOWN' then
    select stock_location_id into src from stock_reservations where order_id = p_order limit 1;
    if src is null then raise exception 'this order holds no reservation' using errcode = '55000'; end if;
  else raise exception 'choose the godown or a vehicle as the source' using errcode = '22023'; end if;
  insert into order_fulfilments (order_id, client_key, source_type, source_location_id, created_by) values (p_order, p_key, p_source, src, actor) returning id into fid;
  for l in select (x ->> 'orderItemId')::uuid as item_id, (x ->> 'pieces')::bigint as pieces from jsonb_array_elements(p_lines) x order by 1 loop
    if l.pieces is null or l.pieces <= 0 then raise exception 'enter a quantity greater than zero' using errcode = '22023'; end if;
    select * into oi from order_items where id = l.item_id and order_id = p_order for update;
    if not found then raise exception 'that line is not on this order' using errcode = '22023'; end if;
    if l.pieces > oi.quantity_pieces - oi.fulfilled_pieces then raise exception 'more than the remaining quantity on that line' using errcode = '22023'; end if;
    select * into rs from stock_reservations where order_item_id = oi.id for update;
    if not found or rs.status <> 'ACTIVE' or rs.reserved_pieces - rs.consumed_pieces - rs.released_pieces < l.pieces then
      raise exception 'the reservation for that line is not available' using errcode = '55000'; end if;
    if p_source = 'GODOWN' then
      update stock_reservations set consumed_pieces = consumed_pieces + l.pieces, updated_at = now(),
             status = case when consumed_pieces + l.pieces + released_pieces = reserved_pieces then 'CONSUMED' else 'ACTIVE' end where id = rs.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (rs.id, p_order, 'CONSUMED', l.pieces, 'delivered from godown', actor);
    else
      update stock_reservations set released_pieces = released_pieces + l.pieces, updated_at = now(),
             status = case when consumed_pieces + l.pieces + released_pieces = reserved_pieces then 'CONSUMED' else 'ACTIVE' end where id = rs.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (rs.id, p_order, 'RELEASED', l.pieces, 'delivered from vehicle instead', actor);
    end if;
    update order_items set fulfilled_pieces = fulfilled_pieces + l.pieces where id = oi.id;
    insert into order_fulfilment_items (fulfilment_id, order_item_id, product_id, pieces) values (fid, oi.id, oi.product_id, l.pieces);
  end loop;
  if not exists (select 1 from order_fulfilment_items where fulfilment_id = fid) then raise exception 'nothing to fulfil' using errcode = '22023'; end if;
  for m in select product_id, sum(pieces)::bigint as q from order_fulfilment_items where fulfilment_id = fid group by product_id order by product_id loop
    perform inv_post(m.product_id, src, 'SALE_ORDER_OUT', -m.q, 'ORDER_FULFILMENT', fid, null, actor, null);      -- the single deduction; trigger refuses negative stock
  end loop;
  select coalesce(sum(quantity_pieces - fulfilled_pieces), 0) into left_over from order_items where order_id = p_order;
  update orders set status = case when left_over = 0 then 'DELIVERED' else 'PARTIALLY_DELIVERED' end where id = p_order and status <> case when left_over = 0 then 'DELIVERED' else 'PARTIALLY_DELIVERED' end;
  return fid;
end $$;

-- ---- salesman field sale: deducts from the salesman's own active vehicle ---------------------------------------------------------------------------------
create or replace function sale_post(p_key text, p_customer uuid, p_number text, p_lines jsonb, p_notes text) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); ex uuid; vloc uuid; n int; oid uuid; sub numeric; m record;
begin
  if actor is null or app_role() is distinct from 'SALESMAN' then raise exception 'only a salesman can record a sale' using errcode = '42501'; end if;
  if p_key is null or btrim(p_key) = '' then raise exception 'an idempotency key is required' using errcode = '22023'; end if;
  select id into ex from orders where created_by = actor and client_key = p_key;
  if found then return ex; end if;                                          -- replay
  if not app_salesman_has_customer(p_customer) then raise exception 'this customer is not on your route' using errcode = '42501'; end if;
  select count(*) into n from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.location_type = 'VEHICLE' and sl.active and v.active and app_salesman_has_location(sl.id);
  if n = 0 then raise exception 'you have no active vehicle assigned' using errcode = '55000'; end if;
  if n > 1 then raise exception 'more than one active vehicle is assigned to you; ask the office' using errcode = '22023'; end if;
  select sl.id into vloc from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.location_type = 'VEHICLE' and sl.active and v.active and app_salesman_has_location(sl.id);
  select coalesce(sum((x ->> 'lineTotal')::numeric), 0) into sub from jsonb_array_elements(p_lines) x;
  insert into orders (order_number, customer_id, salesman_id, status, subtotal, grand_total, notes, created_by, order_type, source_location_id, client_key)
  values (p_number, p_customer, actor, 'DELIVERED', sub, sub, nullif(btrim(coalesce(p_notes, '')), ''), actor, 'FIELD_SALE', vloc, p_key) returning id into oid;
  insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot, fulfilled_pieces)
  select oid, (x ->> 'productId')::uuid, (x ->> 'packagingOptionId')::uuid, (x ->> 'quantity')::bigint, (x ->> 'pieces')::bigint, (x ->> 'unitPrice')::numeric,
         (x ->> 'lineTotal')::numeric, x ->> 'name', x ->> 'code', (x ->> 'pieces')::bigint from jsonb_array_elements(p_lines) x;
  for m in select product_id, sum(quantity_pieces)::bigint as q from order_items where order_id = oid group by product_id order by product_id loop
    perform inv_post(m.product_id, vloc, 'SALE_OUT', -m.q, 'SALE', oid, null, actor, null);                        -- refuses when the vehicle holds less than the sale
  end loop;
  return oid;
end $$;

-- ---- returns: review, inspect and post to the ledger once per item --------------------------------------------------------------------------------------
-- p_decisions: [{"itemId": uuid, "outcome": "RESTOCK|DAMAGED|REJECTED|PENDING_INSPECTION", "approvedPieces": n}]. First call (status REQUESTED) must decide every item;
-- a later call (status APPROVED) resolves only items left PENDING_INSPECTION. Damaged outcomes need an administrator. Each posted item has its own ledger reference.
create or replace function return_resolve(p_return uuid, p_decisions jsonb, p_location uuid, p_note text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r returns%rowtype; d record; it return_items%rowtype; oc return_item_outcomes%rowtype; loc uuid; ng int; is_first boolean; ap bigint; cap bigint; ndec int; nitems int; npend int; nrej int; has_oc boolean;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can review a return' using errcode = '42501'; end if;
  select * into r from returns where id = p_return for update;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
  if r.status not in ('REQUESTED', 'APPROVED') then raise exception 'this return has already been completed or rejected' using errcode = '55000'; end if;
  is_first := r.status = 'REQUESTED';
  if p_location is not null then
    select id into loc from stock_locations where id = p_location and active;
    if loc is null then raise exception 'that stock location does not exist or is inactive' using errcode = '22023'; end if;
  else
    select count(*) into ng from stock_locations where location_type = 'GODOWN' and active;
    if ng <> 1 then raise exception 'choose where the returned stock is received' using errcode = '22023'; end if;
    select id into loc from stock_locations where location_type = 'GODOWN' and active;
  end if;
  for d in select (x ->> 'itemId')::uuid as item_id, x ->> 'outcome' as outcome, (x ->> 'approvedPieces')::bigint as approved from jsonb_array_elements(p_decisions) x order by 1 loop
    if d.outcome not in ('RESTOCK', 'DAMAGED', 'REJECTED', 'PENDING_INSPECTION') then raise exception 'unknown return outcome' using errcode = '22023'; end if;
    select * into it from return_items where id = d.item_id and return_id = p_return for update;
    if not found then raise exception 'that item is not on this return' using errcode = '22023'; end if;
    select * into oc from return_item_outcomes where return_item_id = it.id;
    has_oc := found;
    if has_oc and oc.outcome <> 'PENDING_INSPECTION' then raise exception 'this item has already been decided' using errcode = '55000'; end if;
    if not is_first and not has_oc then raise exception 'this item is not waiting for inspection' using errcode = '55000'; end if;
    if d.outcome = 'REJECTED' then ap := 0;
    else
      ap := coalesce(d.approved, case when is_first then it.quantity_pieces else it.approved_quantity_pieces end);
      cap := case when is_first then it.quantity_pieces else it.approved_quantity_pieces end;
      if ap < 1 or ap > cap then raise exception 'approved quantity is outside what was returned' using errcode = '22023'; end if;
    end if;
    if d.outcome = 'DAMAGED' and not app_is_admin() then raise exception 'only an administrator can approve a damaged return' using errcode = '42501'; end if;
    update return_items set approved_quantity_pieces = ap, approved_value = round(unit_value * ap, 2) where id = it.id;
    if d.outcome in ('RESTOCK', 'DAMAGED') then
      perform inv_post(it.product_id, loc, 'RETURN_IN', ap, 'RETURN_ITEM', it.id, null, actor, null);
      if d.outcome = 'DAMAGED' then perform inv_post(it.product_id, loc, 'DAMAGE_WRITE_OFF', -ap, 'RETURN_ITEM', it.id, null, actor, 'returned damaged'); end if;
    end if;
    if has_oc then
      update return_item_outcomes set outcome = d.outcome, stock_location_id = case when d.outcome in ('RESTOCK', 'DAMAGED') then loc end, decided_by = actor, decided_at = now(),
             posted_at = case when d.outcome in ('RESTOCK', 'DAMAGED') then now() end, note = nullif(btrim(coalesce(p_note, '')), '') where id = oc.id;
    else
      insert into return_item_outcomes (return_item_id, outcome, stock_location_id, decided_by, posted_at, note)
      values (it.id, d.outcome, case when d.outcome in ('RESTOCK', 'DAMAGED') then loc end, actor, case when d.outcome in ('RESTOCK', 'DAMAGED') then now() end, nullif(btrim(coalesce(p_note, '')), ''));
    end if;
  end loop;
  select count(*) into nitems from return_items where return_id = p_return;
  select count(*), count(*) filter (where o.outcome = 'PENDING_INSPECTION'), count(*) filter (where o.outcome = 'REJECTED') into ndec, npend, nrej
    from return_item_outcomes o join return_items i on i.id = o.return_item_id where i.return_id = p_return;
  if is_first then
    if ndec <> nitems then raise exception 'decide every item on the return' using errcode = '22023'; end if;
    if nrej = nitems then
      if p_note is null or length(btrim(p_note)) = 0 then raise exception 'a reason is required to reject a return' using errcode = '22023'; end if;
      update returns set status = 'REJECTED', reviewed_by = actor, reviewed_at = now(), review_note = btrim(p_note) where id = p_return;
      return;
    end if;
    update returns set status = 'APPROVED', reviewed_by = actor, reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = p_return;
  end if;
  if npend = 0 then update returns set status = 'COMPLETED', completed_at = now() where id = p_return; end if;
end $$;

-- ---- daily vehicle closing -------------------------------------------------------------------------------------------------------------------------------
-- p_lines: [{"productId": uuid, "actualPieces": n}]. Expected is read from the LEDGER here, never accepted from the client. One closing per vehicle per agency-local day.
create or replace function closing_submit(p_vehicle uuid, p_lines jsonb, p_notes text, p_number text) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); vloc uuid; today date; cid uuid; r record; act bigint; seen int := 0; tz text;
begin
  if actor is null or app_role() is distinct from 'SALESMAN' then raise exception 'only a salesman can submit a closing' using errcode = '42501'; end if;
  select sl.id into vloc from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.vehicle_id = p_vehicle and sl.active and v.active;
  if vloc is null or not app_salesman_has_location(vloc) then raise exception 'that vehicle is not assigned to you' using errcode = '42501'; end if;
  select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata') into tz;
  today := (now() at time zone tz)::date;
  if exists (select 1 from vehicle_closings where vehicle_id = p_vehicle and closing_date = today and status <> 'REJECTED') then
    raise exception 'today''s closing for this vehicle has already been submitted' using errcode = '55000'; end if;
  insert into vehicle_closings (closing_number, vehicle_id, stock_location_id, salesman_id, closing_date, notes)
  values (p_number, p_vehicle, vloc, actor, today, nullif(btrim(coalesce(p_notes, '')), '')) returning id into cid;
  for r in
    select pid, coalesce((select sum(m.quantity_delta_pieces) from stock_movements m where m.product_id = pid and m.stock_location_id = vloc), 0)::bigint as expected
      from (select product_id as pid from stock_movements where stock_location_id = vloc
            union select (x ->> 'productId')::uuid from jsonb_array_elements(p_lines) x) q order by pid
  loop
    select (x ->> 'actualPieces')::bigint into act from jsonb_array_elements(p_lines) x where (x ->> 'productId')::uuid = r.pid limit 1;
    if act is null then
      if r.expected <> 0 then raise exception 'count every product on the vehicle (a product is missing from your count)' using errcode = '22023'; end if;
      continue;
    end if;
    if act < 0 then raise exception 'a counted quantity cannot be negative' using errcode = '22023'; end if;
    insert into vehicle_closing_items (closing_id, product_id, expected_pieces, actual_pieces) values (cid, r.pid, r.expected, act);
    seen := seen + 1;
  end loop;
  if seen = 0 then raise exception 'there is nothing to close: the vehicle holds no stock' using errcode = '22023'; end if;
  return cid;
end $$;

-- Office Staff or Admin verifies the count. Approving a count does NOT change stock: each variance becomes a PENDING adjustment that only an administrator can approve
-- (the Phase 1 workflow), and only that approval posts to the ledger.
create or replace function closing_review(p_closing uuid, p_approve boolean, p_note text) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); c vehicle_closings%rowtype; i record; aid uuid; kind text;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can review a closing' using errcode = '42501'; end if;
  select * into c from vehicle_closings where id = p_closing for update;
  if not found then raise exception 'closing not found' using errcode = 'P0002'; end if;
  if c.status <> 'SUBMITTED' then raise exception 'this closing has already been reviewed' using errcode = '55000'; end if;
  if not p_approve and (p_note is null or length(btrim(p_note)) = 0) then raise exception 'a reason is required to send a closing back' using errcode = '22023'; end if;
  if p_approve then
    for i in select * from vehicle_closing_items where closing_id = p_closing and variance_pieces <> 0 order by product_id loop
      kind := case when i.variance_pieces < 0 then 'SHORTAGE' else 'CORRECTION_ADD' end;
      insert into stock_adjustments (adjustment_number, stock_location_id, product_id, kind, quantity_pieces, reason, requested_by)
      values ('ADJ-' || to_char(now(), 'YYMM') || '-' || lpad(nextval('seq_adjustment')::text, 5, '0'), c.stock_location_id, i.product_id, kind, abs(i.variance_pieces),
              'Daily closing ' || c.closing_number || ': counted ' || i.actual_pieces || ', ledger expected ' || i.expected_pieces, actor) returning id into aid;
      update vehicle_closing_items set adjustment_id = aid where id = i.id;
    end loop;
  end if;
  update vehicle_closings set status = case when p_approve then 'REVIEWED' else 'REJECTED' end, reviewed_by = actor, reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = p_closing;
end $$;

-- ---- privileges ------------------------------------------------------------------------------------------------------------------------------------------
revoke all on function inventory_availability(uuid[]), invoice_issue(uuid, uuid), order_invoice(uuid), order_confirm(uuid, uuid), order_cancel(uuid, text), order_fulfil(uuid, text, text, uuid, jsonb),
  sale_post(text, uuid, text, jsonb, text), return_resolve(uuid, jsonb, uuid, text), closing_submit(uuid, jsonb, text, text), closing_review(uuid, boolean, text) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on function inventory_availability(uuid[]), invoice_issue(uuid, uuid), order_invoice(uuid), order_confirm(uuid, uuid), order_cancel(uuid, text), order_fulfil(uuid, text, text, uuid, jsonb),
      sale_post(text, uuid, text, jsonb, text), return_resolve(uuid, jsonb, uuid, text), closing_submit(uuid, jsonb, text, text), closing_review(uuid, boolean, text) from anon, authenticated;
    revoke all on function inventory_sellable(uuid[]) from anon, authenticated;
  end if;
end $$;
grant execute on function inventory_availability(uuid[]), order_invoice(uuid), order_confirm(uuid, uuid), order_cancel(uuid, text), order_fulfil(uuid, text, text, uuid, jsonb),
  sale_post(text, uuid, text, jsonb, text), return_resolve(uuid, jsonb, uuid, text), closing_submit(uuid, jsonb, text, text), closing_review(uuid, boolean, text), inventory_sellable(uuid[]) to inaivo_app;

-- ---- reserved stock can never be loaded onto a vehicle or written off -------------------------------------------------------------------------------------
create or replace function inv_reserved(p_product uuid, p_location uuid) returns bigint
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(reserved_pieces - consumed_pieces - released_pieces), 0)::bigint from stock_reservations where product_id = p_product and stock_location_id = p_location and status = 'ACTIVE'
$$;
revoke all on function inv_reserved(uuid, uuid) from public;

create or replace function inventory_decide_load(p_load uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r vehicle_loads%rowtype; actor uuid := app_user_id(); i record; vloc uuid; vact boolean; gact boolean; src uuid; dst uuid; t_out text; t_in text; bal bigint;
begin
  if actor is null or not app_is_admin() then raise exception 'only an administrator can approve a vehicle load' using errcode = '42501'; end if;
  select * into r from vehicle_loads where id = p_load for update;
  if not found then raise exception 'vehicle load not found' using errcode = 'P0002'; end if;
  if r.status <> 'PENDING' then raise exception 'this vehicle load has already been decided' using errcode = '55000'; end if;
  if not p_approve and (p_note is null or length(btrim(p_note)) = 0) then raise exception 'a reason is required to reject' using errcode = '22023'; end if;
  if p_approve then
    if r.godown_location_id is null then raise exception 'the godown is missing on this vehicle load' using errcode = '23514'; end if;
    select sl.id, v.active into vloc, vact from stock_locations sl join vehicles v on v.id = sl.vehicle_id where sl.vehicle_id = r.vehicle_id;
    if vloc is null then raise exception 'this vehicle has no stock location' using errcode = '23514'; end if;
    select active into gact from stock_locations where id = r.godown_location_id and location_type = 'GODOWN';
    if vact is distinct from true or gact is distinct from true then raise exception 'the vehicle or the godown is inactive' using errcode = '55000'; end if;
    if r.direction = 'LOAD' then src := r.godown_location_id; dst := vloc; t_out := 'VEHICLE_LOAD_OUT'; t_in := 'VEHICLE_LOAD_IN';
    else src := vloc; dst := r.godown_location_id; t_out := 'VEHICLE_UNLOAD_OUT'; t_in := 'VEHICLE_UNLOAD_IN'; end if;
    for i in select product_id, quantity_pieces from vehicle_load_items where vehicle_load_id = p_load order by product_id loop
      if r.direction = 'LOAD' then
        select quantity_pieces into bal from stock_balances where product_id = i.product_id and stock_location_id = src for update;
        if coalesce(bal, 0) - inv_reserved(i.product_id, src) < i.quantity_pieces then raise exception 'insufficient_stock' using errcode = '23514'; end if;   -- reserved pieces are not loadable
      end if;
      perform inv_post(i.product_id, src, t_out, -i.quantity_pieces, 'VEHICLE_LOAD', p_load, null, actor, null);
      perform inv_post(i.product_id, dst, t_in, i.quantity_pieces, 'VEHICLE_LOAD', p_load, null, actor, null);
    end loop;
  end if;
  update vehicle_loads set status = case when p_approve then 'APPROVED' else 'REJECTED' end, approved_by = actor, approved_at = now(),
    rejection_reason = case when p_approve then null else p_note end where id = p_load;
end $$;

create or replace function inventory_decide_adjustment(p_adjustment uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r stock_adjustments%rowtype; actor uuid := app_user_id(); t text; d bigint; bal bigint; gd boolean;
begin
  if actor is null or not app_is_admin() then raise exception 'only an administrator can decide a stock adjustment' using errcode = '42501'; end if;
  select * into r from stock_adjustments where id = p_adjustment for update;
  if not found then raise exception 'stock adjustment not found' using errcode = 'P0002'; end if;
  if r.status <> 'PENDING' then raise exception 'this stock adjustment has already been decided' using errcode = '55000'; end if;
  if not p_approve and (p_note is null or length(btrim(p_note)) = 0) then raise exception 'a reason is required to reject' using errcode = '22023'; end if;
  if p_approve and r.kind <> 'CORRECTION_ADD' then
    select location_type = 'GODOWN' into gd from stock_locations where id = r.stock_location_id;
    if gd then
      select quantity_pieces into bal from stock_balances where product_id = r.product_id and stock_location_id = r.stock_location_id for update;
      if coalesce(bal, 0) - inv_reserved(r.product_id, r.stock_location_id) < r.quantity_pieces then raise exception 'insufficient_stock' using errcode = '23514'; end if;   -- reserved pieces are not removable
    end if;
  end if;
  update stock_adjustments set status = case when p_approve then 'APPROVED' else 'REJECTED' end, reviewed_by = actor, reviewed_at = now(), review_note = p_note where id = p_adjustment;
  if p_approve then
    t := case r.kind when 'DAMAGE' then 'DAMAGE_WRITE_OFF' when 'SHORTAGE' then 'SHORTAGE_WRITE_OFF' else r.kind end;
    d := case when r.kind = 'CORRECTION_ADD' then r.quantity_pieces else -r.quantity_pieces end;
    perform inv_post(r.product_id, r.stock_location_id, t, d, 'STOCK_ADJUSTMENT', p_adjustment, null, actor, r.reason);
  end if;
end $$;

-- Keep every INAIVO function pinned (0007 pins once; `create or replace` without a SET clause drops the pin). Idempotent.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
             and p.proname not in ('app_user_id', 'app_role', 'app_flag', 'app_is_staff', 'app_is_admin')
             and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
             and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%') loop
    execute format('alter function %s set search_path = public, pg_temp', f.sig);
  end loop;
end $$;
