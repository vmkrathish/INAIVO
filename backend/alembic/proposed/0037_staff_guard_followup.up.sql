-- 0037: follow-up to 0036 after the field audit.
-- 1) The low-stock level is an inventory control set under inventory:write (office staff already hold it), not catalogue data: it stays allowed for office staff.
--    0036 would have refused it with a database error. Every other products column is still protected.
-- 2) Packaging (pieces per case, half / quarter case) decides ordering and billing, so office staff may no longer write it straight to an approved product,
--    only through an approved change request (which an administrator applies). A product still PENDING / REJECTED stays editable by its author.
-- No existing row is changed.

create or replace function public.guard_staff_product_columns() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if current_user <> 'inaivo_app' or app_role()::text is distinct from 'OFFICE_STAFF' then return new; end if;
  if old.status::text in ('PENDING', 'REJECTED') then return new; end if;
  if (to_jsonb(new) - 'name' - 'hsn_code' - 'image_file_id' - 'low_stock_pieces' - 'updated_by' - 'updated_at')
     is distinct from (to_jsonb(old) - 'name' - 'hsn_code' - 'image_file_id' - 'low_stock_pieces' - 'updated_by' - 'updated_at') then
    raise exception 'office staff can change only the name, HSN code and image of an approved product; other changes need administrator approval' using errcode = '42501';
  end if;
  return new;
end $$;

create or replace function public.guard_staff_packaging() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare st text;
begin
  if current_user <> 'inaivo_app' or app_role()::text is distinct from 'OFFICE_STAFF' then return coalesce(new, old); end if;
  select status::text into st from products where id = coalesce(new.product_id, old.product_id);
  if st is not null and st not in ('PENDING', 'REJECTED') then
    raise exception 'office staff cannot change the packaging of an approved product; it needs administrator approval' using errcode = '42501';
  end if;
  return coalesce(new, old);
end $$;

drop trigger if exists trg_aa_staff_packaging on public.product_packaging_options;
create trigger trg_aa_staff_packaging before insert or update or delete on public.product_packaging_options for each row execute function public.guard_staff_packaging();
