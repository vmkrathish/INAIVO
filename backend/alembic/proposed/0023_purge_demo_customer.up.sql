-- 0023: permanent removal of ONE demonstration customer and the demo-only data that hangs off it.
-- Customers, orders, invoices and their versions are otherwise never deleted (trg_no_delete / forbid_delete), and inaivo_app has no DELETE
-- on them. purge_demo_customer() is ADMIN-only, SECURITY DEFINER (same pattern as 0020's purge_inactive_product) and refuses unless ALL hold:
--   * the customer's shop name AND owner name AND its login account's full name start with '[DEMO]', and the account is a CUSTOMER
--   * nothing real is attached: no payments, collections, returns, complaints, requests, wallet, stock, route stops, dispatches, prebookings,
--     free-supply entries, acknowledgements or bill requests
--   * every order is an unconfirmed zero-value order with no reservations, deliveries or fulfilments
--   * every invoice is a never-issued DRAFT (no number, no payments, no shares, no returns, no dispatch)
-- It then removes those orders / draft invoices (the only place trg_no_delete is switched off, inside this one transaction), the route
-- assignment, the customer and the login account. audit_logs is append-only and keeps every historical row: when the account is named in an
-- audit row (or any other record) it cannot be deleted, so it is ANONYMISED instead (name removed, cannot sign in, inactive, no sessions).
create function purge_demo_customer(p_customer uuid, p_admin uuid) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c customers%rowtype; u users%rowtype; r record; n bigint;
  inv uuid[]; ord uuid[]; v_ver uuid[];
  rep jsonb := '{}'::jsonb; k bigint; user_outcome text;
begin
  perform require_admin(p_admin);
  select * into c from customers where id = p_customer for update;
  if not found then raise exception 'customer % not found', p_customer using errcode = 'P0002'; end if;
  select * into u from users where id = c.user_id for update;
  if c.shop_name not like '[DEMO]%' or coalesce(c.owner_name, '') not like '[DEMO]%' or not found or u.full_name not like '[DEMO]%' or u.role <> 'CUSTOMER' then
    raise exception 'customer % is not demonstration data (shop, owner and login name must all start with [DEMO]); nothing removed', c.customer_code using errcode = '23514';
  end if;

  -- 1. nothing real may reference the customer, apart from the tables handled below
  for r in
    select cn.conrelid::regclass::text as tbl, a.attname::text as col
      from pg_constraint cn join pg_attribute a on a.attrelid = cn.conrelid and a.attnum = cn.conkey[1]
     where cn.contype = 'f' and cn.confrelid = 'customers'::regclass
       and cn.conrelid::regclass::text not in ('customer_route_assignments', 'orders', 'invoices')
  loop
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_customer;
    if n > 0 then raise exception 'customer % is referenced by % row(s) in %; history is preserved, nothing removed', c.customer_code, n, r.tbl using errcode = '23503'; end if;
  end loop;

  -- 2. orders: unconfirmed, zero-value, nothing downstream
  select coalesce(array_agg(id), '{}') into ord from orders where customer_id = p_customer;
  if exists (select 1 from orders where id = any(ord) and (grand_total <> 0 or confirmed_at is not null or status::text not in ('DRAFT', 'SUBMITTED', 'CANCELLED'))) then
    raise exception 'customer % has a real order (value, confirmation or status); nothing removed', c.customer_code using errcode = '23514';
  end if;
  for r in select * from (values ('bill_requests'), ('deliveries'), ('free_supply_entries'), ('order_fulfilments'), ('returns'), ('stock_reservation_events'), ('stock_reservations')) t(tbl) loop
    execute format('select count(*) from %I where order_id = any($1)', r.tbl) into n using ord;
    if n > 0 then raise exception 'a demo order is referenced by % row(s) in %; nothing removed', n, r.tbl using errcode = '23503'; end if;
  end loop;

  -- 3. invoices: never-issued drafts only
  select coalesce(array_agg(id), '{}') into inv from invoices where customer_id = p_customer or order_id = any(ord);
  if exists (select 1 from invoices where id = any(inv) and (customer_id <> p_customer or status::text <> 'DRAFT' or issued_at is not null or invoice_number is not null)) then
    raise exception 'customer % has an issued, numbered or foreign invoice; nothing removed', c.customer_code using errcode = '23514';
  end if;
  for r in select * from (values ('invoice_share_links'), ('payment_allocations'), ('returns'), ('route_dispatch_invoices')) t(tbl) loop
    execute format('select count(*) from %I where invoice_id = any($1)', r.tbl) into n using inv;
    if n > 0 then raise exception 'a demo invoice is referenced by % row(s) in %; nothing removed', n, r.tbl using errcode = '23503'; end if;
  end loop;
  select count(*) into n from invoices where replaces_invoice_id = any(inv) and id <> all(inv);
  if n > 0 then raise exception 'a demo invoice is replaced by a real invoice; nothing removed' using errcode = '23503'; end if;
  select coalesce(array_agg(id), '{}') into v_ver from invoice_versions where invoice_id = any(inv);
  select count(*) into n from invoice_acknowledgements where invoice_version_id = any(v_ver);
  if n > 0 then raise exception 'a demo invoice has acknowledgements; nothing removed' using errcode = '23503'; end if;

  -- 4. delete (trg_no_delete is switched off only for these four tables, only in this transaction)
  alter table invoices disable trigger trg_no_delete;
  alter table invoice_versions disable trigger trg_no_delete;
  alter table orders disable trigger trg_no_delete;
  alter table order_items disable trigger trg_no_delete;
  set constraints all deferred;
  delete from invoice_items where invoice_version_id = any(v_ver);                         get diagnostics k = row_count; rep := rep || jsonb_build_object('invoice_items', k);
  delete from invoice_versions where id = any(v_ver);                                      get diagnostics k = row_count; rep := rep || jsonb_build_object('invoice_versions', k);
  delete from invoices where id = any(inv);                                                get diagnostics k = row_count; rep := rep || jsonb_build_object('invoices', k);
  delete from order_items where order_id = any(ord);                                       get diagnostics k = row_count; rep := rep || jsonb_build_object('order_items', k);
  delete from orders where id = any(ord);                                                  get diagnostics k = row_count; rep := rep || jsonb_build_object('orders', k);
  set constraints all immediate;   -- run the deferred checks now: ALTER TABLE is refused while trigger events are pending
  alter table invoices enable trigger trg_no_delete;
  alter table invoice_versions enable trigger trg_no_delete;
  alter table orders enable trigger trg_no_delete;
  alter table order_items enable trigger trg_no_delete;

  delete from customer_route_assignments where customer_id = p_customer;                   get diagnostics k = row_count; rep := rep || jsonb_build_object('route_assignments', k);
  delete from customers where id = p_customer;
  delete from refresh_tokens where user_id = u.id;                                         get diagnostics k = row_count; rep := rep || jsonb_build_object('sessions', k);

  -- 5. the login account: deleted when nothing (audit history included) names it, otherwise anonymised in place
  n := 0;
  for r in
    select cn.conrelid::regclass::text as tbl, a.attname::text as col
      from pg_constraint cn join pg_attribute a on a.attrelid = cn.conrelid and a.attnum = cn.conkey[1]
     where cn.contype = 'f' and cn.confrelid = 'users'::regclass and cn.confdeltype <> 'c'
  loop
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into k using u.id;
    n := n + k;
  end loop;
  if n = 0 then
    delete from users where id = u.id;
    user_outcome := 'deleted';
  else
    update users set full_name = '[REMOVED] demo account', email = null, status = 'INACTIVE', password_hash = '!removed-demo-account',
                     must_change_password = true, failed_login_count = 0, locked_until = null, avatar_file_id = null where id = u.id;
    user_outcome := 'anonymised (named in ' || n || ' append-only record(s))';
  end if;
  return rep || jsonb_build_object('customer_code', c.customer_code, 'shop_name', c.shop_name, 'customer', 'deleted', 'login_account', user_outcome);
end $$;
revoke all on function purge_demo_customer(uuid, uuid) from public;
grant execute on function purge_demo_customer(uuid, uuid) to inaivo_app;
