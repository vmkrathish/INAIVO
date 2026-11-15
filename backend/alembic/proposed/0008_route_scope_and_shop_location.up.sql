-- Proposed 0008: (1) a salesman is assigned ALL routes or one SPECIFIC route; (2) optional shop coordinates on customers.
-- Additive and non-destructive: no rows are rewritten, no column is dropped, every existing row stays valid, and RLS is unchanged
-- (the same policies keep calling the same helper functions; the helpers now understand ALL).

-- 1. Route assignment mode -------------------------------------------------------------------------------------------------------------------
-- An ALL assignment has no route row behind it (no fake route): it is route_id IS NULL with assignment_mode = 'ALL'. Existing rows default to SPECIFIC.
alter table salesman_route_assignments add column assignment_mode text not null default 'SPECIFIC';
alter table salesman_route_assignments add constraint salesman_route_assignments_mode_chk check (assignment_mode in ('ALL', 'SPECIFIC'));
alter table salesman_route_assignments alter column route_id drop not null;
alter table salesman_route_assignments add constraint salesman_route_assignments_mode_route_chk
  check ((assignment_mode = 'ALL' and route_id is null) or (assignment_mode = 'SPECIFIC' and route_id is not null));
-- 0001 already stops one route being assigned twice at once; this does the same for ALL (NULL routes never collide in that constraint).
alter table salesman_route_assignments add constraint salesman_route_assignments_all_no_overlap
  exclude using gist (salesman_id with =, daterange(effective_from, effective_to, '[]') with &&) where (assignment_mode = 'ALL');

-- Does the signed-in salesman work route r today? SPECIFIC: that exact route. ALL: any route that is active, including routes created later.
create function app_salesman_has_route(r uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from salesman_route_assignments sra
                 where sra.salesman_id = app_user_id()
                   and current_date >= sra.effective_from and (sra.effective_to is null or current_date <= sra.effective_to)
                   and ((sra.assignment_mode = 'SPECIFIC' and sra.route_id = r)
                     or (sra.assignment_mode = 'ALL' and exists (select 1 from routes rt where rt.id = r and rt.active)))) $$;
revoke all on function app_salesman_has_route(uuid) from public;
grant execute on function app_salesman_has_route(uuid) to inaivo_app;

-- The row-level-security helper used by the customers / customer_route_assignments policies. Same signature, same policies; ALL is now honoured.
create or replace function app_salesman_has_customer(c uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from customer_route_assignments cra
                 where cra.customer_id = c and current_date >= cra.effective_from and (cra.effective_to is null or current_date <= cra.effective_to)
                   and app_salesman_has_route(cra.route_id)) $$;

-- 2. Shop location ---------------------------------------------------------------------------------------------------------------------------
-- numeric(9,6): six decimals is about 0.1 m, and 9 digits holds both latitude (+/-90) and longitude (+/-180). NULL means "not set": nothing is invented.
alter table customers add column latitude numeric(9,6), add column longitude numeric(9,6), add column location_updated_at timestamptz;
alter table customers add constraint customers_location_chk
  check ((latitude is null and longitude is null) or (latitude is not null and longitude is not null and latitude between -90 and 90 and longitude between -180 and 180));
create index ix_customers_location on customers (latitude, longitude) where latitude is not null;   -- delivery planning, bounding-box and nearby lookups later
comment on column customers.latitude is 'WGS84 latitude of the shop, optional; set by an administrator on the map';
comment on column customers.longitude is 'WGS84 longitude of the shop, optional; set by an administrator on the map';
comment on column salesman_route_assignments.assignment_mode is 'ALL = every active route (route_id is NULL); SPECIFIC = exactly route_id';
