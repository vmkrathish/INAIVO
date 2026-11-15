-- 0014_requests: salesman requests that the office reviews — new-customer / customer-location requests and bill (sale) requests.
-- Additive only: new tables, sequences, triggers and one SECURITY DEFINER function. Nothing existing is altered or dropped, and NO stock moves when a request
-- is created, edited, submitted or approved: stock is deducted exactly once, by bill_request_fulfil(), through the existing ledger function inv_post().

-- ---- customer requests (new customer, shop location) -------------------------------------------------------------------------------------------------------
create sequence seq_customer_request;
create table customer_requests (
  id uuid primary key default gen_random_uuid(),
  request_number varchar(40) not null unique,
  request_type varchar(20) not null check (request_type in ('NEW_CUSTOMER', 'LOCATION_UPDATE')),
  status varchar(20) not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED')),
  requested_by uuid not null references users(id),
  requested_at timestamptz not null default now(),
  customer_id uuid references customers(id),                       -- LOCATION_UPDATE: the customer concerned; NEW_CUSTOMER: the customer created on approval
  shop_name varchar(200), owner_name varchar(150), phone varchar(20), address text, city varchar(100), postal_code varchar(15), gstin varchar(15),
  route_id uuid references routes(id),
  latitude numeric(9, 6), longitude numeric(9, 6),
  notes text,
  dedupe_key varchar(120) not null,                                -- one open request per phone (new customer) or per customer (location)
  reviewed_by uuid references users(id), reviewed_at timestamptz, review_note text,
  check ((request_type = 'NEW_CUSTOMER' and shop_name is not null and owner_name is not null and phone is not null and address is not null and city is not null and postal_code is not null)
      or (request_type = 'LOCATION_UPDATE' and customer_id is not null and latitude is not null and longitude is not null)),
  check ((status = 'PENDING') = (reviewed_by is null)),
  check (status <> 'REJECTED' or review_note is not null)
);
create unique index uq_creq_open on customer_requests (dedupe_key) where status = 'PENDING';
create index ix_creq_status on customer_requests (status, requested_at desc);
create index ix_creq_by on customer_requests (requested_by, requested_at desc);
create index ix_creq_customer on customer_requests (customer_id) where customer_id is not null;
create index ix_creq_route on customer_requests (route_id) where route_id is not null;
create index ix_creq_reviewer on customer_requests (reviewed_by) where reviewed_by is not null;

create table customer_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references customer_requests(id),
  event varchar(20) not null check (event in ('SUBMITTED', 'APPROVED', 'REJECTED')),
  actor_id uuid not null references users(id),
  note text,
  created_at timestamptz not null default now()
);
create index ix_creqev_request on customer_request_events (request_id, created_at);
create index ix_creqev_actor on customer_request_events (actor_id);

-- ---- bill requests ------------------------------------------------------------------------------------------------------------------------------------------
create sequence seq_bill_request;
create table bill_requests (
  id uuid primary key default gen_random_uuid(),
  request_number varchar(40) not null unique,
  salesman_id uuid not null references users(id),
  customer_id uuid not null references customers(id),
  status varchar(20) not null default 'DRAFT' check (status in ('DRAFT', 'SUBMITTED', 'APPROVED', 'REJECTED', 'CANCELLED', 'FULFILLED')),
  notes text,
  client_key varchar(100),
  corrects_request_id uuid references bill_requests(id),          -- a correction of an earlier, locked and cancelled request
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  submitted_at timestamptz,
  reviewed_by uuid references users(id), reviewed_at timestamptz, review_note text,
  cancelled_by uuid references users(id), cancelled_at timestamptz, cancel_reason text,
  order_id uuid references orders(id)                              -- set once, when the sale is posted
);
create unique index uq_billreq_key on bill_requests (salesman_id, client_key) where client_key is not null;
create unique index uq_billreq_order on bill_requests (order_id) where order_id is not null;
create index ix_billreq_status on bill_requests (status, created_at desc);
create index ix_billreq_customer on bill_requests (customer_id);
create index ix_billreq_salesman on bill_requests (salesman_id, created_at desc);
create index ix_billreq_corrects on bill_requests (corrects_request_id) where corrects_request_id is not null;
create index ix_billreq_reviewer on bill_requests (reviewed_by) where reviewed_by is not null;
create index ix_billreq_canceller on bill_requests (cancelled_by) where cancelled_by is not null;

