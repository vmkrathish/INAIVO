-- 0034: Brand is the single source of truth for a product's Category and Manufacturer.
-- 1. brands.category_id (nullable; a brand without one cannot be used for a new product until the admin configures it).
alter table brands add column if not exists category_id uuid references categories(id);
create index if not exists ix_brands_category on brands (category_id);

-- 2. Seed each brand's category from its products (the most used one; ties go to the name that sorts first).
update brands b set category_id = x.category_id
from (select distinct on (p.brand_id) p.brand_id, p.category_id
        from products p join categories c on c.id = p.category_id
       where p.brand_id is not null
       group by p.brand_id, p.category_id, c.name
       order by p.brand_id, count(*) desc, c.name) x
where x.brand_id = b.id and b.category_id is null;

-- 3. Bring existing products in line with their brand (only category_id / manufacturer_id; nothing else is touched).
update products p set category_id = b.category_id
from brands b where b.id = p.brand_id and b.category_id is not null and p.category_id is distinct from b.category_id;
update products p set manufacturer_id = b.manufacturer_id
from brands b where b.id = p.brand_id and b.manufacturer_id is not null and p.manufacturer_id is distinct from b.manufacturer_id;

-- 4. A product always takes its category / manufacturer from its brand (whatever the client sent).
create or replace function apply_brand_classification() returns trigger language plpgsql set search_path = public, pg_temp as $$
declare bc uuid; bm uuid;
begin
  if new.brand_id is not null then
    select category_id, manufacturer_id into bc, bm from brands where id = new.brand_id;
    if bc is not null then new.category_id := bc; end if;
    if bm is not null then new.manufacturer_id := bm; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_brand_classification on products;
create trigger trg_brand_classification before insert or update of brand_id, category_id, manufacturer_id on products
  for each row execute function apply_brand_classification();

-- 5. Changing a brand's mapping carries over to its products in the same transaction.
create or replace function propagate_brand_classification() returns trigger language plpgsql set search_path = public, pg_temp as $$
begin
  if new.category_id is not null and new.category_id is distinct from old.category_id then
    update products set category_id = new.category_id where brand_id = new.id and category_id is distinct from new.category_id;
  end if;
  if new.manufacturer_id is not null and new.manufacturer_id is distinct from old.manufacturer_id then
    update products set manufacturer_id = new.manufacturer_id where brand_id = new.id and manufacturer_id is distinct from new.manufacturer_id;
  end if;
  return null;
end $$;
drop trigger if exists trg_brand_propagate on brands;
create trigger trg_brand_propagate after update of category_id, manufacturer_id on brands
  for each row execute function propagate_brand_classification();
