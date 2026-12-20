-- 0061 down: customers and their route rows are visible to a salesman only through his salesman_route_assignments again (the 0003 policies).
drop policy assigned on customers;
create policy assigned on customers for select to inaivo_app using (app_salesman_has_customer(id));
drop policy assigned on customer_route_assignments;
create policy assigned on customer_route_assignments for select to inaivo_app using (app_salesman_has_customer(customer_id));
drop policy salesman_read on route_stops;
create policy salesman_read on route_stops for select to inaivo_app using (app_salesman_has_route(route_id));
drop function if exists app_salesman_can_view_route(uuid);
drop function if exists app_salesman_can_view_customer(uuid);