create table bill_request_items (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references bill_requests(id),
  product_id uuid not null references products(id),
  packaging_option_id uuid not null references product_packaging_options(id),
  quantity bigint not null check (quantity > 0),
  quantity_pieces bigint not null check (quantity_pieces > 0),
  unique (request_id, product_id, packaging_option_id)
);
create index ix_billitem_product on bill_request_items (product_id);
create index ix_billitem_pack on bill_request_items (packaging_option_id);

create table bill_request_events (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references bill_requests(id),
  event varchar(20) not null check (event in ('CREATED', 'SUBMITTED', 'APPROVED', 'REJECTED', 'CANCELLED', 'FULFILLED')),
  actor_id uuid not null references users(id),
  note text,
  created_at timestamptz not null default now()
);
create index ix_billev_request on bill_request_events (request_id, created_at);
create index ix_billev_actor on bill_request_events (actor_id);

-- ---- the lock: only a DRAFT can change, and only along the allowed path (enforced here, not just in the API) -----------------------------------------------
create or replace function bill_request_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'DELETE' then raise exception 'a bill request is never deleted; cancel it instead' using errcode = '55000'; end if;
  if tg_op = 'UPDATE' then
    if old.status = 'DRAFT' then
      if new.status not in ('DRAFT', 'SUBMITTED', 'CANCELLED') then raise exception 'a draft can only be submitted or cancelled' using errcode = '55000'; end if;
      if new.status <> 'DRAFT' and new.salesman_id is distinct from old.salesman_id then raise exception 'the salesman cannot change' using errcode = '55000'; end if;
    else
      if new.status = old.status and (new.customer_id <> old.customer_id or new.notes is distinct from old.notes or new.salesman_id <> old.salesman_id) then
        raise exception 'this request is locked: it is no longer a draft' using errcode = '55000';
      end if;
      if not ((old.status = 'SUBMITTED' and new.status in ('APPROVED', 'REJECTED', 'CANCELLED')) or (old.status = 'APPROVED' and new.status in ('FULFILLED', 'CANCELLED')) or new.status = old.status) then
        raise exception 'a % request cannot become %', old.status, new.status using errcode = '55000';
      end if;
    end if;
    new.updated_at := now();
  end if;
  return new;
end $$;
create trigger trg_bill_request_guard before update or delete on bill_requests for each row execute function bill_request_guard();

create or replace function bill_request_item_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare st text; rid uuid;
begin
  rid := case when tg_op = 'DELETE' then old.request_id else new.request_id end;
  select status into st from bill_requests where id = rid;
  if st is distinct from 'DRAFT' then raise exception 'this request is locked: its items can no longer change' using errcode = '55000'; end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
create trigger trg_bill_item_guard before insert or update or delete on bill_request_items for each row execute function bill_request_item_guard();

-- ---- row-level security ---------------------------------------------------------------------------------------------------------------------------------------
alter table customer_requests enable row level security;
alter table customer_request_events enable row level security;
alter table bill_requests enable row level security;
alter table bill_request_items enable row level security;
alter table bill_request_events enable row level security;

create policy staff_all on customer_requests for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy salesman_read on customer_requests for select to inaivo_app using (app_role() = 'SALESMAN' and requested_by = app_user_id());
create policy salesman_insert on customer_requests for insert to inaivo_app
  with check (app_role() = 'SALESMAN' and requested_by = app_user_id() and status = 'PENDING' and reviewed_by is null
              and (customer_id is null or app_salesman_has_customer(customer_id)));
