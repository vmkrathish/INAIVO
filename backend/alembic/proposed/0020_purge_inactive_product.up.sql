-- 0020: permanent catalogue removal of a product that never took part in any business record.
-- Hard delete is otherwise impossible: product_prices is protected by trg_no_delete and inaivo_app has no DELETE on it.
-- purge_inactive_product() is ADMIN-only and refuses unless ALL of these hold:
--   * the product is INACTIVE (it was already withdrawn from selling)
--   * no APPROVED price row exists
--   * no row in ANY other table references the product (orders, invoices, stock, deliveries, returns, reservations, ...)
-- It then deletes the product's own packaging options, price row(s) and the product. The audit rows already written
-- (and the deletion audit rows the existing trg_audit triggers write) remain, so nothing historical is lost.
create function purge_inactive_product(p_product uuid, p_user uuid) returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r record; n bigint; v_code text; v_status product_status;
begin
  perform require_admin(p_user);
  select product_code, status into v_code, v_status from products where id = p_product for update;
  if not found then raise exception 'product % not found', p_product using errcode = 'P0002'; end if;
  if v_status <> 'INACTIVE' then
    raise exception 'product % is %; only an INACTIVE product can be permanently removed', v_code, v_status using errcode = '23514';
  end if;
  if exists (select 1 from product_prices where product_id = p_product and approval_status = 'APPROVED') then
    raise exception 'product % has an APPROVED price; refusing to remove it', v_code using errcode = '23514';
  end if;
  for r in
    select c.conrelid::regclass::text as tbl, a.attname::text as col
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'products'::regclass
       and c.conrelid::regclass::text not in ('product_packaging_options', 'product_prices')
  loop
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_product;
    if n > 0 then
      raise exception 'product % is referenced by % row(s) in %; history is preserved, so it is not removed', v_code, n, r.tbl using errcode = '23503';
    end if;
  end loop;
  delete from product_packaging_options where product_id = p_product;
  alter table product_prices disable trigger trg_no_delete;
  delete from product_prices where product_id = p_product;
  alter table product_prices enable trigger trg_no_delete;
  delete from products where id = p_product;
  return v_code;
end $$;
revoke all on function purge_inactive_product(uuid, uuid) from public;
grant execute on function purge_inactive_product(uuid, uuid) to inaivo_app;
