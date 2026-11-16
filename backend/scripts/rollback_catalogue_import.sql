-- Rollback of the SRS Agency catalogue import. Run as the table OWNER (never the runtime role), as ONE transaction (psql -1 -v ON_ERROR_STOP=1).
-- It only touches the 43 imported product codes and the five [DEMO] products:
--   * the five [DEMO] products go back from INACTIVE to APPROVED (their stock ledger, balances, prices and packaging were never touched);
--   * the 43 imported products, their packaging and price rows are removed, but ONLY while they are still untouched: PENDING, no approved price,
--     and referenced by nothing (a foreign key from a stock movement, order, invoice ... stops the whole transaction instead of cascading);
--   * brands and categories that the import created and that no product uses any more are removed.
-- product_prices has a delete guard (rows are normally never deleted); it is switched off for this transaction only and switched back on before commit.
-- It refuses (and changes nothing) if any imported product has been approved or has a decided price: at that point it is real catalogue data.
-- The audit log keeps its rows (append-only by design); that is a rollback limitation, not an error.
do $$
declare codes text[] := array[
  'BIS-250ML','BIS-500ML','BIS-1L','BIS-2L','BIS-5L','BIS-10L','BIS-CLUBSODA-300ML','BIS-CLUBSODA-600ML','BIS-LIMONATA-160ML',
  'TILO-BLACK-200ML','TILO-ORANGE-200ML','TILO-LEMON-200ML','TILO-MANGO-200ML','TILO-LIME-200ML',
  'CC-ORIGINAL-250ML','CC-ORIGINAL-750ML','CC-ORIGINAL-740ML','CC-ORIGINAL-1.25L','CC-ORIGINAL-2.25L','TU-250ML','TU-750ML','TU-740ML','TU-1.25L','TU-2.25L',
  'SPR-250ML','SPR-750ML','SPR-740ML','SPR-1.25L','SPR-2.25L','FAN-ORANGE-250ML','FAN-ORANGE-750ML','FAN-ORANGE-740ML','FAN-ORANGE-1.25L','FAN-ORANGE-2.25L',
  'LIM-250ML','LIM-750ML','LIM-740ML','LIM-1.25L','MAZ-MANGO-250ML','MAZ-MANGO-600ML','MAZ-MANGO-1.2L','MAZ-MANGO-1.5L',
  'MM-PULPY-ORANGE-250ML','MM-PULPY-ORANGE-1L','CC-ZERO-300ML','DC-300ML','KIN-CLUBSODA-750ML','TU-CHARGED-250ML'];
  touched int; n int;
begin
  if array_length(codes, 1) <> 43 then raise exception 'internal: expected 43 codes'; end if;
  select count(*) into touched from products p where p.product_code = any(codes) and (p.status <> 'PENDING'
     or exists (select 1 from product_prices x where x.product_id = p.id and x.approval_status <> 'PENDING'));
  if touched > 0 then raise exception 'rollback refused: % imported product(s) have been approved or priced since the import', touched using errcode = '55000'; end if;

  alter table product_prices disable trigger trg_no_delete;
  alter table product_prices disable trigger trg_status;
  delete from product_prices where product_id in (select id from products where product_code = any(codes));
  get diagnostics n = row_count; raise notice 'price rows removed: %', n;
  alter table product_prices enable trigger trg_no_delete;
  alter table product_prices enable trigger trg_status;
  delete from product_packaging_options where product_id in (select id from products where product_code = any(codes));
  get diagnostics n = row_count; raise notice 'packaging rows removed: %', n;
  delete from products where product_code = any(codes);
  get diagnostics n = row_count; raise notice 'products removed: %', n;

  update products set status = 'APPROVED' where product_code like 'DEMO-%' and name like '[DEMO]%' and status = 'INACTIVE';
  get diagnostics n = row_count; raise notice 'demo products reactivated: %', n;

  delete from brands b where b.name in ('Bisleri','Tilo','Coca-Cola','Thums Up','Sprite','Fanta','Limca','Maaza','Minute Maid','Kinley','Diet Coke')
     and not exists (select 1 from products p where p.brand_id = b.id);
  get diagnostics n = row_count; raise notice 'brands removed: %', n;
  delete from categories c where c.parent_id is null and c.name in ('Packaged Drinking Water','Soda and Club Soda','Soft Drinks','Juices and Fruit Drinks','Energy Drinks')
     and not exists (select 1 from products p where p.category_id = c.id);
  get diagnostics n = row_count; raise notice 'categories removed: %', n;
  delete from manufacturers m where m.name = 'Bisleri International Pvt. Ltd.' and not exists (select 1 from brands b where b.manufacturer_id = m.id) and not exists (select 1 from products p where p.manufacturer_id = m.id);
  get diagnostics n = row_count; raise notice 'manufacturers removed: %', n;
  update brands set active = true where name like '[DEMO]%'; update categories set active = true where name like '[DEMO]%'; update manufacturers set active = true where name like '[DEMO]%';
end $$;