create policy staff_all on customer_request_events for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy salesman_read on customer_request_events for select to inaivo_app using (exists (select 1 from customer_requests r where r.id = request_id and r.requested_by = app_user_id()));
create policy salesman_insert on customer_request_events for insert to inaivo_app
  with check (event = 'SUBMITTED' and actor_id = app_user_id() and exists (select 1 from customer_requests r where r.id = request_id and r.requested_by = app_user_id()));

create policy staff_read on bill_requests for select to inaivo_app using (app_is_staff());
create policy staff_update on bill_requests for update to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy salesman_read on bill_requests for select to inaivo_app using (app_role() = 'SALESMAN' and salesman_id = app_user_id());
create policy salesman_insert on bill_requests for insert to inaivo_app
  with check (app_role() = 'SALESMAN' and salesman_id = app_user_id() and status = 'DRAFT' and app_salesman_has_customer(customer_id));
create policy salesman_update on bill_requests for update to inaivo_app
  using (app_role() = 'SALESMAN' and salesman_id = app_user_id() and status = 'DRAFT')
  with check (app_role() = 'SALESMAN' and salesman_id = app_user_id() and status in ('DRAFT', 'SUBMITTED', 'CANCELLED') and app_salesman_has_customer(customer_id));
create policy staff_read on bill_request_items for select to inaivo_app using (app_is_staff());
create policy salesman_read on bill_request_items for select to inaivo_app using (exists (select 1 from bill_requests r where r.id = request_id and r.salesman_id = app_user_id()));
create policy salesman_write on bill_request_items for all to inaivo_app
  using (exists (select 1 from bill_requests r where r.id = request_id and r.salesman_id = app_user_id() and r.status = 'DRAFT' and app_role() = 'SALESMAN'))
  with check (exists (select 1 from bill_requests r where r.id = request_id and r.salesman_id = app_user_id() and r.status = 'DRAFT' and app_role() = 'SALESMAN'));
create policy staff_read on bill_request_events for select to inaivo_app using (app_is_staff());
create policy salesman_read on bill_request_events for select to inaivo_app using (exists (select 1 from bill_requests r where r.id = request_id and r.salesman_id = app_user_id()));
create policy actor_insert on bill_request_events for insert to inaivo_app with check (actor_id = app_user_id() and exists (select 1 from bill_requests r where r.id = request_id));

grant select, insert, update on customer_requests, bill_requests to inaivo_app;
grant select, insert, update, delete on bill_request_items to inaivo_app;      -- delete is allowed by policy only while the request is a draft the caller owns
grant select, insert on customer_request_events, bill_request_events to inaivo_app;
grant usage, select on seq_customer_request, seq_bill_request to inaivo_app;

