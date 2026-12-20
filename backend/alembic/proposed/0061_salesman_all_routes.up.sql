-- 0061 up (PROPOSED, NOT APPLIED): every salesman can VIEW every customer profile (any route, or none). Nothing financial is widened.
--
-- Routes are no longer assigned to salesmen, so the customer profile (shop, owner, phone, address, location, route, status) is readable by every salesman.
-- That is ALL this migration changes. It adds two read-only helpers and re-points exactly three read policies at them:
--   * customers                   ("assigned" SELECT policy)
--   * customer_route_assignments  ("assigned" SELECT policy; this is the route information shown on the profile)
--   * route_stops                 ("salesman_read" SELECT policy; stops of every ACTIVE route)
--
-- What is deliberately NOT touched (existing permissions are preserved exactly as they are today):
--   * app_salesman_has_customer() and app_salesman_has_route() keep their 0008 definitions (they still read salesman_route_assignments). They keep deciding
--     which customers' invoices, payments, collections, bill requests and sales a salesman can see or act on, so no invoice, payment, collection, balance or
--     other financial row becomes visible to a salesman because of this migration.
--   * No row is changed or deleted; salesman_route_assignments and its history stay as they are.
--
-- Consequence to be aware of: a salesman created from now on has no salesman_route_assignments row, so he can VIEW every customer but, as before for a
-- salesman with no assignment, has no invoice / collection / sale scope until the office decides how that is granted (a separate decision, not made here).
-- Existing salesmen keep exactly the scope their current assignment gives them.

create function app_salesman_can_view_customer(c uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select app_role() = 'SALESMAN' and exists (select 1 from customers cu where cu.id = c) $$;
revoke all on function app_salesman_can_view_customer(uuid) from public;
grant execute on function app_salesman_can_view_customer(uuid) to inaivo_app;

drop policy assigned on customers;
create policy assigned on customers for select to inaivo_app using (app_salesman_can_view_customer(id));
drop policy assigned on customer_route_assignments;
create policy assigned on customer_route_assignments for select to inaivo_app using (app_salesman_can_view_customer(customer_id));

-- Route stops (the route's own ordered stops / areas) are route information, not financial data: a salesman can read them for every ACTIVE route.
create function app_salesman_can_view_route(r uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select app_role() = 'SALESMAN' and exists (select 1 from routes rt where rt.id = r and rt.active) $$;
revoke all on function app_salesman_can_view_route(uuid) from public;
grant execute on function app_salesman_can_view_route(uuid) to inaivo_app;
drop policy salesman_read on route_stops;
create policy salesman_read on route_stops for select to inaivo_app using (app_salesman_can_view_route(route_id));
