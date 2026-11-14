do $$ declare p record; t text; begin
  for p in select schemaname, tablename, policyname from pg_policies where schemaname = 'public' loop
    execute format('drop policy %I on %I.%I', p.policyname, p.schemaname, p.tablename);
  end loop;
  for t in select tablename from pg_tables where schemaname = 'public' loop execute format('alter table %I disable row level security', t); end loop;
end $$;
drop function if exists claim_device_token(text, text, uuid);
drop trigger if exists trg_check_payout on wallet_payout_requests; drop function if exists check_payout_amount();
drop trigger if exists trg_return_values on return_items; drop function if exists guard_return_item_values();
drop trigger if exists trg_editable on stock_inward_items; drop trigger if exists trg_editable on vehicle_load_items; drop trigger if exists trg_editable on return_items;
drop function if exists guard_decided_children();
drop trigger if exists trg_customer_status on orders; drop trigger if exists trg_customer_status on prebookings; drop function if exists guard_customer_status();
drop trigger if exists trg_user_privileges on users; drop function if exists guard_user_privileges();
drop trigger if exists trg_admin_decision on products; drop trigger if exists trg_admin_decision on product_prices; drop trigger if exists trg_admin_decision on product_change_requests;
drop trigger if exists trg_admin_decision on stock_inwards; drop trigger if exists trg_admin_decision on returns; drop function if exists guard_admin_decision();
drop function if exists app_salesman_has_location(uuid), app_salesman_has_vehicle(uuid), app_salesman_has_customer(uuid), app_customer_id();
revoke all on all tables in schema public from inaivo_app; revoke all on all sequences in schema public from inaivo_app;
