-- Demo data reset for a DISPOSABLE scratch / demo / test database ONLY. Never run against production.
-- Clears the stock ledger, inwards, loads, adjustments, orders, reservations, invoices, returns, closings and the new request tables so the demo seed starts from an
-- empty ledger and can reconcile exactly. Users, customers, products, prices, routes, suppliers, vehicles and the agency profile are NOT touched (checked below).
-- Run as the table owner:  psql -h 127.0.0.1 -p 5433 -U inaivo_owner -d inaivo_scratch -v ON_ERROR_STOP=1 -f demo_scratch_reset.sql
begin;
do $$ begin
  if current_database() !~ '(scratch|demo|test)' then raise exception 'refusing to run: % is not a scratch / demo / test database', current_database(); end if;
  if inet_server_port() <> 5433 then raise exception 'refusing to run: not the local disposable server'; end if;
end $$;

create temp table _keep as
  select 'users' t, count(*) n from users union all select 'customers', count(*) from customers union all select 'products', count(*) from products
  union all select 'product_prices', count(*) from product_prices union all select 'routes', count(*) from routes union all select 'suppliers', count(*) from suppliers
  union all select 'vehicles', count(*) from vehicles union all select 'stock_locations', count(*) from stock_locations union all select 'agency_profile', count(*) from agency_profile
  union all select 'wallet_accounts', count(*) from wallet_accounts;

-- the ledger tables refuse every mutation, truncation included. On a disposable database only, switch their guards off for this one transaction.
do $$ declare t record; begin for t in select tablename from pg_tables where schemaname = 'public' loop execute format('alter table public.%I disable trigger user', t.tablename); end loop; end $$;
truncate table bill_request_events, bill_request_items, bill_requests, customer_request_events, customer_requests,
               vehicle_closing_items, vehicle_closings, return_item_outcomes, return_items, returns,
               order_fulfilment_items, order_fulfilments, stock_reservation_events, stock_reservations, invoices, order_items, orders,
               stock_movements, stock_balances, stock_adjustments, vehicle_load_items, vehicle_loads, stock_inward_items, stock_approvals, stock_inwards
  restart identity cascade;


do $$ declare t record; begin for t in select tablename from pg_tables where schemaname = 'public' loop execute format('alter table public.%I enable trigger user', t.tablename); end loop; end $$;

do $$ declare bad text; begin
  select string_agg(k.t || ': ' || k.n || ' -> ' || c.n, ', ') into bad from _keep k join (
    select 'users' t, count(*) n from users union all select 'customers', count(*) from customers union all select 'products', count(*) from products
    union all select 'product_prices', count(*) from product_prices union all select 'routes', count(*) from routes union all select 'suppliers', count(*) from suppliers
    union all select 'vehicles', count(*) from vehicles union all select 'stock_locations', count(*) from stock_locations union all select 'agency_profile', count(*) from agency_profile
    union all select 'wallet_accounts', count(*) from wallet_accounts) c on c.t = k.t where c.n <> k.n;
  if bad is not null then raise exception 'reset would remove master data (%), rolled back', bad; end if;
end $$;
update vehicle_assignments set assigned_to = now() where assigned_to is null;      -- demo vehicles are re-assigned by the seed
commit;
