create or replace function data_reset(p_reason text, p_zero_godown boolean) returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  actor uuid := app_user_id(); who text; why text := btrim(coalesce(p_reason, '')); removed jsonb := '{}'::jsonb; t text; c bigint; list text; trg record; seq text;
  wanted text[] := array[
    'bill_request_events','bill_request_items','bill_requests','order_billing_internal','order_discount_requests','order_draft_lines','order_drafts','order_fulfilment_items','order_fulfilments',
    'order_rejection','order_reminders','free_supply_entries','order_items','orders',
    'invoice_acknowledgements','invoice_share_links','invoice_items','invoice_versions','invoice_day_counters','p1_invoice_permit','invoices',
    'payment_allocations','payment_events','payment_reversals','collections','salesman_settlements','payments','wallet_transactions',
    'delivery_attempt_items','delivery_attempts','delivery_events','delivery_reminders','delivery_items','deliveries',
    'route_dispatch_events','route_dispatch_notifications','route_dispatch_invoices','route_dispatch_routes','dispatch_day_counters','route_dispatches',
    'return_item_outcomes','return_items','returns',
    'vehicle_closing_items','vehicle_closings','vehicle_load_items','vehicle_loads',
    'stock_reservation_events','stock_reservations','stock_adjustments','shop_stock_movements','stock_approvals','stock_inward_items','stock_inwards','purchase_order_items','purchase_orders','stock_movements',
    'notification_deliveries','notifications','idempotency_keys','outbox_events'];
  present text[] := '{}';
begin
  if actor is null or app_role() is distinct from 'ADMIN' then raise exception 'only an administrator can reset the records' using errcode = '42501'; end if;
  select full_name into who from users where id = actor and role::text = 'ADMIN' and status::text = 'ACTIVE';
  if who is null then raise exception 'only an administrator can reset the records' using errcode = '42501'; end if;
  if length(why) < 10 or length(why) > 500 then raise exception 'write the reason in 10 to 500 characters' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('data_reset', 0));

  foreach t in array wanted loop
    if to_regclass('public.' || t) is not null then
      present := present || t;
      execute format('select count(*) from public.%I', t) into c;
      removed := removed || jsonb_build_object(t, c);
    end if;
  end loop;
  select coalesce(sum(b.quantity_pieces), 0) into c from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is not null;
  removed := removed || jsonb_build_object('vehicle_pieces', c);
  if p_zero_godown then
    select coalesce(sum(b.quantity_pieces), 0) into c from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is null;
    removed := removed || jsonb_build_object('godown_pieces', c);
  end if;

  -- the "never truncate" guards are lifted for this one transaction only
  for trg in select tg.tgrelid::regclass::text as tbl, tg.tgname from pg_trigger tg join pg_class k on k.oid = tg.tgrelid
             where not tg.tgisinternal and (tg.tgtype & 32) <> 0 and k.relnamespace = 'public'::regnamespace and k.relname = any(present) loop
    execute format('alter table %s disable trigger %I', trg.tbl, trg.tgname);
  end loop;
  select string_agg(format('public.%I', x), ', ') into list from unnest(present) x;
  execute 'truncate table ' || list;          -- no CASCADE: a table outside the list that points here makes the whole reset fail, nothing is lost
  for trg in select tg.tgrelid::regclass::text as tbl, tg.tgname from pg_trigger tg join pg_class k on k.oid = tg.tgrelid
             where not tg.tgisinternal and (tg.tgtype & 32) <> 0 and k.relnamespace = 'public'::regnamespace and k.relname = any(present) loop
    execute format('alter table %s enable trigger %I', trg.tbl, trg.tgname);
  end loop;

  if p_zero_godown then
    delete from stock_balances where true;
  else
    delete from stock_balances b using stock_locations l where l.id = b.stock_location_id and l.vehicle_id is not null;
    -- one opening line per product so the new stock history agrees with the godown count that was kept
    alter table stock_movements disable trigger trg_stock_apply;
    insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by, notes)
      select product_id, stock_location_id, 'OPENING_BALANCE', quantity_pieces, 'DATA_RESET', actor, 'Godown count kept at data reset' from stock_balances where quantity_pieces > 0;
    alter table stock_movements enable trigger trg_stock_apply;
  end if;
  update wallet_accounts set balance = 0 where balance <> 0;

  alter table audit_logs disable trigger trg_append_only;
  delete from audit_logs where entity_type ~ '^(order|invoice|payment|deliver|route_dispatch|stock_|vehicle_closing|vehicle_load|return|collection|bill_request|purchase)';
  alter table audit_logs enable trigger trg_append_only;

  foreach seq in array array['doc_delivery_seq','doc_order_seq','doc_payment_seq','doc_invoice_seq','doc_return_seq','doc_purchase_seq','doc_inward_seq','seq_adjustment','seq_bill_request','seq_closing','seq_inward','seq_vehicle_load'] loop
    if to_regclass('public.' || seq) is not null then execute format('alter sequence public.%I restart', seq); end if;
  end loop;

  insert into data_reset_log (reset_by, actor_name, reason, godown_stock, removed) values (actor, who, why, case when p_zero_godown then 'ZERO' else 'KEEP' end, removed);
  insert into audit_logs (actor_user_id, action, entity_type, after_data) values (actor, 'system.data_reset', 'system', jsonb_build_object('reason', why, 'godownStock', case when p_zero_godown then 'ZERO' else 'KEEP' end, 'removed', removed));
  return removed;
end $$;

drop function if exists data_reset_parts(text, text[]);
