-- Rollback of 0022. Refuses to run if any dispatch exists, so no history is ever dropped silently (cancel and archive deliberately first).
do $$ begin
  if exists (select 1 from route_dispatches) then raise exception '0022 rollback refused: route_dispatches holds data; export it deliberately first'; end if;
end $$;
drop table route_dispatch_events, route_dispatch_notifications, route_dispatch_invoices, route_dispatch_routes, route_dispatches, dispatch_day_counters;
