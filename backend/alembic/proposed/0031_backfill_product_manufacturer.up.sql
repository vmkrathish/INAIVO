-- 0031: data only. A product with a brand but no manufacturer takes the manufacturer its brand defines. Never overwrites a manufacturer that is already set.
update products p set manufacturer_id = b.manufacturer_id
  from brands b
 where b.id = p.brand_id and p.manufacturer_id is null and b.manufacturer_id is not null;
