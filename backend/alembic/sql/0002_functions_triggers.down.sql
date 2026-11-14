drop view if exists v_reconciliation_discrepancies, v_wallet_reconciliation, v_stock_reconciliation;
do $$ declare t text; begin
  foreach t in array array['agency_profile','products','product_prices','hsn_tax_codes','app_settings','stock_inwards','payments','returns','wallet_payout_requests','vehicle_loads','invoices'] loop
    execute format('drop trigger if exists trg_audit on %I', t); end loop;
end $$;
drop trigger if exists trg_audit_ins on users; drop trigger if exists trg_audit_upd on users;
drop trigger if exists trg_audit_ins on customers; drop trigger if exists trg_audit_upd on customers;
drop function if exists audit_row_change(), approve_return(uuid,uuid,boolean,text), approve_vehicle_load(uuid,uuid,boolean), approve_stock_inward(uuid,uuid,boolean,text),
  approve_price(uuid,uuid,boolean,text), approve_product(uuid,uuid,boolean,text), next_doc_number(text);
drop sequence if exists doc_purchase_seq, doc_inward_seq, doc_order_seq, doc_invoice_seq, doc_delivery_seq, doc_payment_seq, doc_return_seq, doc_complaint_seq;
drop trigger if exists trg_stop_reminders on deliveries; drop function if exists stop_reminders_on_delivery();
drop trigger if exists trg_check_allocations on payment_allocations; drop function if exists check_payment_allocations();
drop trigger if exists trg_ack_customer on invoice_acknowledgements; drop function if exists ack_requires_matching_customer();
drop trigger if exists trg_invoice_item_guard on invoice_items; drop function if exists guard_invoice_item();
drop trigger if exists trg_invoice_version_guard on invoice_versions; drop function if exists guard_invoice_version(), invoice_version_is_locked(uuid);
do $$ declare t text; begin
  foreach t in array array['products','product_prices','product_change_requests','stock_inwards','vehicle_loads','orders','invoices','deliveries','returns','wallet_payout_requests','prebookings','payments'] loop
    execute format('drop trigger if exists trg_status on %I', t); end loop;
end $$;
drop function if exists validate_status_transition(); drop table if exists status_transitions;
do $$ declare t text; begin
  foreach t in array array['customers','salesman_route_assignments','vehicle_assignments','vehicle_loads','deliveries','orders','collections','salesman_settlements'] loop
    execute format('drop trigger if exists trg_role_customer on %I', t); execute format('drop trigger if exists trg_role_salesman on %I', t); end loop;
end $$;
drop function if exists check_user_role();
drop trigger if exists trg_check_order_item on order_items; drop function if exists check_order_item();
drop trigger if exists trg_check_packaging on product_packaging_options; drop function if exists check_packaging();
drop trigger if exists trg_wallet_apply on wallet_transactions; drop function if exists wallet_transaction_apply();
drop trigger if exists trg_stock_apply on stock_movements; drop function if exists stock_movement_apply();
do $$ declare t text; begin
  foreach t in array array['stock_movements','wallet_transactions','audit_logs','stock_approvals','invoice_acknowledgements','shop_stock_movements'] loop
    execute format('drop trigger if exists trg_append_only on %I', t); execute format('drop trigger if exists trg_no_truncate on %I', t); end loop;
  foreach t in array array['agency_profile','orders','order_items','invoices','invoice_versions','invoice_items','payments','payment_allocations','collections','returns','return_items','stock_inwards','stock_inward_items','purchase_orders','purchase_order_items','wallet_accounts','salesman_settlements','product_prices'] loop
    execute format('drop trigger if exists trg_no_delete on %I', t); end loop;
  foreach t in array array['agency_profile','users','customers','products','app_settings'] loop
    execute format('drop trigger if exists trg_updated_at on %I', t); end loop;
end $$;
drop function if exists forbid_delete(), forbid_mutation(), set_updated_at(), require_admin(uuid), app_is_admin(), app_is_staff(), app_flag(text), app_role(), app_user_id();
