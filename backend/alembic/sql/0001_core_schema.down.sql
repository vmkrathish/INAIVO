drop table if exists free_supply_entries, app_settings, outbox_events, idempotency_keys, audit_logs, complaint_updates, complaints, announcements,
  notification_deliveries, notifications, shop_stock_movements, wallet_payout_requests, wallet_transactions, wallet_accounts, return_items, returns,
  salesman_settlements, collections, payment_allocations, payments, delivery_reminders, delivery_items, deliveries, invoice_acknowledgements, invoice_items,
  invoice_versions, invoices, prebookings, order_items, orders, vehicle_load_items, vehicle_loads, stock_balances, stock_movements, stock_approvals,
  stock_inward_items, stock_inwards, vehicle_assignments, stock_locations, vehicles, purchase_order_items, purchase_orders, suppliers, product_change_requests,
  product_prices, price_category_products, price_categories, product_packaging_options, products, hsn_tax_codes, categories, brands, manufacturers,
  customer_route_assignments, salesman_route_assignments, customers, routes, file_assets, device_tokens, refresh_tokens, agency_profile, users cascade;
drop type if exists ack_action, shop_stock_source, payout_method, payment_method, decision_action, inward_status, location_type, change_request_type,
  approval_status, product_status, user_status, user_role;
