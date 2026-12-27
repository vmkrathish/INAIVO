-- V10: the administrator can reset only the chosen parts. Catalogue, prices, users, customers, routes, vehicles and settings are never touched.
create or replace function data_reset_parts(p_reason text, p_parts text[]) returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  actor uuid := app_user_id(); who text; why text := btrim(coalesce(p_reason, '')); removed jsonb := '{}'::jsonb; t text; c bigint; list text; trg record; seq text;
  parts text[]; wanted text[] := '{}'; seqs text[] := '{}'; present text[] := '{}'; everything boolean;
  sales boolean; money boolean; vehicle boolean; closings boolean; inward boolean; history boolean; godown boolean; notes boolean;
begin
  if actor is null or app_role() is distinct from 'ADMIN' then raise exception 'only an administrator can reset the records' using errcode = '42501'; end if;
  select full_name into who from users where id = actor and role::text = 'ADMIN' and status::text = 'ACTIVE';
  if who is null then raise exception 'only an administrator can reset the records' using errcode = '42501'; end if;
  if length(why) < 10 or length(why) > 500 then raise exception 'write the reason in 10 to 500 characters' using errcode = '22023'; end if;
  if coalesce(array_length(p_parts, 1), 0) = 0 or not p_parts <@ array['SALES','PAYMENTS','VEHICLE','CLOSINGS','INWARD','HISTORY','GODOWN','NOTIFICATIONS'] then
    raise exception 'choose what to reset' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('data_reset', 0));

  sales := 'SALES' = any(p_parts); money := sales or 'PAYMENTS' = any(p_parts);        -- a bill cannot go while its money stays
  vehicle := 'VEHICLE' = any(p_parts); closings := 'CLOSINGS' = any(p_parts); inward := 'INWARD' = any(p_parts);
  history := 'HISTORY' = any(p_parts); godown := 'GODOWN' = any(p_parts); notes := 'NOTIFICATIONS' = any(p_parts);
  everything := sales and vehicle and closings and inward and history and notes;
  select array_agg(x order by x) into parts from (select distinct unnest(p_parts || case when money then array['PAYMENTS'] else '{}'::text[] end) as x) u;

  if sales then
    wanted := wanted || array['bill_request_events','bill_request_items','bill_requests','order_billing_internal','order_discount_requests','order_draft_lines','order_drafts','order_fulfilment_items','order_fulfilments',
      'order_rejection','order_reminders','free_supply_entries','order_items','orders','invoice_acknowledgements','invoice_share_links','invoice_items','invoice_versions','invoice_day_counters','p1_invoice_permit','invoices',
      'delivery_attempt_items','delivery_attempts','delivery_events','delivery_reminders','delivery_items','deliveries',
      'route_dispatch_events','route_dispatch_notifications','route_dispatch_invoices','route_dispatch_routes','dispatch_day_counters','route_dispatches',
      'return_item_outcomes','return_items','returns','stock_reservation_events','stock_reservations','idempotency_keys','outbox_events'];
    seqs := seqs || array['doc_delivery_seq','doc_order_seq','doc_invoice_seq','doc_return_seq','seq_bill_request'];
  end if;
  if money then
    wanted := wanted || array['payment_allocations','payment_events','payment_reversals','collections','salesman_settlements','payments','wallet_transactions'];
    seqs := seqs || array['doc_payment_seq'];
  end if;
  if vehicle then wanted := wanted || array['vehicle_load_items','vehicle_loads']; seqs := seqs || array['seq_vehicle_load']; end if;
  if closings then wanted := wanted || array['vehicle_closing_items','vehicle_closings']; seqs := seqs || array['seq_closing']; end if;
  if inward then
    wanted := wanted || array['stock_approvals','stock_inward_items','stock_inwards','purchase_order_items','purchase_orders'];
    seqs := seqs || array['doc_purchase_seq','doc_inward_seq','seq_inward'];
  end if;
  if history then
    wanted := wanted || array['shop_stock_movements','stock_movements'];
    if closings then wanted := wanted || array['stock_adjustments']; seqs := seqs || array['seq_adjustment']; end if;   -- closings point at adjustments
  end if;
  if notes then wanted := wanted || array['notification_deliveries','notifications']; end if;

  foreach t in array wanted loop
    if to_regclass('public.' || t) is not null then
      present := present || t;
      execute format('select count(*) from public.%I', t) into c;
      removed := removed || jsonb_build_object(t, c);
    end if;
  end loop;
  if vehicle then
    select coalesce(sum(b.quantity_pieces), 0) into c from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is not null;
    removed := removed || jsonb_build_object('vehicle_pieces', c);
  end if;
  if godown then
    select coalesce(sum(b.quantity_pieces), 0) into c from stock_balances b join stock_locations l on l.id = b.stock_location_id where l.vehicle_id is null;
    removed := removed || jsonb_build_object('godown_pieces', c);
  end if;
  removed := removed || jsonb_build_object('parts', to_jsonb(parts));

  if array_length(present, 1) > 0 then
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
  end if;

  if vehicle or godown or history then
    alter table stock_movements disable trigger trg_stock_apply;     -- the balances are set here, the lines only record it
    if not history then                                              -- history is kept, so it must show why the count became zero
      insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by, notes)
        select b.product_id, b.stock_location_id, 'ADJUSTMENT', -b.quantity_pieces, 'DATA_RESET', actor, 'Stock made zero at data reset'
          from stock_balances b join stock_locations l on l.id = b.stock_location_id
         where b.quantity_pieces <> 0 and ((vehicle and l.vehicle_id is not null) or (godown and l.vehicle_id is null));
    end if;
    delete from stock_balances b using stock_locations l where l.id = b.stock_location_id and ((vehicle and l.vehicle_id is not null) or (godown and l.vehicle_id is null));
    if history then                                                  -- one opening line per count that stays, so the new history agrees
      insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, created_by, notes)
        select product_id, stock_location_id, 'OPENING_BALANCE', quantity_pieces, 'DATA_RESET', actor, 'Count kept at data reset' from stock_balances where quantity_pieces > 0;
    end if;
    alter table stock_movements enable trigger trg_stock_apply;
  end if;
  if money then update wallet_accounts set balance = 0 where balance <> 0; end if;

  if everything then
    alter table audit_logs disable trigger trg_append_only;
    delete from audit_logs where entity_type ~ '^(order|invoice|payment|deliver|route_dispatch|stock_|vehicle_closing|vehicle_load|return|collection|bill_request|purchase)';
    alter table audit_logs enable trigger trg_append_only;
  end if;

  foreach seq in array seqs loop
    if to_regclass('public.' || seq) is not null then execute format('alter sequence public.%I restart', seq); end if;
  end loop;

  insert into data_reset_log (reset_by, actor_name, reason, godown_stock, removed) values (actor, who, why, case when godown then 'ZERO' else 'KEEP' end, removed);
  insert into audit_logs (actor_user_id, action, entity_type, after_data) values (actor, 'system.data_reset', 'system', jsonb_build_object('reason', why, 'removed', removed));
  return removed;
end $$;

-- the older "reset everything" call now uses the same code
create or replace function data_reset(p_reason text, p_zero_godown boolean) returns jsonb language sql security definer set search_path to 'public', 'pg_temp' as $$
  select data_reset_parts(p_reason, array['SALES','PAYMENTS','VEHICLE','CLOSINGS','INWARD','HISTORY','NOTIFICATIONS'] || case when p_zero_godown then array['GODOWN'] else '{}'::text[] end)
$$;

revoke all on function data_reset_parts(text, text[]) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function data_reset_parts(text, text[]) from anon, authenticated; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then grant execute on function data_reset_parts(text, text[]) to inaivo_app; end if;
end $$;
