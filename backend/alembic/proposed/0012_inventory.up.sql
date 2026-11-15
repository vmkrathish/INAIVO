-- Proposed 0012: centralised inventory (Phase 1). Additive only: new columns, one new table, sequences, SECURITY DEFINER posting functions and two policies.
-- Existing rows and tables are untouched. Rollback: 0012_inventory.down.sql (refuses while any adjustment, load number or inward document exists).

-- 1. extra fields on existing tables (all nullable; nothing is invented) --------------------------------------------------------------------
alter table stock_inwards add column supplier_invoice_number varchar(80);
alter table stock_inwards add column document_file_id uuid references file_assets(id);
alter table stock_inward_items add column pieces_per_case_snapshot bigint check (pieces_per_case_snapshot is null or pieces_per_case_snapshot > 0);
alter table products add column low_stock_pieces bigint check (low_stock_pieces is null or low_stock_pieces >= 0);
alter table vehicle_loads add column load_number varchar(50) unique;
alter table vehicle_loads add column godown_location_id uuid references stock_locations(id);
alter table vehicle_loads add column notes text;
alter table vehicle_loads add column approved_at timestamptz;
alter table vehicle_loads add column rejection_reason text;
alter table vehicle_loads add constraint vehicle_loads_decided_check check (status = 'PENDING' or approved_by is not null);

-- 2. adjustments, damage and shortage: requested by staff, authorised by an administrator -----------------------------------------------------
create table stock_adjustments (
  id uuid primary key default gen_random_uuid(), adjustment_number varchar(50) not null unique,
  stock_location_id uuid not null references stock_locations(id), product_id uuid not null references products(id),
  kind varchar(20) not null check (kind in ('DAMAGE','SHORTAGE','CORRECTION_ADD','CORRECTION_REMOVE')),
  quantity_pieces bigint not null check (quantity_pieces > 0), reason text not null check (length(btrim(reason)) > 0),
  status varchar(20) not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED')),
  requested_by uuid not null references users(id), requested_at timestamptz not null default now(),
  reviewed_by uuid references users(id), reviewed_at timestamptz, review_note text,
  check (status = 'PENDING' or (reviewed_by is not null and reviewed_at is not null))
);
create index ix_adj_status on stock_adjustments (status, requested_at desc);
create index ix_adj_product on stock_adjustments (product_id, stock_location_id);
create index ix_adj_location on stock_adjustments (stock_location_id);
create index ix_vl_godown on vehicle_loads (godown_location_id);
create index ix_si_document on stock_inwards (document_file_id);
alter table stock_adjustments enable row level security;
create policy staff_all on stock_adjustments for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create trigger trg_admin_decision before insert or update on stock_adjustments for each row execute function guard_admin_decision('status', 'PENDING', 'reviewed_by', 'reviewed_at');
grant select, insert, update on stock_adjustments to inaivo_app;

-- 3. reference numbers ------------------------------------------------------------------------------------------------------------------------
create sequence seq_inward; create sequence seq_vehicle_load; create sequence seq_adjustment;
grant usage, select on seq_inward, seq_vehicle_load, seq_adjustment to inaivo_app;

-- 4. the ledger: every system movement type can only be written by the posting functions below -------------------------------------------------
create unique index uq_sm_ref_once on stock_movements (reference_type, reference_id, product_id, stock_location_id, movement_type)
  where movement_type in ('VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE');
drop policy staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE'));
create policy salesman_read on stock_movements for select to inaivo_app using (app_salesman_has_location(stock_location_id));

create function inv_post(p_product uuid, p_location uuid, p_type text, p_delta bigint, p_ref_type text, p_ref uuid, p_cost numeric, p_user uuid, p_notes text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, reference_id, unit_cost, created_by, notes)
  values (p_product, p_location, p_type, p_delta, p_ref_type, p_ref, p_cost, p_user, p_notes);   -- trg_stock_apply keeps stock_balances in step and refuses negative stock
end $$;

-- 5. inward: approve or reject. Exactly once (row lock + status check + unique index), by an administrator only ------------------------------------
create function inventory_decide_inward(p_inward uuid, p_approve boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare r stock_inwards%rowtype; actor uuid := app_user_id(); i record;
begin
  if actor is null or not app_is_admin() then raise exception 'only an administrator can decide a stock inward' using errcode = '42501'; end if;
  select * into r from stock_inwards where id = p_inward for update;
  if not found then raise exception 'stock inward not found' using errcode = 'P0002'; end if;
  if r.status <> 'PENDING' then raise exception 'this stock inward has already been decided' using errcode = '55000'; end if;
  if not p_approve and (p_note is null or length(btrim(p_note)) = 0) then raise exception 'a reason is required to reject' using errcode = '22023'; end if;
  update stock_inwards set status = case when p_approve then 'APPROVED'::inward_status else 'REJECTED'::inward_status end, approved_by = actor, approved_at = now() where id = p_inward;
  insert into stock_approvals (stock_inward_id, action, action_by, reason) values (p_inward, case when p_approve then 'APPROVED'::decision_action else 'REJECTED'::decision_action end, actor, p_note);
  if p_approve then
    for i in select product_id, quantity_pieces, unit_cost from stock_inward_items where stock_inward_id = p_inward loop
      perform inv_post(i.product_id, r.destination_location_id, 'INWARD_APPROVED', i.quantity_pieces, 'STOCK_INWARD', p_inward, i.unit_cost, actor, null);
    end loop;
  end if;
end $$;

-- 6. vehicle load / unload: one transaction moves the quantity out of the source and into the destination ----------------------------------------
create function inventory_decide_load(p_load uuid, p_approve boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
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

-- 7. adjustments, damage and shortage -----------------------------------------------------------------------------------------------------------
create function inventory_decide_adjustment(p_adjustment uuid, p_approve boolean, p_note text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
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

-- 8. what customers may know: sellable godown stock per product, computed here once and never by a client --------------------------------------
create function inventory_sellable(p_products uuid[]) returns table (product_id uuid, sellable_pieces bigint)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id, coalesce(sum(b.quantity_pieces) filter (where sl.active and sl.location_type = 'GODOWN'), 0)::bigint
    from unnest(p_products) as p(id) left join stock_balances b on b.product_id = p.id left join stock_locations sl on sl.id = b.stock_location_id
   group by p.id
$$;

revoke all on function inv_post(uuid, uuid, text, bigint, text, uuid, numeric, uuid, text) from public;
revoke all on function inventory_decide_inward(uuid, boolean, text), inventory_decide_load(uuid, boolean, text), inventory_decide_adjustment(uuid, boolean, text), inventory_sellable(uuid[]) from public;
grant execute on function inventory_decide_inward(uuid, boolean, text), inventory_decide_load(uuid, boolean, text), inventory_decide_adjustment(uuid, boolean, text), inventory_sellable(uuid[]) to inaivo_app;
