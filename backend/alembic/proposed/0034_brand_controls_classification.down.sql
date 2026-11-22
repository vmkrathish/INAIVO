-- Rollback of 0034: removes the triggers and the brand category column. Product categories/manufacturers keep their current values.
drop trigger if exists trg_brand_propagate on brands;
drop trigger if exists trg_brand_classification on products;
drop function if exists propagate_brand_classification();
drop function if exists apply_brand_classification();
drop index if exists ix_brands_category;
alter table brands drop column if exists category_id;
