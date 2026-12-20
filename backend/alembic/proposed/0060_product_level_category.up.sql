-- 0060 up (PROPOSED, NOT APPLIED): a product keeps its own category.
--
-- Until now two triggers forced products.category_id to the brand's category:
--   * trg_brand_classification (apply_brand_classification) overwrote category_id and manufacturer_id from the brand on every insert / update of a product, and
--   * trg_brand_propagate (propagate_brand_classification) rewrote every product of a brand whenever the brand's category or manufacturer changed.
-- That made it impossible to save, for example, "Bisleri Club Soda 300ml" under "Soda and Club Soda" while the brand Bisleri is "Packaged Drinking Water".
--
-- After this migration:
--   * the manufacturer still follows the brand (unchanged);
--   * the category is whatever the product holds. The brand's category is only the DEFAULT, used when a product is inserted without a category;
--   * changing a brand's category no longer touches existing products (the manufacturer is still carried to them);
--   * no data is changed: every product keeps the category it has today. Correcting a particular product is a separate, intentional edit through the app.
-- Both triggers stay in place (same names, same events): only the function bodies change, so the rollback is exact.

create or replace function public.apply_brand_classification()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
declare bc uuid; bm uuid;
begin
  if new.brand_id is not null then
    select category_id, manufacturer_id into bc, bm from brands where id = new.brand_id;
    if bm is not null then new.manufacturer_id := bm; end if;
    if new.category_id is null and bc is not null then new.category_id := bc; end if;   -- default only: a category the product already has is kept
  end if;
  return new;
end $function$;

create or replace function public.propagate_brand_classification()
 returns trigger
 language plpgsql
 set search_path to 'public', 'pg_temp'
as $function$
begin
  -- a brand's category is a default for new products and never moves an existing product; only the manufacturer is carried
  if new.manufacturer_id is not null and new.manufacturer_id is distinct from old.manufacturer_id then
    update products set manufacturer_id = new.manufacturer_id where brand_id = new.id and manufacturer_id is distinct from new.manufacturer_id;
  end if;
  return null;
end $function$;
