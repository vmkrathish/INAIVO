-- Part 3: runtime role, privileges, row-level security. The API connects as inaivo_app (not superuser, no BYPASSRLS).
-- FastAPI sets app.user_id / app.role per transaction from the verified token+database identity.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'inaivo_app') then create role inaivo_app nologin; end if;
end $$;

-- nothing in public is reachable through Supabase's public Data API (anon / authenticated) ----------------------------------
do $$ declare r text; f record; begin
  foreach r in array array['anon','authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on all tables in schema public from %I', r);
      execute format('revoke all on all sequences in schema public from %I', r);
      execute format('revoke all on all functions in schema public from %I', r);
      execute format('alter default privileges in schema public revoke all on tables from %I', r);
      execute format('alter default privileges in schema public revoke all on sequences from %I', r);
      execute format('alter default privileges in schema public revoke all on functions from %I', r);
    end if;
  end loop;
  for f in select p.oid::regprocedure as sig from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('revoke all on function %s from public', f.sig);
    execute format('grant execute on function %s to inaivo_app', f.sig);
  end loop;
end $$;

-- helper functions used by policies --------------------------------------------------------------------------------------------
create function app_customer_id() returns uuid language sql stable security definer set search_path = public, pg_temp
  as $$ select id from customers where user_id = app_user_id() $$;
create function app_salesman_has_customer(c uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from customer_route_assignments cra join salesman_route_assignments sra on sra.route_id = cra.route_id
    where cra.customer_id = c and sra.salesman_id = app_user_id()
      and current_date >= cra.effective_from and (cra.effective_to is null or current_date <= cra.effective_to)
      and current_date >= sra.effective_from and (sra.effective_to is null or current_date <= sra.effective_to)) $$;
create function app_salesman_has_vehicle(v uuid) returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from vehicle_assignments va where va.vehicle_id = v and va.salesman_id = app_user_id()
    and va.assigned_from <= now() and (va.assigned_to is null or va.assigned_to > now())) $$;
create function app_salesman_has_location(l uuid) returns boolean language sql stable security definer set search_path = public, pg_temp
  as $$ select exists (select 1 from stock_locations sl where sl.id = l and sl.vehicle_id is not null and app_salesman_has_vehicle(sl.vehicle_id)) $$;
revoke all on function app_customer_id(), app_salesman_has_customer(uuid), app_salesman_has_vehicle(uuid), app_salesman_has_location(uuid) from public;
grant execute on function app_customer_id(), app_salesman_has_customer(uuid), app_salesman_has_vehicle(uuid), app_salesman_has_location(uuid) to inaivo_app;

-- guards that stop the runtime role from deciding its own work ---------------------------------------------------------------------
create function guard_admin_decision() returns trigger language plpgsql as $$
declare c text;
begin
  if current_user <> 'inaivo_app' or app_role() = 'ADMIN' then return new; end if;   -- maintenance sessions and administrators pass
  if tg_op = 'INSERT' then
    if to_jsonb(new) ->> tg_argv[0] is distinct from tg_argv[1] then raise exception 'new % rows must start as %', tg_table_name, tg_argv[1] using errcode = '42501'; end if;
  else
    foreach c in array tg_argv loop
      if (c <> tg_argv[1]) and (to_jsonb(new) -> c) is distinct from (to_jsonb(old) -> c) then raise exception 'only an administrator can change %.%', tg_table_name, c using errcode = '42501'; end if;
    end loop;
    if (to_jsonb(new) -> tg_argv[0]) is distinct from (to_jsonb(old) -> tg_argv[0]) then raise exception 'only an administrator can change %.%', tg_table_name, tg_argv[0] using errcode = '42501'; end if;
  end if;
  return new;
end $$;
create trigger trg_admin_decision before insert or update on products for each row execute function guard_admin_decision('status', 'PENDING', 'approved_by', 'approved_at', 'rejection_reason');
create trigger trg_admin_decision before insert or update on product_prices for each row execute function guard_admin_decision('approval_status', 'PENDING', 'approved_by', 'approved_at', 'effective_to');
create trigger trg_admin_decision before insert or update on product_change_requests for each row execute function guard_admin_decision('status', 'PENDING', 'reviewed_by', 'reviewed_at');
create trigger trg_admin_decision before insert or update on stock_inwards for each row execute function guard_admin_decision('status', 'PENDING', 'approved_by', 'approved_at');
create trigger trg_admin_decision before insert or update on returns for each row execute function guard_admin_decision('status', 'REQUESTED', 'reviewed_by', 'reviewed_at');

