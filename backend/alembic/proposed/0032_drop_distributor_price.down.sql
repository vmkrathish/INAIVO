-- Rollback of 0032: the column returns EMPTY. The values that were stored in it are gone for good (export them first if they matter).
alter table product_prices add column if not exists distributor_case_price numeric(14,2);
alter table product_prices add constraint ck_product_prices_distributor_nonneg check (distributor_case_price is null or distributor_case_price >= 0);
