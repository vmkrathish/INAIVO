-- 0042_master_visibility_admin_availability (PROPOSED: not applied to production; waits for the owner's approval).
-- Two database-level rules for Categories, Brands and Manufacturers. Changes POLICIES and ONE TRIGGER only: no table, column, row or grant is touched.
--
-- 1. Existing products keep their names for every role.
--    0003 lets non-staff (salesman, customer) read only ACTIVE brands / categories / manufacturers. After a deactivation a product of that brand therefore
--    came back to them with no brand, category or manufacturer name. Now a non-staff session can also read an INACTIVE row, but only while at least one
--    product they are allowed to see (approved) still uses it. An inactive record that no visible product uses stays hidden, and nothing here offers an
--    inactive record for a NEW assignment: that choice is made by staff screens and refused by the application (BRAND_INACTIVE and friends). Staff are
--    unaffected: they keep full access through the staff_all policy.
-- 2. Only an administrator changes availability.
--    BEFORE INSERT/UPDATE trigger: an OFFICE_STAFF session cannot create a record as inactive, nor change `active` on an existing one (SQLSTATE 42501).
--    Everything else office staff do on these tables (create, rename, re-map a brand) is unchanged. Sessions without an application role (migrations,
--    owner maintenance) are not restricted. The application checks the same rule first (permission master:deactivate), so this is the backstop.
-- Idempotent: policies are dropped and re-created, the function is replaced, triggers are dropped and re-created.

drop policy if exists catalogue_read on brands;
create policy catalogue_read on brands for select to inaivo_app
  using (app_role() is not null and (active or exists (select 1 from products p where p.brand_id = brands.id)));

drop policy if exists catalogue_read on categories;
create policy catalogue_read on categories for select to inaivo_app
  using (app_role() is not null and (active or exists (select 1 from products p where p.category_id = categories.id)));

drop policy if exists catalogue_read on manufacturers;
create policy catalogue_read on manufacturers for select to inaivo_app
  using (app_role() is not null and (active or exists (select 1 from products p where p.manufacturer_id = manufacturers.id)));

create or replace function master_availability_guard() returns trigger language plpgsql set search_path = public, pg_temp as $$
begin
  if app_role() = 'OFFICE_STAFF' then
    if tg_op = 'INSERT' and new.active is not true then
      raise exception 'only an administrator can create an inactive %', tg_table_name using errcode = '42501';
    elsif tg_op = 'UPDATE' and new.active is distinct from old.active then
      raise exception 'only an administrator can activate or deactivate a %', tg_table_name using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_master_availability on brands;
create trigger trg_master_availability before insert or update on brands for each row execute function master_availability_guard();
drop trigger if exists trg_master_availability on categories;
create trigger trg_master_availability before insert or update on categories for each row execute function master_availability_guard();
drop trigger if exists trg_master_availability on manufacturers;
create trigger trg_master_availability before insert or update on manufacturers for each row execute function master_availability_guard();

-- function privileges (hardening): every function this migration creates or replaces is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['master_availability_guard']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
