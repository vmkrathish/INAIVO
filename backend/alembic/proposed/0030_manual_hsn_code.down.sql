-- Rollback of 0030. Restores the foreign key; refuses while a product holds an HSN code that has no rule in hsn_tax_codes.
do $$ begin
  if exists (select 1 from products p where p.hsn_code is not null and not exists (select 1 from hsn_tax_codes h where h.hsn_code = p.hsn_code)) then
    raise exception 'rollback blocked: product(s) hold an HSN code without a rule in hsn_tax_codes' using errcode = '55000';
  end if;
end $$;
alter table products drop constraint if exists ck_products_hsn_format;
alter table products add constraint products_hsn_code_fkey foreign key (hsn_code) references hsn_tax_codes(hsn_code);
comment on column products.hsn_code is null;
