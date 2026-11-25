-- 0036: field-level product approval.
-- Office staff may edit an APPROVED product, but the database lets them change only name, HSN code and image; every other column (brand, category,
-- manufacturer, description, barcode, tax, status, low-stock level ...) is refused here, so a direct API or SQL call cannot bypass the approval workflow.
-- Change requests become writable only by their author (insert) and by administrators (decide). Nothing existing is deleted or rewritten.

create or replace function public.guard_staff_product_columns() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if current_user <> 'inaivo_app' or app_role()::text is distinct from 'OFFICE_STAFF' then return new; end if;   -- maintenance sessions, administrators and every other role pass here (their own policies apply)
  if old.status::text in ('PENDING', 'REJECTED') then return new; end if;                                      -- not live yet: the author may still complete it (unchanged rule)
  if (to_jsonb(new) - 'name' - 'hsn_code' - 'image_file_id' - 'updated_by' - 'updated_at')
     is distinct from (to_jsonb(old) - 'name' - 'hsn_code' - 'image_file_id' - 'updated_by' - 'updated_at') then
    raise exception 'office staff can change only the name, HSN code and image of an approved product; other changes need administrator approval' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists trg_aa_staff_columns on public.products;
create trigger trg_aa_staff_columns before update on public.products for each row execute function public.guard_staff_product_columns();

drop policy if exists staff_update on public.products;
create policy staff_update on public.products for update to inaivo_app using (app_is_staff()) with check (app_is_staff());

drop policy if exists staff_all on public.product_change_requests;
drop policy if exists staff_read on public.product_change_requests;
drop policy if exists staff_insert on public.product_change_requests;
drop policy if exists admin_update on public.product_change_requests;
create policy staff_read on public.product_change_requests for select to inaivo_app using (app_is_staff());
create policy staff_insert on public.product_change_requests for insert to inaivo_app with check (app_is_staff() and requested_by = app_user_id());
create policy admin_update on public.product_change_requests for update to inaivo_app using (app_is_admin()) with check (app_is_admin());

drop trigger if exists trg_admin_decision on public.product_change_requests;
create trigger trg_admin_decision before insert or update on public.product_change_requests for each row
  execute function public.guard_admin_decision('status', 'PENDING', 'reviewed_by', 'reviewed_at', 'review_note');