create function guard_user_privileges() returns trigger language plpgsql as $$
begin
  if current_user <> 'inaivo_app' or app_role() = 'ADMIN' then return new; end if;
  if tg_op = 'INSERT' and new.role <> 'CUSTOMER' then raise exception 'only an administrator can create staff or salesman accounts' using errcode = '42501'; end if;
  if tg_op = 'UPDATE' and (new.role <> old.role or new.status <> old.status) and not app_flag('auth') then raise exception 'only an administrator can change a role or status' using errcode = '42501'; end if;
  return new;
end $$;
create trigger trg_user_privileges before insert or update on users for each row execute function guard_user_privileges();

create function guard_customer_status() returns trigger language plpgsql as $$
begin
  if current_user = 'inaivo_app' and app_role() = 'CUSTOMER' and new.status is distinct from old.status and new.status <> all (tg_argv) then
    raise exception 'customers may only set status to %', tg_argv using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trg_customer_status before update on orders for each row execute function guard_customer_status('CANCELLED');
create trigger trg_customer_status before update on prebookings for each row execute function guard_customer_status('CANCELLED', 'CONFIRMED');

create function guard_decided_children() returns trigger language plpgsql as $$
declare fk uuid := coalesce(nullif(to_jsonb(new) ->> tg_argv[1], ''), to_jsonb(old) ->> tg_argv[1])::uuid; st text;
begin
  if current_user <> 'inaivo_app' then return coalesce(new, old); end if;
  execute format('select %I::text from %I where id = $1', tg_argv[2], tg_argv[0]) into st using fk;
  if st is distinct from tg_argv[3] then raise exception '% is no longer editable (status %)', tg_argv[0], st using errcode = '55000'; end if;
  return coalesce(new, old);
end $$;
create trigger trg_editable before insert or update or delete on stock_inward_items for each row execute function guard_decided_children('stock_inwards', 'stock_inward_id', 'status', 'PENDING');
create trigger trg_editable before insert or update or delete on vehicle_load_items for each row execute function guard_decided_children('vehicle_loads', 'vehicle_load_id', 'status', 'PENDING');
create trigger trg_editable before update or delete on return_items for each row execute function guard_decided_children('returns', 'return_id', 'status', 'REQUESTED');

create function guard_return_item_values() returns trigger language plpgsql as $$
begin
  if current_user = 'inaivo_app' and app_role() in ('CUSTOMER','SALESMAN') and (new.approved_quantity_pieces <> 0 or new.approved_value <> 0) then
    raise exception 'approved quantities and values are set by agency staff' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trg_return_values before insert or update on return_items for each row execute function guard_return_item_values();

create function check_payout_amount() returns trigger language plpgsql as $$
declare bal numeric;
begin
  select balance into bal from wallet_accounts where id = new.wallet_account_id;
  if bal is null or new.amount > bal then raise exception 'payout (%) exceeds wallet balance (%)', new.amount, coalesce(bal, 0) using errcode = '23514'; end if;
  return new;
end $$;
create trigger trg_check_payout before insert on wallet_payout_requests for each row execute function check_payout_amount();

