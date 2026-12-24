-- Row-level security verification as the REAL runtime role (inaivo_app) and Supabase's public API roles (anon, authenticated).
-- Everything runs inside one transaction that is aborted at the end: nothing is stored. Success is an ERROR whose message starts
-- with RLS_OK; any "(BAD)" or "ALLOWED" in it means a protection failed. Run it in the Supabase SQL editor.
-- When signed identities are installed (proposed ID1/ID2) the script signs its test identities itself, as the owner, with the active key's precomputed pads. The raw settings below are kept for
-- databases without them; once the strict phase is on, those raw settings are anonymous and only the signed context counts.
create or replace function pg_temp.vmk(p_kid smallint, p_ip bytea, p_op bytea, p_uid uuid, p_role text) returns text language sql as $f$
  select m || '.' || encode(sha256(p_op || sha256(p_ip || convert_to(m, 'UTF8'))), 'hex')
  from (select 'v1.' || p_kid || '.' || p_uid || '.' || p_role || '.0.0.' || (extract(epoch from now())::bigint + 60) || '.' || substr(md5(random()::text || p_uid::text), 1, 16) as m) t
$f$;
do $$
declare
  signed boolean := false; kid_ smallint; ip_ bytea; op_ bytea; ctx_adm text; ctx_off text; ctx_sal text; ctx_cu1 text;
  adm uuid; off uuid; sal uuid; cu1 uuid; cu2 uuid; c1 uuid; c2 uuid; route uuid; cat uuid; p_ok uuid; p_pend uuid; o1 uuid; o2 uuid; loc uuid; inward uuid;
  n bigint; total_customers bigint; routed_customers bigint; res text := '';
