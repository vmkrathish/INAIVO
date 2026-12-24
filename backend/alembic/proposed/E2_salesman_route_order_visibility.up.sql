-- PROPOSED (not executed in production). A salesman reads, and only reads: orders he created or is recorded on (as before), EVERY order of a shop that is on his route today
-- (whoever placed it: customer, salesman, office or administrator), and orders whose delivery is assigned to him. This is row-level security, so every list, detail and
-- child table (lines, fulfilments) follows the one rule. "On his route today" is app_salesman_has_customer, which reads the dated assignments in force: nothing is rewritten,
-- a shop that leaves his route takes its history with it, and a shop that joins brings its history. No rows are changed.
-- Run in one transaction: psql -v ON_ERROR_STOP=1 -1 -f E2_salesman_route_order_visibility.up.sql

create or replace function app_salesman_delivers_order(p_order uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from deliveries d left join invoices i on i.id = d.invoice_id
                  where d.assigned_salesman_id = app_user_id() and (d.order_id = p_order or i.order_id = p_order))
$$;

revoke all on function app_salesman_delivers_order(uuid) from public;
grant execute on function app_salesman_delivers_order(uuid) to inaivo_app;

drop policy if exists salesman_read on orders;
create policy salesman_read on orders for select to inaivo_app using (
  salesman_id = app_user_id()
  or created_by = app_user_id()
  or (app_role() = 'SALESMAN' and (app_salesman_has_customer(customer_id) or app_salesman_delivers_order(id))));

-- Seeing an order must not let a salesman write to it: lines may be added only to an order he created or is recorded on (the old policy allowed any order he could see).
drop policy if exists via_order_insert on order_items;
create policy via_order_insert on order_items for insert to inaivo_app with check (
  exists (select 1 from orders o where o.id = order_items.order_id and o.status = 'SUBMITTED'
            and (app_role() is distinct from 'SALESMAN' or o.salesman_id = app_user_id() or o.created_by = app_user_id())));
