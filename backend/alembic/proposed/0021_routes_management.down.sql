-- Rollback of 0021. Refuses to run if any route stop exists, so no user data is ever dropped silently (remove the stops first, deliberately).
do $$ begin
  if exists (select 1 from route_stops) then raise exception '0021 rollback refused: route_stops holds data; delete the stops deliberately first'; end if;
end $$;
drop table route_stops;
drop trigger if exists trg_audit on routes;
drop trigger if exists trg_updated_at on routes;
alter table routes drop constraint routes_route_code_fmt, drop constraint routes_route_code_key;
drop index if exists ix_routes_vehicle;
alter table routes alter column route_code drop default;
drop sequence seq_route_code;
alter table routes drop column route_code, drop column vehicle_id, drop column responsible_user_id, drop column updated_at;
