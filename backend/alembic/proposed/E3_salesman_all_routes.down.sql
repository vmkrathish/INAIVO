-- Restores route assignments as the scope (0008).
create or replace function app_salesman_has_route(r uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from salesman_route_assignments sra
                 where sra.salesman_id = app_user_id()
                   and current_date >= sra.effective_from and (sra.effective_to is null or current_date <= sra.effective_to)
                   and ((sra.assignment_mode = 'SPECIFIC' and sra.route_id = r)
                     or (sra.assignment_mode = 'ALL' and exists (select 1 from routes rt where rt.id = r and rt.active)))) $$;
