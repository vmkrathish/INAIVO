-- LOCAL DEVELOPMENT DATABASE ONLY. Never run against production: it is not an Alembic migration and is not part of the schema the application ships with.
--
-- Hides the temporary "Test Shop" customers and everything that hangs off them (invoices, orders, payments, collections, deliveries, returns, dispatches, wallets,
-- requests) from every normal business view and calculation, WITHOUT deleting or changing a single row. Issued invoices, payment history and the stock ledger stay exactly
-- as they are; the delete/audit/financial protections are untouched.
--
-- How: a table lists the isolated customers, and one RESTRICTIVE row-level-security policy per table filters the application role's reads of their rows (lists, dashboard
-- totals, best-sellers and the payment-summary views alike, because the views run with the caller's rights). The database owner role (psql as inaivo_owner) still sees every
-- row, and so does an application session that sets app.include_test = 'on', which is how an authorised audit inspection reads the isolated history.
--
-- Run:   psql -h 127.0.0.1 -U inaivo_owner -d inaivo_ui -f backend/scripts/local_isolate_test_data.sql        (idempotent)
-- Undo:  psql ... -c "delete from local_test_isolation"      (the policies then filter nothing)

create table if not exists local_test_isolation (
  customer_id uuid primary key references customers(id),
  reason text not null default 'temporary test fixture',
  isolated_at timestamptz not null default now()
);
grant select on local_test_isolation to inaivo_app;

insert into local_test_isolation (customer_id)
select id from customers where shop_name in ('Test Shop One', 'Test Shop Two')
on conflict do nothing;

create or replace function local_is_test_customer(c uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$ select c is not null and exists (select 1 from local_test_isolation t where t.customer_id = c) $$;
grant execute on function local_is_test_customer(uuid) to inaivo_app;

-- a dispatch is isolated only when every invoice on it belongs to an isolated customer (a mixed dispatch stays visible)
create or replace function local_is_test_dispatch(d uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$ select exists (select 1 from route_dispatch_invoices di where di.dispatch_id = d)
          and not exists (select 1 from route_dispatch_invoices di where di.dispatch_id = d and not local_is_test_customer(di.customer_id)) $$;
grant execute on function local_is_test_dispatch(uuid) to inaivo_app;

do $$
declare t text;
begin
  foreach t in array array['invoices', 'orders', 'payments', 'collections', 'deliveries', 'returns', 'route_dispatch_invoices', 'wallet_accounts', 'bill_requests', 'customer_requests']
  loop
    execute format('drop policy if exists local_test_isolation on %I', t);
    execute format($p$create policy local_test_isolation on %I as restrictive for select to inaivo_app
                      using (not local_is_test_customer(customer_id) or coalesce(current_setting('app.include_test', true), '') = 'on')$p$, t);
  end loop;
  drop policy if exists local_test_isolation on route_dispatches;
  create policy local_test_isolation on route_dispatches as restrictive for select to inaivo_app
    using (not local_is_test_dispatch(id) or coalesce(current_setting('app.include_test', true), '') = 'on');
end $$;

-- ---------------------------------------------------------------------------------------------------------------------------------------------------------------
-- Disposable "ZZ " records created while testing the order / bill-request / master workflows locally. Wallet rows can never be deleted (by design), so these are kept
-- (INACTIVE, with their audit history) and hidden from the same normal views and counts. Same mechanism, same undo.
-- ---------------------------------------------------------------------------------------------------------------------------------------------------------------
insert into local_test_isolation (customer_id, reason)
select id, 'disposable workflow test' from customers where shop_name like 'ZZ %'
on conflict do nothing;

create table if not exists local_test_entities (
  kind text not null check (kind in ('product', 'route')),
  entity_id uuid not null,
  reason text not null default 'disposable workflow test',
  isolated_at timestamptz not null default now(),
  primary key (kind, entity_id)
);
grant select on local_test_entities to inaivo_app;

insert into local_test_entities (kind, entity_id) select 'product', id from products where product_code like 'ZZ-%' on conflict do nothing;
insert into local_test_entities (kind, entity_id) select 'route', id from routes where route_code like 'ZZ-%' on conflict do nothing;

create or replace function local_is_test_entity(k text, e uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$ select exists (select 1 from local_test_entities t where t.kind = k and t.entity_id = e) $$;
grant execute on function local_is_test_entity(text, uuid) to inaivo_app;

-- the sign-in account of an isolated shop is isolated with it
create or replace function local_is_test_user(u uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp
as $$ select exists (select 1 from customers c join local_test_isolation t on t.customer_id = c.id where c.user_id = u) $$;
grant execute on function local_is_test_user(uuid) to inaivo_app;

do $$
begin
  drop policy if exists local_test_isolation on customers;
  create policy local_test_isolation on customers as restrictive for select to inaivo_app
    using (not local_is_test_customer(id) or coalesce(current_setting('app.include_test', true), '') = 'on');
  drop policy if exists local_test_isolation on users;
  create policy local_test_isolation on users as restrictive for select to inaivo_app
    using (not local_is_test_user(id) or coalesce(current_setting('app.include_test', true), '') = 'on');
  drop policy if exists local_test_isolation on products;
  create policy local_test_isolation on products as restrictive for select to inaivo_app
    using (not local_is_test_entity('product', id) or coalesce(current_setting('app.include_test', true), '') = 'on');
  drop policy if exists local_test_isolation on routes;
  create policy local_test_isolation on routes as restrictive for select to inaivo_app
    using (not local_is_test_entity('route', id) or coalesce(current_setting('app.include_test', true), '') = 'on');
end $$;
