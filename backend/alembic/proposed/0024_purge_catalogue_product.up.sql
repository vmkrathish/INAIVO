-- 0024: permanent removal of ONE named catalogue product, including the never-sold opening stock recorded for it.
-- Hard delete is otherwise impossible: product_prices, stock_inward_items and stock_movements are protected by triggers and inaivo_app has no DELETE on them.
-- purge_catalogue_product() is ADMIN-only, SECURITY DEFINER (same pattern as 0020 / 0023) and refuses unless ALL hold:
--   * the product code is on the owner-authorised list (BIS-LIMONATA-160ML, BIS-CLUBSODA-600ML, TILO-LIME-200ML) and the caller passes the same code
--   * NO business record references the product, its packaging options, its price rows or its image: orders, invoices, bills, deliveries, returns,
--     reservations, vehicle loads, purchase orders, adjustments, price categories, change requests, prebookings, free supply ... (found dynamically from pg_constraint)
--   * the ONLY history allowed is a plain opening-stock inward: every stock movement of the product is INWARD_APPROVED / STOCK_INWARD, there is exactly one
--     inward item per movement, and the stock balance equals the sum of those movements
-- It then removes, in this order: the inward item(s), movement(s) and balance of that product, its packaging options, price rows, the product and its image row.
-- The stock-inward HEADER and every other product's items/movements/balances are never touched. audit_logs is append-only and keeps all history
-- (the existing trg_audit triggers also write delete rows). Foreign keys stay enforced; only these four protection triggers are switched off, only inside this
-- one transaction, and are switched back on before the function returns.
create function purge_catalogue_product(p_product uuid, p_admin uuid, p_code text) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_code text; v_name text; v_image uuid; r record; n bigint; k bigint;
  rep jsonb := '{}'::jsonb; v_bal bigint; v_sum bigint; v_items bigint; v_moves bigint; v_bad bigint;
  pk uuid[]; pr uuid[]; v_path text;
