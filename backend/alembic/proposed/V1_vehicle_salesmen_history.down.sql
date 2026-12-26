-- Restores one salesman per vehicle. REFUSES once two assignment periods of a vehicle overlap, so no history is silently lost.
do $$ begin
  if to_regclass('vehicle_assignments') is null then return; end if;
  if exists (select 1 from vehicle_assignments a join vehicle_assignments b on a.vehicle_id = b.vehicle_id and a.id < b.id and tstzrange(a.assigned_from, a.assigned_to) && tstzrange(b.assigned_from, b.assigned_to)) then
    if current_setting('inaivo.p1_down_force', true) is distinct from 'on' then raise exception 'vehicles have had several salesmen; this rollback would lose history'; end if;
    delete from vehicle_assignments b using vehicle_assignments a where a.vehicle_id = b.vehicle_id and a.id < b.id and tstzrange(a.assigned_from, a.assigned_to) && tstzrange(b.assigned_from, b.assigned_to);
  end if;
  drop function if exists vehicle_history(uuid, date, date);
  drop index if exists ix_va_vehicle;
  if exists (select 1 from pg_constraint where conname = 'va_no_overlap_pair') then
    alter table vehicle_assignments drop constraint va_no_overlap_pair;
    alter table vehicle_assignments add constraint vehicle_assignments_vehicle_id_tstzrange_excl exclude using gist (vehicle_id with =, tstzrange(assigned_from, assigned_to) with &&);
  end if;
end $$;
