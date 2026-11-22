-- Rollback of 0033: puts back an EMPTY column (the dropped values are not recoverable from here).
alter table if exists demo_catalogue_backup_20261114.product_prices add column if not exists distributor_case_price numeric(14,2);