-- ---- posting a sale for an approved bill request: the ONLY place a bill request touches stock ---------------------------------------------------------
-- Staff only. The request must be APPROVED. Deducts the salesman's own active vehicle exactly once (ledger reference = the new order), creates the delivered
-- FIELD_SALE order from approved prices (p_lines is priced by the API from approved prices only), then marks the request FULFILLED. A repeat call cannot deduct again.
create or replace function bill_request_fulfil(p_request uuid, p_number text, p_lines jsonb) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r bill_requests%rowtype; vloc uuid; n int; oid uuid; sub numeric; m record;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can post a bill request' using errcode = '42501'; end if;
  select * into r from bill_requests where id = p_request for update;
  if not found then raise exception 'bill request not found' using errcode = 'P0002'; end if;
  if r.status = 'FULFILLED' then return r.order_id; end if;                                             -- replay: never deduct twice
  if r.status <> 'APPROVED' then raise exception 'only an approved request can be posted' using errcode = '55000'; end if;
  select count(*) into n from stock_locations sl join vehicle_assignments a on a.vehicle_id = sl.vehicle_id join vehicles v on v.id = sl.vehicle_id
   where sl.location_type = 'VEHICLE' and sl.active and v.active and a.salesman_id = r.salesman_id and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now());
  if n = 0 then raise exception 'the salesman has no active vehicle assigned' using errcode = '55000'; end if;
  if n > 1 then raise exception 'more than one active vehicle is assigned to the salesman' using errcode = '22023'; end if;
  select sl.id into vloc from stock_locations sl join vehicle_assignments a on a.vehicle_id = sl.vehicle_id join vehicles v on v.id = sl.vehicle_id
   where sl.location_type = 'VEHICLE' and sl.active and v.active and a.salesman_id = r.salesman_id and a.assigned_from <= now() and (a.assigned_to is null or a.assigned_to > now());
  select coalesce(sum((x ->> 'lineTotal')::numeric), 0) into sub from jsonb_array_elements(p_lines) x;
  insert into orders (order_number, customer_id, salesman_id, status, subtotal, grand_total, notes, created_by, order_type, source_location_id, client_key)
  values (p_number, r.customer_id, r.salesman_id, 'DELIVERED', sub, sub, r.notes, actor, 'FIELD_SALE', vloc, 'billreq:' || r.id::text) returning id into oid;
  insert into order_items (order_id, product_id, packaging_option_id, ordered_quantity, quantity_pieces, unit_price, line_total, product_name_snapshot, product_code_snapshot, fulfilled_pieces)
  select oid, (x ->> 'productId')::uuid, (x ->> 'packagingOptionId')::uuid, (x ->> 'quantity')::bigint, (x ->> 'pieces')::bigint, (x ->> 'unitPrice')::numeric,
         (x ->> 'lineTotal')::numeric, x ->> 'name', x ->> 'code', (x ->> 'pieces')::bigint from jsonb_array_elements(p_lines) x;
  for m in select product_id, sum(quantity_pieces)::bigint as q from order_items where order_id = oid group by product_id order by product_id loop
    perform inv_post(m.product_id, vloc, 'SALE_OUT', -m.q, 'SALE', oid, null, actor, null);             -- refuses when the vehicle holds less than the sale
  end loop;
  update bill_requests set status = 'FULFILLED', order_id = oid where id = r.id;
  insert into bill_request_events (request_id, event, actor_id, note) values (r.id, 'FULFILLED', actor, p_number);
  return oid;
end $$;
revoke all on function bill_request_fulfil(uuid, text, jsonb) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function bill_request_fulfil(uuid, text, jsonb) from anon, authenticated; end if;
end $$;
grant execute on function bill_request_fulfil(uuid, text, jsonb) to inaivo_app;

-- ---- duplicate guard for new-customer requests ---------------------------------------------------------------------------------------------------------------
-- A salesman cannot read every user or customer (row-level security), so the "already registered?" test runs with owner rights and answers only PHONE / SHOP / null.
create or replace function customer_duplicate_check(p_phone text, p_shop text, p_pin text) returns text
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_user_id() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if exists (select 1 from users where phone = p_phone) then return 'PHONE'; end if;
  if exists (select 1 from customers where lower(btrim(shop_name)) = lower(btrim(p_shop)) and postal_code = p_pin) then return 'SHOP'; end if;
  return null;
end $$;
revoke all on function customer_duplicate_check(text, text, text) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function customer_duplicate_check(text, text, text) from anon, authenticated; end if;
end $$;
grant execute on function customer_duplicate_check(text, text, text) to inaivo_app;

-- Keep every INAIVO function pinned (0007 pins once; `create or replace` without a SET clause drops the pin). Idempotent.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
             and p.proname not in ('app_user_id', 'app_role', 'app_flag', 'app_is_staff', 'app_is_admin')
             and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
             and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%') loop
    execute format('alter function %s set search_path = public, pg_temp', f.sig);
  end loop;
end $$;
