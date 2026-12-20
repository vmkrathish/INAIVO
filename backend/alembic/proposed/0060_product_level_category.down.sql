-- 0060 down: restores the earlier behaviour (the brand decides the category again). Only the two function bodies change back.
-- It changes no rows. Products that were given their own category keep it until they are next written, when the restored trigger sets it from the brand.

create or replace function public.apply_brand_classification()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare bc uuid; bm uuid;
begin
  if new.brand_id is not null then
    select category_id, manufacturer_id into bc, bm from brands where id = new.brand_id;
    if bc is not null then new.category_id := bc; end if;
    if bm is not null then new.manufacturer_id := bm; end if;
  end if;
  return new;
end $function$;

create or replace function public.propagate_brand_classification()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if new.category_id is not null and new.category_id is distinct from old.category_id then
    update products set category_id = new.category_id where brand_id = new.id and category_id is distinct from new.category_id;
  end if;
  if new.manufacturer_id is not null and new.manufacturer_id is distinct from old.manufacturer_id then
    update products set manufacturer_id = new.manufacturer_id where brand_id = new.id and manufacturer_id is distinct from new.manufacturer_id;
  end if;
  return null;
end $function$;
