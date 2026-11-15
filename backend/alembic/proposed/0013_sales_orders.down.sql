-- Rollback of 0013_sales_orders. Refuses while any data written by the new objects exists, so nothing is silently lost.
do $$ begin
  if exists (select 1 from stock_reservations) or exists (select 1 from order_fulfilments) or exists (select 1 from vehicle_closings) or exists (select 1 from return_item_outcomes) then
    raise exception '0013 rollback refused: reservations, fulfilments, closings or return outcomes exist'; end if;
  if exists (select 1 from stock_movements where movement_type in ('SALE_OUT', 'SALE_ORDER_OUT', 'RETURN_IN')) then
    raise exception '0013 rollback refused: the ledger holds movements posted by 0013 functions'; end if;
  if exists (select 1 from orders where order_type <> 'CUSTOMER_ORDER' or client_key is not null or confirmed_by is not null or cancelled_by is not null) then
    raise exception '0013 rollback refused: orders carry 0013 fields'; end if;
  if exists (select 1 from returns where order_id is not null) then raise exception '0013 rollback refused: returns carry 0013 fields'; end if;
end $$;
create or replace function inventory_decide_load(p_load uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r vehicle_loads%rowtype; actor uuid := app_user_id(); i record; vloc uuid; vact boolean; gact boolean; src uuid; dst uuid; t_out text; t_in text;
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
      perform inv_post(i.product_id, src, t_out, -i.quantity_pieces, 'VEHICLE_LOAD', p_load, null, actor, null);
      perform inv_post(i.product_id, dst, t_in, i.quantity_pieces, 'VEHICLE_LOAD', p_load, null, actor, null);
    end loop;
  end if;
  update vehicle_loads set status = case when p_approve then 'APPROVED' else 'REJECTED' end, approved_by = actor, approved_at = now(),
    rejection_reason = case when p_approve then null else p_note end where id = p_load;
end $$;
create or replace function inventory_decide_adjustment(p_adjustment uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r stock_adjustments%rowtype; actor uuid := app_user_id(); t text; d bigint;
begin
  if actor is null or not app_is_admin() then raise exception 'only an administrator can decide a stock adjustment' using errcode = '42501'; end if;
  select * into r from stock_adjustments where id = p_adjustment for update;
  if not found then raise exception 'stock adjustment not found' using errcode = 'P0002'; end if;
  if r.status <> 'PENDING' then raise exception 'this stock adjustment has already been decided' using errcode = '55000'; end if;
  if not p_approve and (p_note is null or length(btrim(p_note)) = 0) then raise exception 'a reason is required to reject' using errcode = '22023'; end if;
  update stock_adjustments set status = case when p_approve then 'APPROVED' else 'REJECTED' end, reviewed_by = actor, reviewed_at = now(), review_note = p_note where id = p_adjustment;
  if p_approve then
    t := case r.kind when 'DAMAGE' then 'DAMAGE_WRITE_OFF' when 'SHORTAGE' then 'SHORTAGE_WRITE_OFF' else r.kind end;
    d := case when r.kind = 'CORRECTION_ADD' then r.quantity_pieces else -r.quantity_pieces end;
    perform inv_post(r.product_id, r.stock_location_id, t, d, 'STOCK_ADJUSTMENT', p_adjustment, null, actor, r.reason);
  end if;
end $$;
drop function if exists inv_reserved(uuid, uuid);
drop function if exists closing_review(uuid, boolean, text);
drop function if exists closing_submit(uuid, jsonb, text, text);
drop function if exists return_resolve(uuid, jsonb, uuid, text);
drop function if exists sale_post(text, uuid, text, jsonb, text);
drop function if exists order_fulfil(uuid, text, text, uuid, jsonb);
drop function if exists order_cancel(uuid, text);
drop function if exists order_confirm(uuid, uuid);
drop function if exists order_invoice(uuid);
drop function if exists invoice_issue(uuid, uuid);
-- restore the Phase 1 definition of inventory_sellable (physical godown stock) before the availability function goes
create or replace function inventory_sellable(p_products uuid[])
returns table (product_id uuid, sellable_pieces bigint)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select p.id, coalesce(sum(b.quantity_pieces) filter (where sl.active and sl.location_type = 'GODOWN'), 0)::bigint
    from unnest(p_products) as p(id) left join stock_balances b on b.product_id = p.id left join stock_locations sl on sl.id = b.stock_location_id
   group by p.id
$$;
drop function if exists inventory_availability(uuid[]);
drop index if exists uq_sm_ref_once_p2;
drop policy staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE'));
drop table if exists vehicle_closing_items;
drop table if exists vehicle_closings;
drop sequence if exists seq_closing;
drop table if exists return_item_outcomes;
drop index if exists ix_returns_reviewer;
alter table returns drop column if exists completed_at, drop column if exists review_note, drop column if exists evidence_file_id, drop column if exists order_id;
drop table if exists order_fulfilment_items;
drop table if exists order_fulfilments;
drop table if exists stock_reservation_events;
drop table if exists stock_reservations;
drop index if exists uq_invoices_order_active;
delete from status_transitions where entity = 'order' and from_status = 'CONFIRMED' and to_status in ('DELIVERED', 'PARTIALLY_DELIVERED');
create or replace function check_order_item() returns trigger language plpgsql set search_path = public, pg_temp as $$
declare o record; p product_status;
begin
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
alter table order_items drop constraint if exists order_items_fulfilled_check;
alter table order_items drop column if exists fulfilled_pieces;
drop index if exists ix_orders_type, ix_orders_cancelled_by, ix_orders_confirmed_by, ix_orders_source_loc, uq_orders_client_key;
alter table orders drop constraint if exists orders_type_check;
alter table orders drop column if exists cancel_reason, drop column if exists cancelled_at, drop column if exists cancelled_by, drop column if exists confirmed_at, drop column if exists confirmed_by,
  drop column if exists client_key, drop column if exists source_location_id, drop column if exists order_type;