begin
  insert into users (full_name, phone, password_hash, role) values ('V Admin', '+910000000011', 'x', 'ADMIN') returning id into adm;
  insert into users (full_name, phone, password_hash, role) values ('V Office', '+910000000012', 'x', 'OFFICE_STAFF') returning id into off;
  insert into users (full_name, phone, password_hash, role) values ('V Sales', '+910000000013', 'x', 'SALESMAN') returning id into sal;
  insert into users (full_name, phone, password_hash, role) values ('V Cust 1', '+910000000014', 'x', 'CUSTOMER') returning id into cu1;
  insert into users (full_name, phone, password_hash, role) values ('V Cust 2', '+910000000015', 'x', 'CUSTOMER') returning id into cu2;
  insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (cu1, 'S1', 'O', 'A', 'C', '1', '9') returning id into c1;
  insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone) values (cu2, 'S2', 'O', 'A', 'C', '1', '9') returning id into c2;
  insert into routes (route_name) values ('verify-route') returning id into route;
  insert into salesman_route_assignments (salesman_id, route_id, effective_from) values (sal, route, current_date - 1);
  insert into customer_route_assignments (customer_id, route_id, effective_from) values (c1, route, current_date - 1);
  insert into categories (name) values ('verify-cat') returning id into cat;
  insert into products (product_code, name, category_id, status, created_by, approved_by, approved_at) values ('V-OK', 'x', cat, 'APPROVED', adm, adm, now()) returning id into p_ok;
  insert into products (product_code, name, category_id, status, created_by) values ('V-PEND', 'x', cat, 'PENDING', off) returning id into p_pend;
  insert into orders (order_number, customer_id, created_by) values ('V-O1', c1, adm) returning id into o1;
  insert into orders (order_number, customer_id, created_by) values ('V-O2', c2, adm) returning id into o2;
  insert into stock_locations (name, location_type) values ('v-godown', 'GODOWN') returning id into loc;
  insert into stock_inwards (inward_number, destination_location_id, submitted_by) values ('V-GRN', loc, off) returning id into inward;
  if to_regclass('public.identity_keys') is not null then
    execute 'select kid, ipad, opad from identity_keys where revoked_at is null order by kid desc limit 1' into kid_, ip_, op_;
    if kid_ is not null then
      signed := true; ctx_adm := pg_temp.vmk(kid_, ip_, op_, adm, 'ADMIN'); ctx_off := pg_temp.vmk(kid_, ip_, op_, off, 'OFFICE_STAFF');
      ctx_sal := pg_temp.vmk(kid_, ip_, op_, sal, 'SALESMAN'); ctx_cu1 := pg_temp.vmk(kid_, ip_, op_, cu1, 'CUSTOMER');
    end if;
  end if;
  select count(*) into total_customers from customers;   -- counted as the owner, so the check also holds on a database that already has real customers
  select count(distinct a.customer_id) into routed_customers from customer_route_assignments a join routes r on r.id = a.route_id and r.active
    where current_date >= a.effective_from and (a.effective_to is null or current_date <= a.effective_to);
  begin execute 'grant inaivo_app to current_user'; exception when others then res := res || 'cannot grant role membership: ' || sqlerrm || '; '; end;

  begin
    set local role inaivo_app;
    select count(*) into n from products; res := res || 'no-context products=' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from users;    res := res || 'no-context users=' || n    || (case when n = 0 then '' else ' (BAD)' end) || '; ';
    perform set_config('app.user_id', cu1::text, true); perform set_config('app.role', 'CUSTOMER', true); if signed then perform set_config('app.ctx', ctx_cu1, true); perform identity_claim(ctx_cu1); end if;
    select count(*) into n from orders; res := res || 'customer1 orders=' || n || (case when n = 1 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from orders where id = o2; res := res || 'customer1 sees other customer''s order=' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from users; res := res || 'customer1 users=' || n || (case when n = 1 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from products where id = p_pend; res := res || 'customer1 sees pending product=' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from products where id = p_ok; res := res || 'customer1 sees approved product=' || n || (case when n = 1 then '' else ' (BAD)' end) || '; ';
    select count(*) into n from audit_logs; res := res || 'customer1 audit_logs=' || n || (case when n = 0 then '' else ' (BAD)' end) || '; ';
    begin insert into products (product_code, name, category_id, created_by) values ('V-X', 'x', cat, cu1); res := res || 'customer1 product insert ALLOWED (BAD); ';
    exception when others then res := res || 'customer1 product insert refused; '; end;
    perform set_config('app.user_id', off::text, true); perform set_config('app.role', 'OFFICE_STAFF', true); if signed then perform set_config('app.ctx', ctx_off, true); perform identity_claim(ctx_off); end if;
    select count(*) into n from customers; res := res || 'office sees ' || n || ' of ' || total_customers || ' customers' || (case when n = total_customers then '' else ' (BAD)' end) || '; ';
    begin update products set status = 'APPROVED' where id = p_pend; res := res || 'office self-approval ALLOWED (BAD); ';
    exception when others then res := res || 'office self-approval refused; '; end;
    begin perform approve_stock_inward(inward, off, true); res := res || 'office stock approval ALLOWED (BAD); ';
    exception when others then res := res || 'office stock approval refused; '; end;
    begin insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by) values (p_ok, loc, 'INWARD_APPROVED', 50, 'X', off);
      res := res || 'office forged ledger entry ALLOWED (BAD); ';
    exception when others then res := res || 'office forged ledger entry refused; '; end;
    perform set_config('app.user_id', sal::text, true); perform set_config('app.role', 'SALESMAN', true); if signed then perform set_config('app.ctx', ctx_sal, true); perform identity_claim(ctx_sal); end if;
    select count(*) into n from customers; res := res || 'salesman customers=' || n || ' of ' || total_customers || (case when n = routed_customers then '' when n = 1 then ' (route-scoped: E3 not applied yet)' else ' (BAD)' end) || '; ';   -- E3: every salesman sees every routed customer
    perform set_config('app.user_id', adm::text, true); perform set_config('app.role', 'ADMIN', true); if signed then perform set_config('app.ctx', ctx_adm, true); perform identity_claim(ctx_adm); end if;
    perform approve_stock_inward(inward, adm, true); res := res || 'admin approved inward; ';
    select count(*) into n from audit_logs; res := res || 'admin audit_logs>0=' || (n > 0) || '; ';
    reset role;
  exception when others then res := res || 'RUNTIME-ROLE TEST ABORTED: ' || sqlerrm || '; '; reset role; end;

  if exists (select 1 from pg_roles where rolname = 'anon') then
    begin
      set local role anon;
      begin select count(*) into n from users; res := res || 'anon read users ALLOWED (BAD); '; exception when insufficient_privilege then res := res || 'anon read users refused; '; end;
      begin perform approve_stock_inward(inward, adm, true); res := res || 'anon call approve ALLOWED (BAD); '; exception when insufficient_privilege then res := res || 'anon call approve refused; '; end;
      reset role;
    exception when others then res := res || 'anon test ABORTED: ' || sqlerrm || '; '; reset role; end;
  else res := res || 'anon role absent (skipped); '; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    begin
      set local role authenticated;
      begin select count(*) into n from orders; res := res || 'authenticated read orders ALLOWED (BAD); '; exception when insufficient_privilege then res := res || 'authenticated read orders refused; '; end;
      reset role;
    exception when others then res := res || 'authenticated test ABORTED: ' || sqlerrm || '; '; reset role; end;
  else res := res || 'authenticated role absent (skipped); '; end if;
  raise exception 'RLS_OK: %', res;
end $$;
