-- 0033: the demo-catalogue backup copy of product_prices no longer carries the removed distributor purchase price.
-- Applied to production directly (the backup schema exists only there); every other column and row is kept.
alter table if exists demo_catalogue_backup_20261114.product_prices drop column if exists distributor_case_price;
