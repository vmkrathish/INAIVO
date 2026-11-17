-- 0028 purge the three demo routes R001 / R002 / R003 ([DEMO] Route A/B/C). Narrowly scoped: matches these exact ids AND codes AND names only.
-- Dry run found: no customers, salesman assignments, requests, stops or dispatches on them; the only reference is one closed same-day history row on R001
-- (customer_route_assignments) for a genuine customer whose current route is a different, genuine route. Only that route association is detached.
-- audit_logs rows that mention these ids are immutable history and are deliberately left untouched.
do $mig$
declare ids uuid[] := array['a726863b-e37a-4a6d-acc6-be2f3b47043c','ad9ad020-db48-477a-bdf3-da364182eddf','e1a97721-f768-4626-b159-920ab121005d']::uuid[]; n int; refs int;
begin
  select count(*) into n from routes where id = any (ids) and route_code in ('R001','R002','R003') and route_name like '[DEMO] Route %';
  if n = 0 then return; end if;                                         -- already purged
  if n <> 3 then raise exception 'expected exactly 3 demo routes, found %; nothing changed', n; end if;
  select (select count(*) from customers where route_id = any (ids)) + (select count(*) from salesman_route_assignments where route_id = any (ids))
       + (select count(*) from customer_requests where route_id = any (ids)) + (select count(*) from route_stops where route_id = any (ids))
       + (select count(*) from route_dispatch_routes where route_id = any (ids)) + (select count(*) from route_dispatch_invoices where route_id = any (ids)) into refs;
  if refs <> 0 then raise exception 'demo routes still have % live references; nothing changed', refs; end if;
  delete from customer_route_assignments where route_id = any (ids);   -- association only; the customers themselves are untouched
  delete from routes where id = any (ids);
end $mig$;
