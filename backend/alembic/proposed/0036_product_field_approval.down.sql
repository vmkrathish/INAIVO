-- Reverts 0036: restores the previous policies and trigger arguments. No data is touched.
drop trigger if exists trg_aa_staff_columns on public.products;
drop function if exists public.guard_staff_product_columns();

drop policy if exists staff_update on public.products;
create policy staff_update on public.products for update to inaivo_app
  using (app_is_admin() or (app_is_staff() and status in ('PENDING', 'REJECTED'))) with check (app_is_staff());

drop policy if exists staff_read on public.product_change_requests;
drop policy if exists staff_insert on public.product_change_requests;
drop policy if exists admin_update on public.product_change_requests;
create policy staff_all on public.product_change_requests for all to inaivo_app using (app_is_staff()) with check (app_is_staff());

drop trigger if exists trg_admin_decision on public.product_change_requests;
create trigger trg_admin_decision before insert or update on public.product_change_requests for each row
  execute function public.guard_admin_decision('status', 'PENDING', 'reviewed_by', 'reviewed_at');
