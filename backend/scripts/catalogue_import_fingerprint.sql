-- Read-only fingerprint used before and after the catalogue import: it must be IDENTICAL for everything except the catalogue tables.
-- (Counts plus an md5 over the full row contents, so a changed value is caught as well as an added or removed row.)
select 'users' as t, count(*) n, md5(coalesce(string_agg(u::text, '|' order by u.id), '')) h from users u
union all select 'customers', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from customers x
union all select 'orders', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from orders x
union all select 'invoices', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from invoices x
union all select 'payments', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from payments x
union all select 'stock_movements', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from stock_movements x
union all select 'stock_balances', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from stock_balances x
union all select 'stock_inwards', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from stock_inwards x
union all select 'stock_inward_items', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from stock_inward_items x
union all select 'wallet_transactions', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from wallet_transactions x
union all select 'demo_prices', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from product_prices x where x.product_id in (select id from products where product_code like 'DEMO-%')
union all select 'demo_packaging', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from product_packaging_options x where x.product_id in (select id from products where product_code like 'DEMO-%')
union all select 'manufacturers', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from manufacturers x
union all select 'price_categories', count(*), md5(coalesce(string_agg(x::text, '|' order by x.id), '')) from price_categories x
order by 1;
