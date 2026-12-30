-- V1 (PROPOSED, not applied to production): many salesmen per vehicle, and per-vehicle daily history.
-- vehicle_assignments is already a dated junction table. Only the rule "one salesman per vehicle at a time" changes. No row is modified.
alter table vehicle_assignments drop constraint vehicle_assignments_vehicle_id_tstzrange_excl;
alter table vehicle_assignments add constraint va_no_overlap_pair exclude using gist (vehicle_id with =, salesman_id with =, tstzrange(assigned_from, assigned_to) with &&);
create index ix_va_vehicle on vehicle_assignments (vehicle_id, assigned_from desc);

-- Read-only history. ONE authorisation check: staff, or a salesman assigned to this vehicle NOW. Returns quantities only, never prices or amounts.
create function vehicle_history(p_vehicle uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare tz text; vloc uuid; res jsonb;
begin
  if app_user_id() is null or not (coalesce(app_is_staff(), false) or (app_role() = 'SALESMAN' and app_salesman_has_vehicle(p_vehicle))) then
    raise exception 'that vehicle is not assigned to you' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 30 then
    raise exception 'choose a date range of at most 31 days' using errcode = '22023'; end if;
  if not exists (select 1 from vehicles where id = p_vehicle) then raise exception 'vehicle not found' using errcode = 'P0002'; end if;
  select coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata') into tz;
  select id into vloc from stock_locations where vehicle_id = p_vehicle;

  with days as (select d::date as day, (d::date)::timestamp at time zone tz as t0, (d::date + 1)::timestamp at time zone tz as t1
                  from generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d),
  loads as (
    select (coalesce(l.approved_at, l.load_date) at time zone tz)::date as day, coalesce(l.approved_at, l.load_date) as at,
           jsonb_build_object('id', l.id, 'number', l.load_number, 'direction', l.direction, 'status', l.status, 'at', coalesce(l.approved_at, l.load_date),
             'createdBy', cu.full_name, 'approvedBy', au.full_name,
             'items', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'pieces', i.quantity_pieces, 'perCase', cs.piece_quantity) order by p.name)
                                  from vehicle_load_items i join products p on p.id = i.product_id
                                  left join product_packaging_options cs on cs.product_id = p.id and cs.unit_code = 'CASE' and cs.active
                                 where i.vehicle_load_id = l.id), '[]'::jsonb)) as j
      from vehicle_loads l join users cu on cu.id = l.created_by left join users au on au.id = l.approved_by
     where l.vehicle_id = p_vehicle and (coalesce(l.approved_at, l.load_date) at time zone tz)::date between p_from and p_to),
  stops as (
    select d.dispatch_date as day, d.created_at as at, s.invoice_id, i.order_id, s.sequence,
           exists (select 1 from stock_movements m where m.stock_location_id = vloc and m.movement_type like 'SALE%' and m.reference_id in (i.order_id, i.id)) as in_ledger,
           coalesce((select sum(ii.quantity_pieces) from invoice_items ii where ii.invoice_version_id = i.current_version_id and ii.line_type <> 'COMPLEMENTARY'), 0) as billed,
           coalesce((select sum(ii.quantity_pieces) from invoice_items ii where ii.invoice_version_id = i.current_version_id and ii.line_type = 'COMPLEMENTARY'), 0) as free,
           jsonb_build_object('invoiceId', s.invoice_id, 'invoiceNumber', s.invoice_number, 'orderId', i.order_id, 'orderNumber', o.order_number,
             'shop', c.shop_name, 'dispatchId', d.id, 'dispatchNumber', d.dispatch_number, 'status', s.state, 'at', d.created_at, 'salesman', su.full_name,
             'items', coalesce((select jsonb_agg(jsonb_build_object('name', ii.product_name_snapshot, 'pieces', ii.quantity_pieces, 'perCase', ii.pieces_per_case,
                                                                    'complimentary', ii.line_type = 'COMPLEMENTARY') order by ii.line_no)
                                  from invoice_items ii where ii.invoice_version_id = i.current_version_id), '[]'::jsonb)) as j
      from route_dispatches d join route_dispatch_invoices s on s.dispatch_id = d.id join invoices i on i.id = s.invoice_id
      join customers c on c.id = s.customer_id left join orders o on o.id = i.order_id left join users su on su.id = d.salesman_id
     where d.vehicle_id = p_vehicle and d.status <> 'CANCELLED' and s.state <> 'RELEASED' and d.dispatch_date between p_from and p_to),
  ords as (
    select (o.order_date at time zone tz)::date as day, o.order_date as at,
           jsonb_build_object('orderId', o.id, 'orderNumber', o.order_number, 'shop', c.shop_name, 'status', o.status, 'at', o.order_date, 'salesman', su.full_name,
             'invoices', coalesce((select jsonb_agg(jsonb_build_object('invoiceId', i.id, 'invoiceNumber', i.invoice_number) order by i.invoice_number)
                                     from invoices i where i.order_id = o.id and i.invoice_number is not null), '[]'::jsonb),
             'items', coalesce((select jsonb_agg(jsonb_build_object('name', oi.product_name_snapshot, 'pieces', oi.quantity_pieces, 'perCase', cs.piece_quantity) order by oi.product_name_snapshot)
                                  from order_items oi left join product_packaging_options cs on cs.product_id = oi.product_id and cs.unit_code = 'CASE' and cs.active
                                 where oi.order_id = o.id), '[]'::jsonb)) as j
      from orders o join customers c on c.id = o.customer_id left join users su on su.id = o.salesman_id
     where (o.source_location_id = vloc or o.id in (select dv.order_id from deliveries dv where dv.vehicle_id = p_vehicle and dv.order_id is not null))
       and (o.order_date at time zone tz)::date between p_from and p_to
       and o.id not in (select order_id from stops where order_id is not null))
  select jsonb_build_object(
    'vehicle', (select jsonb_build_object('id', v.id, 'vehicleName', v.vehicle_name, 'registrationNumber', v.registration_number) from vehicles v where v.id = p_vehicle),
    'salesmen', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name) order by a.assigned_from, u.full_name) from vehicle_assignments a join users u on u.id = a.salesman_id
                           where a.vehicle_id = p_vehicle and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now())), '[]'::jsonb),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', day,
        'summary', jsonb_build_object(
          'openingPieces', (select coalesce(sum(m.quantity_delta_pieces), 0) from stock_movements m where m.stock_location_id = vloc and m.created_at < days.t0),
          'loadedPieces', (select coalesce(sum(m.quantity_delta_pieces), 0) from stock_movements m where m.stock_location_id = vloc and m.movement_type = 'VEHICLE_LOAD_IN' and m.created_at >= days.t0 and m.created_at < days.t1),
          'unloadedPieces', (select coalesce(-sum(m.quantity_delta_pieces), 0) from stock_movements m where m.stock_location_id = vloc and m.movement_type = 'VEHICLE_UNLOAD_OUT' and m.created_at >= days.t0 and m.created_at < days.t1),
          -- sold and closing are unavailable (null, not zero) on a day whose dispatch bills did not pass through this vehicle's stock ledger
          'soldPieces', case when exists (select 1 from stops s where s.day = days.day and not s.in_ledger) then null else
                          (select coalesce(-sum(m.quantity_delta_pieces), 0) from stock_movements m where m.stock_location_id = vloc and m.movement_type like 'SALE%' and m.created_at >= days.t0 and m.created_at < days.t1) end,
          'closingPieces', case when exists (select 1 from stops s where s.day = days.day and not s.in_ledger) then null else
                          (select coalesce(sum(m.quantity_delta_pieces), 0) from stock_movements m where m.stock_location_id = vloc and m.created_at < days.t1) end,
          'dispatchBilledPieces', (select coalesce(sum(s.billed), 0) from stops s where s.day = days.day),
          'complimentaryPieces', (select coalesce(sum(s.free), 0) from stops s where s.day = days.day)),
        'loads', coalesce((select jsonb_agg(j order by at) from loads x where x.day = days.day), '[]'::jsonb),
        'bills', coalesce((select jsonb_agg(j order by at, sequence) from stops x where x.day = days.day), '[]'::jsonb),
        'orders', coalesce((select jsonb_agg(j order by at) from ords x where x.day = days.day), '[]'::jsonb)) order by days.day desc)
      from days where p_from = p_to or exists (select 1 from loads x where x.day = days.day) or exists (select 1 from stops x where x.day = days.day) or exists (select 1 from ords x where x.day = days.day)), '[]'::jsonb)
  ) into res;
  return res;
end $$;
revoke all on function vehicle_history(uuid, date, date) from public;
grant execute on function vehicle_history(uuid, date, date) to inaivo_app;
