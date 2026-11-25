drop trigger if exists trg_aa_staff_packaging on public.product_packaging_options;
drop function if exists public.guard_staff_packaging();
create or replace function public.guard_staff_product_columns() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if current_user <> 'inaivo_app' or app_role()::text is distinct from 'OFFICE_STAFF' then return new; end if;
  if old.status::text in ('PENDING', 'REJECTED') then return new; end if;
  if (to_jsonb(new) - 'name' - 'hsn_code' - 'image_file_id' - 'updated_by' - 'updated_at')
     is distinct from (to_jsonb(old) - 'name' - 'hsn_code' - 'image_file_id' - 'updated_by' - 'updated_at') then
    raise exception 'office staff can change only the name, HSN code and image of an approved product; other changes need administrator approval' using errcode = '42501';
  end if;
  return new;
end $$;
