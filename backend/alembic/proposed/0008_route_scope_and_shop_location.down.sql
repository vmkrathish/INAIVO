-- Down for proposed 0008. Refuses to run while any salesman is on ALL routes, so no assignment is ever silently lost.
do $$ begin
  if exists (select 1 from salesman_route_assignments where assignment_mode = 'ALL') then
    raise exception 'Cannot downgrade: some salesmen are assigned to ALL routes. Give them specific routes first.';
  end if;
end $$;

drop index if exists ix_customers_location;
alter table customers drop constraint if exists customers_location_chk;
alter table customers drop column if exists latitude, drop column if exists longitude, drop column if exists location_updated_at;

create or replace function app_salesman_has_customer(c uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from customer_route_assignments cra join salesman_route_assignments sra on sra.route_id = cra.route_id
    where cra.customer_id = c and sra.salesman_id = app_user_id()
      and current_date >= cra.effective_from and (cra.effective_to is null or current_date <= cra.effective_to)
      and current_date >= sra.effective_from and (sra.effective_to is null or current_date <= sra.effective_to)) $$;
drop function if exists app_salesman_has_route(uuid);

alter table salesman_route_assignments drop constraint if exists salesman_route_assignments_all_no_overlap;
alter table salesman_route_assignments drop constraint if exists salesman_route_assignments_mode_route_chk;
alter table salesman_route_assignments drop constraint if exists salesman_route_assignments_mode_chk;
alter table salesman_route_assignments alter column route_id set not null;
alter table salesman_route_assignments drop column if exists assignment_mode;