begin
  perform require_admin(p_admin);
  if p_code not in ('BIS-LIMONATA-160ML', 'BIS-CLUBSODA-600ML', 'TILO-LIME-200ML') then
    raise exception 'product code % is not on the authorised purge list; nothing removed', p_code using errcode = '23514';
  end if;
  select product_code, name, image_file_id into v_code, v_name, v_image from products where id = p_product for update;
  if not found then raise exception 'product % not found', p_product using errcode = 'P0002'; end if;
  if v_code <> p_code then raise exception 'product % is %, not %; nothing removed', p_product, v_code, p_code using errcode = '23514'; end if;
  select coalesce(array_agg(id), '{}') into pk from product_packaging_options where product_id = p_product;
  select coalesce(array_agg(id), '{}') into pr from product_prices where product_id = p_product;

  -- 1. nothing may reference the product apart from its own packaging / prices and the opening-stock tables handled below
  for r in
    select c.conrelid::regclass::text as tbl, a.attname::text as col
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'products'::regclass
       and c.conrelid::regclass::text not in ('product_packaging_options', 'product_prices', 'stock_balances', 'stock_inward_items', 'stock_movements')
  loop
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_product;
    if n > 0 then raise exception 'product % is referenced by % row(s) in %; history is preserved, nothing removed', v_code, n, r.tbl using errcode = '23503'; end if;
  end loop;
  for r in
    select c.conrelid::regclass::text as tbl, a.attname::text as col, c.confrelid::regclass::text as ref
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid in ('product_packaging_options'::regclass, 'product_prices'::regclass)
  loop
    execute format('select count(*) from %s where %I = any($1)', r.tbl, r.col) into n using case when r.ref = 'product_packaging_options' then pk else pr end;
    if n > 0 then raise exception 'product % has % row(s) in % tied to its %; history is preserved, nothing removed', v_code, n, r.tbl, r.ref using errcode = '23503'; end if;
  end loop;
  if v_image is not null then
    for r in
      select c.conrelid::regclass::text as tbl, a.attname::text as col
        from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
       where c.contype = 'f' and c.confrelid = 'file_assets'::regclass and not (c.conrelid = 'products'::regclass)
    loop
      execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using v_image;
      if n > 0 then raise exception 'image of % is shared with % row(s) in %; nothing removed', v_code, n, r.tbl using errcode = '23503'; end if;
    end loop;
    select count(*) into n from products where image_file_id = v_image and id <> p_product;
    if n > 0 then raise exception 'image of % is shared with another product; nothing removed', v_code using errcode = '23503'; end if;
  end if;

  -- 2. the only allowed history: a plain, consistent opening-stock inward
  select count(*) into v_moves from stock_movements where product_id = p_product;
  select count(*) into v_bad from stock_movements where product_id = p_product and (movement_type::text <> 'INWARD_APPROVED' or reference_type::text <> 'STOCK_INWARD');
  select count(*) into v_items from stock_inward_items where product_id = p_product;
  select coalesce(sum(quantity_pieces), 0) into v_bal from stock_balances where product_id = p_product;
  select coalesce(sum(quantity_delta_pieces), 0) into v_sum from stock_movements where product_id = p_product;
  if v_bad > 0 then raise exception 'product % has a stock movement that is not an approved inward (% of %); history is preserved, nothing removed', v_code, v_bad, v_moves using errcode = '23503'; end if;
  if v_items <> v_moves then raise exception 'product % has % inward item(s) but % movement(s); nothing removed', v_code, v_items, v_moves using errcode = '23514'; end if;
  if v_bal <> v_sum or (select coalesce(sum(quantity_pieces), 0) from stock_inward_items where product_id = p_product) <> v_sum then
    raise exception 'product % stock does not reconcile (balance %, movements %); nothing removed', v_code, v_bal, v_sum using errcode = '23514';
  end if;
  if exists (select 1 from stock_movements m where m.product_id = p_product and not exists (select 1 from stock_inward_items i where i.product_id = p_product and i.stock_inward_id = m.reference_id)) then
    raise exception 'product % has a movement that does not match its inward item; nothing removed', v_code using errcode = '23514';
  end if;

  -- 3. delete (protection triggers switched off only for these tables, only inside this transaction, and restored below)
  set constraints all immediate;
  alter table stock_inward_items disable trigger trg_no_delete;
  alter table stock_inward_items disable trigger trg_editable;
  alter table stock_movements disable trigger trg_append_only;
  alter table product_prices disable trigger trg_no_delete;
  delete from stock_inward_items where product_id = p_product;              get diagnostics k = row_count; rep := rep || jsonb_build_object('stock_inward_items', k);
  delete from stock_movements where product_id = p_product;                 get diagnostics k = row_count; rep := rep || jsonb_build_object('stock_movements', k);
  delete from stock_balances where product_id = p_product;                  get diagnostics k = row_count; rep := rep || jsonb_build_object('stock_balances', k, 'pieces_removed', v_bal);
  delete from product_packaging_options where product_id = p_product;       get diagnostics k = row_count; rep := rep || jsonb_build_object('packaging_options', k);
  delete from product_prices where product_id = p_product;                  get diagnostics k = row_count; rep := rep || jsonb_build_object('price_rows', k);
  delete from products where id = p_product;                                get diagnostics k = row_count; rep := rep || jsonb_build_object('products', k);
  if v_image is not null then
    select bucket_name || '/' || object_path into v_path from file_assets where id = v_image;
    delete from file_assets where id = v_image;                             get diagnostics k = row_count; rep := rep || jsonb_build_object('image_rows', k, 'image_object', v_path);
  end if;
  alter table product_prices enable trigger trg_no_delete;
  alter table stock_movements enable trigger trg_append_only;
  alter table stock_inward_items enable trigger trg_editable;
  alter table stock_inward_items enable trigger trg_no_delete;
  set constraints all immediate;
  return rep || jsonb_build_object('product_code', v_code, 'name', v_name);
end $$;
revoke all on function purge_catalogue_product(uuid, uuid, text) from public;
grant execute on function purge_catalogue_product(uuid, uuid, text) to inaivo_app;
