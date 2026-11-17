-- 0022: Consolidated route dispatch ("Merge Bills & Prepare Route Dispatch"). Purely additive: no existing table or row is changed.
--   * route_dispatches            one consolidated dispatch / route-sales sheet (vehicle, salesman, date, status)
--   * route_dispatch_routes       the routes a dispatch covers (many per dispatch)
--   * route_dispatch_invoices     the original invoices attached to a dispatch (the invoices themselves are never modified: an issued invoice is immutable)
--   * route_dispatch_notifications one personalised, notification-ready message per shop (status says honestly whether a provider sent it)
--   * route_dispatch_events       dispatch history (prepared, delivered, cancelled)
-- An invoice is "out for delivery" while it sits on an OUT_FOR_DELIVERY dispatch and "delivered" once that dispatch is completed. A partial unique index lets
-- an invoice be on at most one live dispatch. A dispatch never moves stock: stock moves only through vehicle loading, sales and fulfilment (no double deduction).

create table dispatch_day_counters (day date primary key, last_no integer not null check (last_no > 0));

create table route_dispatches (
  id uuid primary key default gen_random_uuid(),
  dispatch_number varchar(30) not null unique,
  dispatch_date date not null,
  vehicle_id uuid not null references vehicles(id),
  salesman_id uuid references users(id),
  status varchar(20) not null default 'OUT_FOR_DELIVERY' check (status in ('OUT_FOR_DELIVERY','COMPLETED','CANCELLED')),
  notes text,
  idempotency_key varchar(100),
  created_by uuid not null references users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz, completed_by uuid references users(id),
  cancelled_at timestamptz, cancelled_by uuid references users(id), cancel_reason text,
  constraint ck_dispatch_cancel check (status <> 'CANCELLED' or (cancelled_at is not null and cancel_reason is not null)),
  constraint ck_dispatch_complete check (status <> 'COMPLETED' or completed_at is not null)
);
create unique index uq_route_dispatch_idem on route_dispatches (created_by, idempotency_key) where idempotency_key is not null;
-- one live dispatch per vehicle per day: conflicting assignments are refused by the database itself, not only by the application
create unique index uq_route_dispatch_vehicle_day on route_dispatches (vehicle_id, dispatch_date) where status = 'OUT_FOR_DELIVERY';
create index ix_route_dispatches_date on route_dispatches (dispatch_date desc, created_at desc);
create index ix_route_dispatches_salesman on route_dispatches (salesman_id) where salesman_id is not null;

create table route_dispatch_routes (
  dispatch_id uuid not null references route_dispatches(id),
  route_id uuid not null references routes(id),
  primary key (dispatch_id, route_id)
);
create index ix_route_dispatch_routes_route on route_dispatch_routes (route_id);

create table route_dispatch_invoices (
  id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references route_dispatches(id),
  invoice_id uuid not null references invoices(id),
  customer_id uuid not null references customers(id),
  route_id uuid references routes(id),
  state varchar(20) not null default 'OUT_FOR_DELIVERY' check (state in ('OUT_FOR_DELIVERY','DELIVERED','RELEASED')),
  invoice_number varchar(40),
  invoice_total numeric(14,2) not null check (invoice_total >= 0),
  paid_at_dispatch numeric(14,2) not null check (paid_at_dispatch >= 0),
  balance_at_dispatch numeric(14,2) not null check (balance_at_dispatch >= 0),
  sequence integer not null check (sequence >= 1),
  created_at timestamptz not null default now(),
  unique (dispatch_id, invoice_id)
);
-- the heart of the duplicate guard: an invoice is on at most one dispatch that is out for delivery or delivered
create unique index uq_route_dispatch_invoice_live on route_dispatch_invoices (invoice_id) where state <> 'RELEASED';
create index ix_route_dispatch_invoices_dispatch on route_dispatch_invoices (dispatch_id, sequence);
create index ix_route_dispatch_invoices_customer on route_dispatch_invoices (customer_id);

create table route_dispatch_notifications (
  id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references route_dispatches(id),
  dispatch_invoice_id uuid not null references route_dispatch_invoices(id),
  customer_id uuid not null references customers(id),
  kind varchar(30) not null default 'DISPATCH_SCHEDULED',
  channel varchar(20) not null default 'NONE',
  recipient_phone varchar(30),
  message text not null,
  status varchar(20) not null check (status in ('NOT_CONFIGURED','NO_PHONE','PENDING','SENT','FAILED')),
  provider_ref varchar(100),
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (dispatch_invoice_id, kind)           -- a retried dispatch can never queue a second message for the same shop
);
create index ix_route_dispatch_notifications_dispatch on route_dispatch_notifications (dispatch_id);
create index ix_route_dispatch_notifications_customer on route_dispatch_notifications (customer_id);
create index ix_route_dispatch_invoices_route on route_dispatch_invoices (route_id);

create table route_dispatch_events (
  id uuid primary key default gen_random_uuid(),
  dispatch_id uuid not null references route_dispatches(id),
  event varchar(30) not null check (event in ('PREPARED','COMPLETED','CANCELLED')),
  note text,
  created_by uuid references users(id),
  created_at timestamptz not null default now()
);
create index ix_route_dispatch_events_dispatch on route_dispatch_events (dispatch_id, created_at);

create trigger trg_updated_at before update on route_dispatches for each row execute function set_updated_at();
create trigger trg_audit after insert or update or delete on route_dispatches for each row execute function audit_row_change();
create trigger trg_audit after insert or update or delete on route_dispatch_invoices for each row execute function audit_row_change();

-- history is never deleted
create trigger trg_no_delete before delete on route_dispatches for each row execute function forbid_delete();
create trigger trg_no_delete before delete on route_dispatch_invoices for each row execute function forbid_delete();
create trigger trg_no_delete before delete on route_dispatch_notifications for each row execute function forbid_delete();
create trigger trg_no_delete before delete on route_dispatch_events for each row execute function forbid_delete();

alter table dispatch_day_counters enable row level security;
alter table route_dispatches enable row level security;
alter table route_dispatch_routes enable row level security;
alter table route_dispatch_invoices enable row level security;
alter table route_dispatch_notifications enable row level security;
alter table route_dispatch_events enable row level security;

create policy staff_all on dispatch_day_counters for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy staff_all on route_dispatches for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy staff_all on route_dispatch_routes for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy staff_all on route_dispatch_invoices for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy staff_all on route_dispatch_notifications for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy staff_all on route_dispatch_events for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
-- a salesman reads the dispatches of his own vehicle (or those assigned to him); never the notifications
create policy salesman_read on route_dispatches for select to inaivo_app using (salesman_id = app_user_id() or app_salesman_has_vehicle(vehicle_id));
create policy salesman_read on route_dispatch_routes for select to inaivo_app using (exists (select 1 from route_dispatches d where d.id = dispatch_id));
create policy salesman_read on route_dispatch_invoices for select to inaivo_app using (exists (select 1 from route_dispatches d where d.id = dispatch_id));
create policy salesman_read on route_dispatch_events for select to inaivo_app using (exists (select 1 from route_dispatches d where d.id = dispatch_id));

grant select, insert, update on route_dispatches, route_dispatch_invoices, route_dispatch_notifications to inaivo_app;
grant select, insert on route_dispatch_routes, route_dispatch_events to inaivo_app;
grant select, insert, update on dispatch_day_counters to inaivo_app;
