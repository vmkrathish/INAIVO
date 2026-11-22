-- 0030: the HSN code is typed by hand on the product form (optional), no longer picked from a rule table.
--   * products.hsn_code stays varchar(20), nullable. The foreign key to hsn_tax_codes is dropped so any valid HSN can be stored;
--     hsn_tax_codes remains the optional tax-rule lookup used when an invoice is issued (a code without a rule simply gets no tax rate).
--   * A product may only hold 4, 6 or 8 digits (or nothing). Existing values are checked first: the migration refuses rather than altering data.
do $$ begin
  if exists (select 1 from products where hsn_code is not null and hsn_code !~ '^[0-9]{4}([0-9]{2}([0-9]{2})?)?$') then
    raise exception '0030 blocked: % product(s) hold an HSN code that is not 4, 6 or 8 digits', (select count(*) from products where hsn_code is not null and hsn_code !~ '^[0-9]{4}([0-9]{2}([0-9]{2})?)?$') using errcode = '55000';
  end if;
end $$;
alter table products drop constraint if exists products_hsn_code_fkey;
alter table products add constraint ck_products_hsn_format check (hsn_code is null or hsn_code ~ '^[0-9]{4}([0-9]{2}([0-9]{2})?)?$');
comment on column products.hsn_code is 'HSN code typed manually (4, 6 or 8 digits), optional. Snapshotted onto invoice lines.';