-- a push token follows the signed-in account: moving it from a previous owner needs rights the runtime role does not have on that row
create function claim_device_token(p_token text, p_platform text, p_family uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app_user_id() is null then raise exception 'sign in required' using errcode = '42501'; end if;
  insert into device_tokens (user_id, family_id, platform, fcm_token) values (app_user_id(), p_family, p_platform, p_token)
  on conflict (fcm_token) do update set user_id = excluded.user_id, family_id = excluded.family_id, platform = excluded.platform, last_seen_at = now();
end $$;
revoke all on function claim_device_token(text, text, uuid) from public;
grant execute on function claim_device_token(text, text, uuid) to inaivo_app;

-- privileges for the runtime role ------------------------------------------------------------------------------------------------------
grant usage on schema public to inaivo_app;
grant select, insert, update, delete on all tables in schema public to inaivo_app;
grant usage, select on all sequences in schema public to inaivo_app;
revoke update, delete, truncate on stock_movements, wallet_transactions, audit_logs, stock_approvals, invoice_acknowledgements, shop_stock_movements from inaivo_app;
revoke insert, update, delete, truncate on stock_balances, stock_approvals from inaivo_app;
revoke update, delete, truncate on wallet_accounts from inaivo_app;
revoke delete, truncate on agency_profile, orders, order_items, invoices, invoice_versions, invoice_items, payments, payment_allocations, collections, returns, return_items,
  stock_inwards, stock_inward_items, purchase_orders, purchase_order_items, salesman_settlements, product_prices from inaivo_app;
revoke insert, update, delete, truncate on status_transitions from inaivo_app;
revoke update on invoice_items from inaivo_app;
revoke update on notifications from inaivo_app;  grant update (read_at) on notifications to inaivo_app;
revoke update on file_assets from inaivo_app;    grant update (upload_status, uploaded_at, entity_type, entity_id) on file_assets to inaivo_app;
do $$ begin if to_regclass('public.alembic_version') is not null then execute 'revoke all on alembic_version from inaivo_app'; end if; end $$;

-- row-level security --------------------------------------------------------------------------------------------------------------------
do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table %I enable row level security', t);
  end loop;
end $$;

-- staff (administrator and office) work on everything operational
do $$ declare t text; begin
  foreach t in array array['routes','customers','salesman_route_assignments','customer_route_assignments','manufacturers','brands','categories','hsn_tax_codes',
    'product_packaging_options','price_categories','price_category_products','product_change_requests','suppliers','purchase_orders','purchase_order_items','vehicles',
    'stock_locations','vehicle_assignments','stock_inwards','stock_inward_items','vehicle_loads','vehicle_load_items','orders','order_items','prebookings','invoices',
    'invoice_versions','invoice_items','invoice_acknowledgements','deliveries','delivery_items','delivery_reminders','payments','payment_allocations','collections',
    'salesman_settlements','returns','return_items','wallet_accounts','wallet_payout_requests','shop_stock_movements','notifications','announcements','complaints',
    'complaint_updates','free_supply_entries','device_tokens'] loop
    execute format('create policy staff_all on %I for all to inaivo_app using (app_is_staff()) with check (app_is_staff())', t);
  end loop;
  -- read-only for staff
  foreach t in array array['stock_approvals','stock_balances','notification_deliveries','app_settings'] loop
    execute format('create policy staff_read on %I for select to inaivo_app using (app_is_staff())', t);
  end loop;
end $$;
-- approved catalogue: staff may add and edit only unapproved rows; administrators may edit all
create policy staff_read on products for select to inaivo_app using (app_is_staff());
create policy staff_insert on products for insert to inaivo_app with check (app_is_staff());
create policy staff_update on products for update to inaivo_app using (app_is_admin() or (app_is_staff() and status in ('PENDING','REJECTED'))) with check (app_is_staff());
create policy staff_read on product_prices for select to inaivo_app using (app_is_staff());
create policy staff_insert on product_prices for insert to inaivo_app with check (app_is_staff());
create policy staff_update on product_prices for update to inaivo_app using (app_is_admin() or (app_is_staff() and approval_status = 'PENDING')) with check (app_is_staff());
-- ledgers: no direct forgery of approved or system-generated entries
create policy staff_read on stock_movements for select to inaivo_app using (app_is_staff());
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN'));
create policy staff_read on wallet_transactions for select to inaivo_app using (app_is_staff());
create policy staff_insert on wallet_transactions for insert to inaivo_app with check (app_is_staff() and transaction_type <> 'RETURN_CREDIT'
  and (transaction_type not in ('MANUAL_CREDIT','MANUAL_DEBIT') or app_is_admin()));
-- file metadata, audit, configuration
create policy staff_all on file_assets for all to inaivo_app using (app_is_staff()) with check (app_is_staff());
create policy admin_write on app_settings for all to inaivo_app using (app_is_admin()) with check (app_is_admin());
create policy read_all on agency_profile for select to inaivo_app using (app_role() is not null);
create policy admin_insert on agency_profile for insert to inaivo_app with check (app_is_admin());
create policy admin_update on agency_profile for update to inaivo_app using (app_is_admin()) with check (app_is_admin());
create policy admin_read on audit_logs for select to inaivo_app using (app_is_admin());
create policy any_insert on audit_logs for insert to inaivo_app with check (app_role() is not null or app_flag('auth') or app_flag('worker'));
create policy read_all on status_transitions for select to inaivo_app using (true);

-- users and sessions
create policy self_read on users for select to inaivo_app using (id = app_user_id());
create policy self_update on users for update to inaivo_app using (id = app_user_id()) with check (id = app_user_id());
create policy staff_read on users for select to inaivo_app using (app_is_staff());
create policy auth_read on users for select to inaivo_app using (app_flag('auth'));
create policy auth_update on users for update to inaivo_app using (app_flag('auth')) with check (app_flag('auth'));
create policy admin_write on users for all to inaivo_app using (app_is_admin()) with check (app_is_admin());
create policy office_customers_insert on users for insert to inaivo_app with check (app_role() = 'OFFICE_STAFF' and role = 'CUSTOMER');
create policy office_customers_update on users for update to inaivo_app using (app_role() = 'OFFICE_STAFF' and role = 'CUSTOMER') with check (app_role() = 'OFFICE_STAFF' and role = 'CUSTOMER');
create policy own_or_auth on refresh_tokens for all to inaivo_app using (app_flag('auth') or user_id = app_user_id()) with check (app_flag('auth') or user_id = app_user_id());
create policy own_or_worker on device_tokens for all to inaivo_app using (user_id = app_user_id() or app_flag('worker')) with check (user_id = app_user_id() or app_flag('worker'));
create policy own_keys on idempotency_keys for all to inaivo_app using (user_id = app_user_id() or (user_id is null and app_flag('auth'))) with check (user_id = app_user_id() or (user_id is null and app_flag('auth')));
create policy any_insert on outbox_events for insert to inaivo_app with check (app_role() is not null or app_flag('worker'));
create policy worker_all on outbox_events for all to inaivo_app using (app_flag('worker')) with check (app_flag('worker'));
create policy worker_all on notifications for all to inaivo_app using (app_flag('worker')) with check (app_flag('worker'));
create policy worker_all on notification_deliveries for all to inaivo_app using (app_flag('worker')) with check (app_flag('worker'));

-- catalogue: every signed-in role sees only what is approved and currently effective
create policy catalogue_read on manufacturers for select to inaivo_app using (app_role() is not null and active);
create policy catalogue_read on brands for select to inaivo_app using (app_role() is not null and active);
create policy catalogue_read on categories for select to inaivo_app using (app_role() is not null and active);
create policy catalogue_read on price_categories for select to inaivo_app using (app_role() is not null and active);
create policy catalogue_read on price_category_products for select to inaivo_app using (app_role() is not null);
create policy catalogue_read on hsn_tax_codes for select to inaivo_app using (app_role() is not null and active);
create policy catalogue_read on products for select to inaivo_app using (app_role() is not null and status = 'APPROVED');
create policy catalogue_read on product_packaging_options for select to inaivo_app using (app_role() is not null and active and exists (select 1 from products p where p.id = product_id));
create policy catalogue_read on product_prices for select to inaivo_app using (app_role() is not null and approval_status = 'APPROVED' and effective_from <= now() and (effective_to is null or effective_to > now()));
create policy catalogue_read on routes for select to inaivo_app using (app_role() is not null);
create policy catalogue_read on announcements for select to inaivo_app using (app_role() is not null and status = 'PUBLISHED' and (expires_at is null or expires_at > now()));

-- customers see and create only their own records
create policy own on customers for select to inaivo_app using (user_id = app_user_id());
create policy own on customer_route_assignments for select to inaivo_app using (customer_id = app_customer_id());
create policy own on orders for select to inaivo_app using (customer_id = app_customer_id());
create policy own_insert on orders for insert to inaivo_app with check (customer_id = app_customer_id() and created_by = app_user_id() and status = 'SUBMITTED' and salesman_id is null);
create policy own_cancel on orders for update to inaivo_app using (customer_id = app_customer_id() and status = 'SUBMITTED') with check (customer_id = app_customer_id());
create policy via_order on order_items for select to inaivo_app using (exists (select 1 from orders o where o.id = order_id));
create policy via_order_insert on order_items for insert to inaivo_app with check (exists (select 1 from orders o where o.id = order_id and o.status = 'SUBMITTED'));
create policy own on invoices for select to inaivo_app using (customer_id = app_customer_id() or app_salesman_has_customer(customer_id));
create policy via_invoice on invoice_versions for select to inaivo_app using (exists (select 1 from invoices i where i.id = invoice_id));
create policy via_version on invoice_items for select to inaivo_app using (exists (select 1 from invoice_versions v where v.id = invoice_version_id));
create policy via_version on invoice_acknowledgements for select to inaivo_app using (customer_id = app_customer_id());
create policy own_insert on invoice_acknowledgements for insert to inaivo_app with check (customer_id = app_customer_id());
create policy own on deliveries for select to inaivo_app using (exists (select 1 from orders o where o.id = order_id) or assigned_salesman_id = app_user_id());
create policy salesman_update on deliveries for update to inaivo_app using (assigned_salesman_id = app_user_id()) with check (assigned_salesman_id = app_user_id());
create policy via_delivery on delivery_items for select to inaivo_app using (exists (select 1 from deliveries d where d.id = delivery_id));
create policy salesman_update on delivery_items for update to inaivo_app using (exists (select 1 from deliveries d where d.id = delivery_id and d.assigned_salesman_id = app_user_id()));
create policy own on payments for select to inaivo_app using (customer_id = app_customer_id() or received_by = app_user_id());
create policy salesman_insert on payments for insert to inaivo_app with check (app_role() = 'SALESMAN' and received_by = app_user_id() and app_salesman_has_customer(customer_id));
create policy via_payment on payment_allocations for select to inaivo_app using (exists (select 1 from payments p where p.id = payment_id));
create policy own on collections for select to inaivo_app using (salesman_id = app_user_id() or customer_id = app_customer_id());
create policy salesman_insert on collections for insert to inaivo_app with check (salesman_id = app_user_id() and app_salesman_has_customer(customer_id));
create policy own on salesman_settlements for select to inaivo_app using (salesman_id = app_user_id());
create policy own_insert on salesman_settlements for insert to inaivo_app with check (salesman_id = app_user_id() and status = 'SUBMITTED');
create policy own on returns for select to inaivo_app using (customer_id = app_customer_id() or app_salesman_has_customer(customer_id));
create policy own_insert on returns for insert to inaivo_app with check ((customer_id = app_customer_id() or app_salesman_has_customer(customer_id)) and status = 'REQUESTED');
create policy via_return on return_items for select to inaivo_app using (exists (select 1 from returns r where r.id = return_id));
create policy via_return_insert on return_items for insert to inaivo_app with check (exists (select 1 from returns r where r.id = return_id and r.status = 'REQUESTED'));
create policy own on wallet_accounts for select to inaivo_app using (customer_id = app_customer_id());
create policy via_account on wallet_transactions for select to inaivo_app using (exists (select 1 from wallet_accounts a where a.id = wallet_account_id));
create policy own on wallet_payout_requests for select to inaivo_app using (exists (select 1 from wallet_accounts a where a.id = wallet_account_id));
create policy own_insert on wallet_payout_requests for insert to inaivo_app with check (status = 'REQUESTED' and exists (select 1 from wallet_accounts a where a.id = wallet_account_id));
create policy own on shop_stock_movements for select to inaivo_app using (customer_id = app_customer_id() or app_salesman_has_customer(customer_id));
create policy customer_insert on shop_stock_movements for insert to inaivo_app with check (customer_id = app_customer_id() and source = 'CUSTOMER_REPORTED' and recorded_by = app_user_id());
create policy salesman_insert on shop_stock_movements for insert to inaivo_app with check (app_salesman_has_customer(customer_id) and source in ('AGENCY_DELIVERY','CORRECTION') and recorded_by = app_user_id());
create policy own on prebookings for select to inaivo_app using (customer_id = app_customer_id());
create policy own_insert on prebookings for insert to inaivo_app with check (customer_id = app_customer_id() and status = 'REQUESTED');
create policy own_update on prebookings for update to inaivo_app using (customer_id = app_customer_id()) with check (customer_id = app_customer_id());
create policy own on notifications for select to inaivo_app using (recipient_user_id = app_user_id());
create policy own_read on notifications for update to inaivo_app using (recipient_user_id = app_user_id()) with check (recipient_user_id = app_user_id());
create policy own on complaints for select to inaivo_app using (customer_id = app_customer_id());
create policy own_insert on complaints for insert to inaivo_app with check (customer_id = app_customer_id() and status = 'OPEN');
create policy via_complaint on complaint_updates for select to inaivo_app using (exists (select 1 from complaints c where c.id = complaint_id));
create policy own_insert on complaint_updates for insert to inaivo_app with check (updated_by = app_user_id() and exists (select 1 from complaints c where c.id = complaint_id));
create policy own on free_supply_entries for select to inaivo_app using (customer_id = app_customer_id() or issued_by = app_user_id());
create policy salesman_insert on free_supply_entries for insert to inaivo_app with check (issued_by = app_user_id() and app_salesman_has_customer(customer_id));

-- salesmen: their routes, vehicle and stock
create policy own on salesman_route_assignments for select to inaivo_app using (salesman_id = app_user_id());
create policy assigned on customers for select to inaivo_app using (app_salesman_has_customer(id));
create policy assigned on customer_route_assignments for select to inaivo_app using (app_salesman_has_customer(customer_id));
create policy salesman_read on orders for select to inaivo_app using (salesman_id = app_user_id() or created_by = app_user_id());
create policy salesman_insert on orders for insert to inaivo_app with check (salesman_id = app_user_id() and created_by = app_user_id() and status = 'SUBMITTED' and app_salesman_has_customer(customer_id));
create policy salesman_read on vehicles for select to inaivo_app using (app_salesman_has_vehicle(id));
create policy salesman_read on stock_locations for select to inaivo_app using (app_salesman_has_location(id));
create policy salesman_read on stock_balances for select to inaivo_app using (app_salesman_has_location(stock_location_id));
create policy own on vehicle_assignments for select to inaivo_app using (salesman_id = app_user_id());
create policy own on vehicle_loads for select to inaivo_app using (salesman_id = app_user_id());
create policy own_insert on vehicle_loads for insert to inaivo_app with check (salesman_id = app_user_id() and created_by = app_user_id() and status = 'PENDING' and app_salesman_has_vehicle(vehicle_id));
create policy via_load on vehicle_load_items for select to inaivo_app using (exists (select 1 from vehicle_loads l where l.id = vehicle_load_id));
create policy via_load_insert on vehicle_load_items for insert to inaivo_app with check (exists (select 1 from vehicle_loads l where l.id = vehicle_load_id and l.status = 'PENDING'));

-- file metadata: own files, shared branding, and files belonging to records the user may see
create policy own on file_assets for select to inaivo_app using (owner_user_id = app_user_id());
create policy own_insert on file_assets for insert to inaivo_app with check (owner_user_id = app_user_id() and upload_status = 'PENDING');
create policy own_update on file_assets for update to inaivo_app using (owner_user_id = app_user_id()) with check (owner_user_id = app_user_id());
create policy shared_read on file_assets for select to inaivo_app using (app_role() is not null and bucket_name in ('agency-assets','product-images','announcement-assets'));
create policy invoice_read on file_assets for select to inaivo_app using (bucket_name = 'invoice-pdfs' and entity_type = 'invoice' and exists (select 1 from invoices i where i.id = entity_id));
create policy return_read on file_assets for select to inaivo_app using (bucket_name = 'return-evidence' and entity_type = 'return' and exists (select 1 from returns r where r.id = entity_id));
