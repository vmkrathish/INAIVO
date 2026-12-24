-- Restores the previous rules. No rows are changed.
drop policy if exists salesman_read on orders;
create policy salesman_read on orders for select to inaivo_app using (salesman_id = app_user_id() or created_by = app_user_id());
drop policy if exists via_order_insert on order_items;
create policy via_order_insert on order_items for insert to inaivo_app with check (exists (select 1 from orders o where o.id = order_items.order_id and o.status = 'SUBMITTED'));
drop function if exists app_salesman_delivers_order(uuid);
