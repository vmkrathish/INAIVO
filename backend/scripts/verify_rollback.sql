-- Write-path verification that stores NOTHING: every statement runs inside one transaction that is aborted at the end.
-- Run it in the Supabase SQL editor (or psql as the owner). Success is reported as an ERROR whose message starts with VERIFY_OK;
-- any line containing "(BAD)" means an invariant failed. Afterwards the database is exactly as it was before.
-- With signed identities installed (proposed ID1/ID2) the admin identity is signed here, as the owner, with the active key's precomputed pads; the raw settings stay for databases without them.
create or replace function pg_temp.vmk(p_kid smallint, p_ip bytea, p_op bytea, p_uid uuid, p_role text) returns text language sql as $f$
  select m || '.' || encode(sha256(p_op || sha256(p_ip || convert_to(m, 'UTF8'))), 'hex')
  from (select 'v1.' || p_kid || '.' || p_uid || '.' || p_role || '.0.0.' || (extract(epoch from now())::bigint + 60) || '.' || substr(md5(random()::text || p_uid::text), 1, 16) as m) t
$f$;
do $$
declare
  kid_ smallint; ip_ bytea; op_ bytea; ctx_adm text;
  admin_id uuid; cust_user uuid; cust uuid; cat uuid; prod uuid; loc uuid; inward uuid; acct uuid; bal bigint;
  res text := ''; n bigint;
begin
  insert into users (full_name, phone, password_hash, role) values ('Verify Admin', '+910000000001', 'not-a-real-hash', 'ADMIN') returning id into admin_id;
  insert into users (full_name, phone, password_hash, role) values ('Verify Customer', '+910000000002', 'not-a-real-hash', 'CUSTOMER') returning id into cust_user;
  perform set_config('app.user_id', admin_id::text, true);
  perform set_config('app.role', 'ADMIN', true);
  if to_regclass('public.identity_keys') is not null then
    execute 'select kid, ipad, opad from identity_keys where revoked_at is null order by kid desc limit 1' into kid_, ip_, op_;
    if kid_ is not null then ctx_adm := pg_temp.vmk(kid_, ip_, op_, admin_id, 'ADMIN'); perform set_config('app.ctx', ctx_adm, true); perform identity_claim(ctx_adm); end if;
  end if;
  insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (cust_user, 'Verify Shop', 'Owner', 'Street', 'City', '600001', '9000000000') returning id into cust;
  insert into wallet_accounts (customer_id) values (cust) returning id into acct;
  insert into categories (name) values ('verify-category') returning id into cat;
  insert into products (product_code, name, category_id, status, created_by, approved_by, approved_at)
    values ('VERIFY-1', 'Verify product', cat, 'APPROVED', admin_id, admin_id, now()) returning id into prod;
  insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity)
    values (prod, 'CASE', 'Case', 9), (prod, 'HALF_CASE', 'Half case', 5), (prod, 'QUARTER_CASE', 'Quarter case', 3), (prod, 'PIECE', 'Piece', 1);
  set constraints all immediate;
  res := res || 'packaging 9/5/3/1 accepted; ';
  begin
    insert into product_packaging_options (product_id, unit_code, display_name, piece_quantity) values (prod, 'PIECE', 'Piece twice', 2);
    res := res || 'piece<>1 ALLOWED (BAD); ';
  exception when others then res := res || 'piece<>1 refused; '; end;

  insert into stock_locations (name, location_type) values ('verify-godown', 'GODOWN') returning id into loc;
  insert into stock_inwards (inward_number, destination_location_id, submitted_by) values ('VERIFY-GRN-1', loc, admin_id) returning id into inward;
  insert into stock_inward_items (stock_inward_id, product_id, quantity_pieces) values (inward, prod, 162);
  select coalesce(sum(quantity_pieces), 0) into bal from stock_balances where product_id = prod;
  res := res || 'pending inward adds ' || bal || (case when bal = 0 then '' else ' (BAD)' end) || ' pieces; ';
  perform approve_stock_inward(inward, admin_id, true);
  select coalesce(sum(quantity_pieces), 0) into bal from stock_balances where product_id = prod;
  res := res || 'approved inward adds ' || bal || (case when bal = 162 then '' else ' (BAD)' end) || ' pieces; ';
  begin perform approve_stock_inward(inward, admin_id, true); res := res || 'second approval ALLOWED (BAD); ';
  exception when others then res := res || 'second approval refused; '; end;
  begin
    insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values (prod, loc, 'ADJUSTMENT_OUT', -163, 'VERIFY', admin_id);
    res := res || 'negative stock ALLOWED (BAD); ';
  exception when others then res := res || 'negative stock refused; '; end;
  begin update stock_movements set notes = 'x' where product_id = prod; res := res || 'ledger update ALLOWED (BAD); ';
  exception when others then res := res || 'ledger update refused; '; end;

  insert into wallet_transactions (wallet_account_id, transaction_type, amount, reference_type, idempotency_key) values (acct, 'MANUAL_CREDIT', 100, 'VERIFY', 'verify-key-1');
  begin insert into wallet_transactions (wallet_account_id, transaction_type, amount, reference_type, idempotency_key) values (acct, 'MANUAL_CREDIT', 100, 'VERIFY', 'verify-key-1');
    res := res || 'duplicate credit ALLOWED (BAD); ';
  exception when unique_violation then res := res || 'duplicate credit refused; '; end;
  begin insert into wallet_transactions (wallet_account_id, transaction_type, amount, reference_type, idempotency_key) values (acct, 'MANUAL_DEBIT', -100.01, 'VERIFY', 'verify-key-2');
    res := res || 'negative wallet ALLOWED (BAD); ';
  exception when others then res := res || 'negative wallet refused; '; end;
  select count(*) into n from v_reconciliation_discrepancies;
  res := res || 'ledger/projection discrepancies: ' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
  select count(*) into n from pg_tables where schemaname = 'public' and tablename <> 'alembic_version' and not rowsecurity;
  res := res || 'tables without RLS: ' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
  raise exception 'VERIFY_OK: %', res;   -- aborts the transaction: nothing above is stored
end $$;
