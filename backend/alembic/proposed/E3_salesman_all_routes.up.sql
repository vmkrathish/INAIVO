-- E3 (PROPOSED, NOT APPLIED TO PRODUCTION): every salesman works every ACTIVE route; no per-salesman route assignment is needed.
-- app_salesman_has_customer (and every policy built on it) follows from this one function. Shops with no route stay hidden.
-- Assignment rows are kept, so the down script restores the old scoping. Run: psql -v ON_ERROR_STOP=1 -1 -f E3_salesman_all_routes.up.sql
create or replace function app_salesman_has_route(r uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select app_role() = 'SALESMAN' and exists (select 1 from routes rt where rt.id = r and rt.active) $$;
