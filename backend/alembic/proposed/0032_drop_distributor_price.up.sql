-- 0032: the Distributor Purchase Price / Cost is removed completely.
-- Only product_prices.distributor_case_price and its own CHECK go. Retailer price, piece price, MRP, approvals, price history and the
-- constraints from 0010 (piece follows retailer, approved needs retailer, retailer within MRP) are untouched. No view, index or function uses the column.
alter table product_prices drop constraint if exists ck_product_prices_distributor_nonneg;
alter table product_prices drop column if exists distributor_case_price;
