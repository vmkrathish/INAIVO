-- 0021: Routes management. Additive: no row is rewritten except giving each existing route a generated code; nothing is dropped.
--   * routes gain a unique code, an optional default vehicle, an optional responsible staff member and an updated_at stamp
--   * route_stops: the ordered stops / areas of a route (optionally tied to an existing customer, whose address is reused, never copied)
-- Salesman and customer assignments keep using salesman_route_assignments / customer_route_assignments exactly as before.

alter table routes add column route_code varchar(30);
alter table routes add column vehicle_id uuid references vehicles(id);
alter table routes add column responsible_user_id uuid references users(id);
create index ix_routes_responsible_user on routes (responsible_user_id);
alter table routes add column updated_at timestamptz not null default now();

update routes r set route_code = 'R' || lpad(x.rn::text, 3, '0')
  from (select id, row_number() over (order by created_at, route_name, id) as rn from routes) x where x.id = r.id;
-- Routes inserted by older code (or by hand) without a code get the next generated one, so nothing that already inserts routes breaks.
create sequence seq_route_code;
select setval('seq_route_code', greatest((select count(*) from routes), 1));
alter table routes alter column route_code set default ('R' || lpad(nextval('seq_route_code')::text, 3, '0'));
alter table routes alter column route_code set not null;
grant usage, select on seq_route_code to inaivo_app;
alter table routes add constraint routes_route_code_key unique (route_code);
alter table routes add constraint routes_route_code_fmt check (route_code ~ '^[A-Z0-9][A-Z0-9_-]{1,29}$');
create index ix_routes_vehicle on routes (vehicle_id);

create trigger trg_updated_at before update on routes for each row execute function set_updated_at();
create trigger trg_audit after insert or update or delete on routes for each row execute function audit_row_change();

create table route_stops (
  id uuid primary key default gen_random_uuid(),
  route_id uuid not null references routes(id),
  sequence integer not null check (sequence >= 1),
  stop_name varchar(150) not null check (length(btrim(stop_name)) > 0),
  area varchar(150),
  notes text,
  customer_id uuid references customers(id),
  created_at timestamptz not null default now(),
  constraint route_stops_seq_key unique (route_id, sequence) deferrable initially deferred
);
create index ix_route_stops_route on route_stops (route_id, sequence);
create index ix_route_stops_customer on route_stops (customer_id) where customer_id is not null;

alter table route_stops enable row level security;
create policy staff_all on route_stops for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy salesman_read on route_stops for select to inaivo_app using (app_salesman_has_route(route_id));
grant select, insert, update, delete on route_stops to inaivo_app;
create trigger trg_audit after insert or update or delete on route_stops for each row execute function audit_row_change();
