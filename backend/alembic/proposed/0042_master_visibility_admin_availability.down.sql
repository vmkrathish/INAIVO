-- Rollback of 0042: removes the availability guard and restores the 0003 read policies (non-staff read ACTIVE rows only). Safe to run when 0042 is not applied.
drop trigger if exists trg_master_availability on brands;
drop trigger if exists trg_master_availability on categories;
drop trigger if exists trg_master_availability on manufacturers;
drop function if exists master_availability_guard();

drop policy if exists catalogue_read on manufacturers;
create policy catalogue_read on manufacturers for select to inaivo_app using (app_role() is not null and active);
drop policy if exists catalogue_read on brands;
create policy catalogue_read on brands for select to inaivo_app using (app_role() is not null and active);
drop policy if exists catalogue_read on categories;
create policy catalogue_read on categories for select to inaivo_app using (app_role() is not null and active);
