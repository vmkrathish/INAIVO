-- Part 2: request-context helpers, invariants, approval workflows, audit, reconciliation.

-- request context (set by FastAPI per transaction; never by clients) ------------------------------------------
create function app_user_id() returns uuid language sql stable as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
create function app_role() returns text language sql stable as $$ select nullif(current_setting('app.role', true), '') $$;
create function app_flag(f text) returns boolean language sql stable as $$ select coalesce(current_setting('app.' || f, true), '') = 'on' $$;
create function app_is_staff() returns boolean language sql stable as $$ select app_role() in ('ADMIN','OFFICE_STAFF') $$;
create function app_is_admin() returns boolean language sql stable as $$ select app_role() = 'ADMIN' $$;
create function require_admin(p_user uuid) returns void language plpgsql stable as $$
begin
  if app_role() is distinct from 'ADMIN' or app_user_id() is distinct from p_user then
    raise exception 'administrator approval required' using errcode = '42501';
  end if;
end $$;

-- updated_at ---------------------------------------------------------------------------------------------------------
create function set_updated_at() returns trigger language plpgsql as $$ begin new.updated_at := now(); return new; end $$;
create trigger trg_updated_at before update on agency_profile for each row execute function set_updated_at();
create trigger trg_updated_at before update on users for each row execute function set_updated_at();
create trigger trg_updated_at before update on customers for each row execute function set_updated_at();
create trigger trg_updated_at before update on products for each row execute function set_updated_at();
create trigger trg_updated_at before update on app_settings for each row execute function set_updated_at();

-- append-only ledgers and never-delete history -------------------------------------------------------------------------
create function forbid_mutation() returns trigger language plpgsql as $$
begin raise exception 'table % is append-only', tg_table_name using errcode = '42501'; end $$;
create function forbid_delete() returns trigger language plpgsql as $$
begin raise exception 'rows in % are never deleted; use a status change', tg_table_name using errcode = '42501'; end $$;
do $$ declare t text; begin
  foreach t in array array['stock_movements','wallet_transactions','audit_logs','stock_approvals','invoice_acknowledgements','shop_stock_movements'] loop
    execute format('create trigger trg_append_only before update or delete on %I for each row execute function forbid_mutation()', t);
    execute format('create trigger trg_no_truncate before truncate on %I for each statement execute function forbid_mutation()', t);
  end loop;
  foreach t in array array['agency_profile','orders','order_items','invoices','invoice_versions','invoice_items','payments','payment_allocations','collections',
      'returns','return_items','stock_inwards','stock_inward_items','purchase_orders','purchase_order_items','wallet_accounts','salesman_settlements','product_prices'] loop
    execute format('create trigger trg_no_delete before delete on %I for each row execute function forbid_delete()', t);
  end loop;
end $$;

-- stock: ledger writes keep the projection in step, atomically; negative stock is impossible --------------------------
create function stock_movement_apply() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare st product_status; loc boolean;
begin
  select status into st from products where id = new.product_id;
  if st is null or st not in ('APPROVED','INACTIVE') then
    raise exception 'product % is not approved; it cannot hold stock', new.product_id using errcode = '55000';
  end if;
  select active into loc from stock_locations where id = new.stock_location_id;
  if loc is distinct from true and new.quantity_delta_pieces > 0 then
    raise exception 'stock location is inactive' using errcode = '55000';
  end if;
  begin
    -- update first: INSERT .. ON CONFLICT would check the proposed row (a negative delta) against the CHECK constraint before resolving the conflict
    update stock_balances set quantity_pieces = quantity_pieces + new.quantity_delta_pieces, updated_at = now()
     where product_id = new.product_id and stock_location_id = new.stock_location_id;     -- row lock serialises writers
    if not found then
      if new.quantity_delta_pieces < 0 then raise exception 'insufficient_stock' using errcode = '23514'; end if;
      insert into stock_balances (product_id, stock_location_id, quantity_pieces) values (new.product_id, new.stock_location_id, new.quantity_delta_pieces)
      on conflict (product_id, stock_location_id)
      do update set quantity_pieces = stock_balances.quantity_pieces + excluded.quantity_pieces, updated_at = now();
    end if;
  exception when check_violation then
    raise exception 'insufficient_stock' using errcode = '23514';
  end;
  return new;
end $$;
create trigger trg_stock_apply before insert on stock_movements for each row execute function stock_movement_apply();

create function wallet_transaction_apply() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  begin
    update wallet_accounts set balance = balance + new.amount where id = new.wallet_account_id;   -- row lock serialises writers
  exception when check_violation then
    raise exception 'insufficient_wallet' using errcode = '23514';
  end;
  if not found then raise exception 'wallet account not found' using errcode = '23503'; end if;
  return new;
end $$;
create trigger trg_wallet_apply before insert on wallet_transactions for each row execute function wallet_transaction_apply();

-- reconciliation: projections against ledgers -----------------------------------------------------------------------------
create view v_stock_reconciliation with (security_invoker = true) as
  select product_id, stock_location_id, coalesce(b.quantity_pieces, 0) as projected_pieces, coalesce(l.ledger_pieces, 0) as ledger_pieces,
         coalesce(b.quantity_pieces, 0) - coalesce(l.ledger_pieces, 0) as difference
  from stock_balances b full join (select product_id, stock_location_id, sum(quantity_delta_pieces)::bigint as ledger_pieces
                                   from stock_movements group by 1, 2) l using (product_id, stock_location_id);
create view v_wallet_reconciliation with (security_invoker = true) as
  select a.id as wallet_account_id, a.customer_id, a.balance as projected_balance, coalesce(sum(t.amount), 0) as ledger_balance,
         a.balance - coalesce(sum(t.amount), 0) as difference
  from wallet_accounts a left join wallet_transactions t on t.wallet_account_id = a.id group by a.id;
create view v_reconciliation_discrepancies with (security_invoker = true) as
  select 'STOCK'::text as kind, product_id::text as subject, stock_location_id::text as detail, difference::numeric as difference from v_stock_reconciliation where difference <> 0
  union all select 'WALLET', wallet_account_id::text, customer_id::text, difference from v_wallet_reconciliation where difference <> 0;

-- packaging rules ------------------------------------------------------------------------------------------------------------
create function check_packaging() returns trigger language plpgsql as $$
declare pid uuid := coalesce(new.product_id, old.product_id); c bigint; h bigint; q bigint;
begin
  select max(piece_quantity) filter (where unit_code = 'CASE'), max(piece_quantity) filter (where unit_code = 'HALF_CASE'),
         max(piece_quantity) filter (where unit_code = 'QUARTER_CASE')
    into c, h, q from product_packaging_options where product_id = pid and active;
  if (h is not null or q is not null) and c is null then raise exception 'a full-case option is required for product %', pid using errcode = '23514'; end if;
  if h is not null and h >= c then raise exception 'half case (%) must be smaller than the full case (%)', h, c using errcode = '23514'; end if;
  if q is not null and (q >= c or (h is not null and q >= h)) then raise exception 'quarter case (%) must be smaller than the half case and the full case', q using errcode = '23514'; end if;
  return null;
end $$;
create constraint trigger trg_check_packaging after insert or update on product_packaging_options deferrable initially deferred
  for each row execute function check_packaging();

create function check_order_item() returns trigger language plpgsql as $$
declare o record; p product_status;
begin
  select piece_quantity, customer_order_allowed, office_order_allowed into o from product_packaging_options
   where id = new.packaging_option_id and product_id = new.product_id and active;
  if not found then raise exception 'packaging option is not available for this product' using errcode = '23514'; end if;
  if new.quantity_pieces <> new.ordered_quantity * o.piece_quantity then
    raise exception 'quantity_pieces (%) must equal ordered quantity x pieces per unit (% x %)', new.quantity_pieces, new.ordered_quantity, o.piece_quantity using errcode = '23514';
  end if;
  if app_role() = 'CUSTOMER' and not o.customer_order_allowed then raise exception 'this unit cannot be ordered by customers' using errcode = '42501'; end if;
  if app_role() <> 'CUSTOMER' and not o.office_order_allowed then raise exception 'this unit cannot be ordered by staff' using errcode = '42501'; end if;
  select status into p from products where id = new.product_id;
  if p is distinct from 'APPROVED' then raise exception 'product is not in the active catalogue' using errcode = '55000'; end if;
  return new;
end $$;
create trigger trg_check_order_item before insert or update on order_items for each row execute function check_order_item();

-- who may hold which role in which column ------------------------------------------------------------------------------------
create function check_user_role() returns trigger language plpgsql as $$
declare uid uuid; r user_role;
begin
  uid := nullif(to_jsonb(new) ->> tg_argv[0], '')::uuid;
  if uid is null then return new; end if;
  select role into r from users where id = uid;
  if r is distinct from tg_argv[1]::user_role then raise exception '% must be a % user', tg_argv[0], tg_argv[1] using errcode = '23514'; end if;
  return new;
end $$;
create trigger trg_role_customer before insert or update on customers for each row execute function check_user_role('user_id', 'CUSTOMER');
create trigger trg_role_salesman before insert or update on salesman_route_assignments for each row execute function check_user_role('salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on vehicle_assignments for each row execute function check_user_role('salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on vehicle_loads for each row execute function check_user_role('salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on deliveries for each row execute function check_user_role('assigned_salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on orders for each row execute function check_user_role('salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on collections for each row execute function check_user_role('salesman_id', 'SALESMAN');
create trigger trg_role_salesman before insert or update on salesman_settlements for each row execute function check_user_role('salesman_id', 'SALESMAN');

-- status transitions (reference data: the workflow rules themselves) ---------------------------------------------------------
create table status_transitions (entity varchar(40) not null, from_status varchar(30) not null, to_status varchar(30) not null, primary key (entity, from_status, to_status));
insert into status_transitions values
 ('product','PENDING','APPROVED'),('product','PENDING','REJECTED'),('product','APPROVED','INACTIVE'),('product','INACTIVE','APPROVED'),('product','REJECTED','PENDING'),
 ('product_price','PENDING','APPROVED'),('product_price','PENDING','REJECTED'),
 ('change_request','PENDING','APPROVED'),('change_request','PENDING','REJECTED'),
 ('stock_inward','PENDING','APPROVED'),('stock_inward','PENDING','REJECTED'),
 ('vehicle_load','PENDING','APPROVED'),('vehicle_load','PENDING','REJECTED'),
 ('order','SUBMITTED','CONFIRMED'),('order','SUBMITTED','CANCELLED'),('order','CONFIRMED','INVOICED'),('order','CONFIRMED','CANCELLED'),
 ('order','INVOICED','PARTIALLY_DELIVERED'),('order','INVOICED','DELIVERED'),('order','PARTIALLY_DELIVERED','DELIVERED'),
 ('invoice','ISSUED','REVISION_PENDING'),('invoice','ISSUED','ACKNOWLEDGED'),('invoice','ISSUED','CANCELLED'),
 ('invoice','REVISION_PENDING','ISSUED'),('invoice','REVISION_PENDING','ACKNOWLEDGED'),('invoice','REVISION_PENDING','CANCELLED'),
 ('delivery','PENDING','SCHEDULED'),('delivery','PENDING','OUT_FOR_DELIVERY'),('delivery','PENDING','CANCELLED'),('delivery','SCHEDULED','OUT_FOR_DELIVERY'),
 ('delivery','SCHEDULED','CANCELLED'),('delivery','OUT_FOR_DELIVERY','DELIVERED'),('delivery','OUT_FOR_DELIVERY','PARTIALLY_DELIVERED'),
 ('delivery','OUT_FOR_DELIVERY','FAILED'),('delivery','FAILED','SCHEDULED'),('delivery','FAILED','CANCELLED'),('delivery','PARTIALLY_DELIVERED','DELIVERED'),
 ('delivery','PARTIALLY_DELIVERED','SCHEDULED'),
 ('return','REQUESTED','APPROVED'),('return','REQUESTED','REJECTED'),('return','APPROVED','COMPLETED'),
 ('payout','REQUESTED','APPROVED'),('payout','REQUESTED','REJECTED'),('payout','APPROVED','PAID'),('payout','APPROVED','REJECTED'),
 ('prebooking','REQUESTED','NOTIFIED'),('prebooking','REQUESTED','CANCELLED'),('prebooking','REQUESTED','EXPIRED'),
 ('prebooking','NOTIFIED','CONFIRMED'),('prebooking','NOTIFIED','EXPIRED'),('prebooking','NOTIFIED','CANCELLED'),
 ('payment','PENDING','CONFIRMED'),('payment','PENDING','FAILED'),('payment','CONFIRMED','REVERSED');
create function validate_status_transition() returns trigger language plpgsql as $$
declare o text := to_jsonb(old) ->> tg_argv[1]; n text := to_jsonb(new) ->> tg_argv[1];
begin
  if o is distinct from n and not exists (select 1 from status_transitions where entity = tg_argv[0] and from_status = o and to_status = n) then
    raise exception 'illegal % status change % -> %', tg_argv[0], o, n using errcode = '55000';
  end if;
  return new;
end $$;
create trigger trg_status before update on products for each row execute function validate_status_transition('product', 'status');
create trigger trg_status before update on product_prices for each row execute function validate_status_transition('product_price', 'approval_status');
create trigger trg_status before update on product_change_requests for each row execute function validate_status_transition('change_request', 'status');
create trigger trg_status before update on stock_inwards for each row execute function validate_status_transition('stock_inward', 'status');
create trigger trg_status before update on vehicle_loads for each row execute function validate_status_transition('vehicle_load', 'status');
create trigger trg_status before update on orders for each row execute function validate_status_transition('order', 'status');
create trigger trg_status before update on invoices for each row execute function validate_status_transition('invoice', 'status');
create trigger trg_status before update on deliveries for each row execute function validate_status_transition('delivery', 'status');
create trigger trg_status before update on returns for each row execute function validate_status_transition('return', 'status');
create trigger trg_status before update on wallet_payout_requests for each row execute function validate_status_transition('payout', 'status');
create trigger trg_status before update on prebookings for each row execute function validate_status_transition('prebooking', 'status');
create trigger trg_status before update on payments for each row execute function validate_status_transition('payment', 'status');

-- invoices: immutable once acknowledged; history never rewritten -------------------------------------------------------------
create function invoice_version_is_locked(v uuid) returns boolean language sql stable as
  $$ select exists (select 1 from invoice_acknowledgements where invoice_version_id = v and action = 'ACCEPTED') $$;
create function guard_invoice_version() returns trigger language plpgsql as $$
begin
  if invoice_version_is_locked(old.id) and ((to_jsonb(new) - 'payment_status') is distinct from (to_jsonb(old) - 'payment_status')) then
    raise exception 'invoice version % is acknowledged and immutable; create a new version', old.id using errcode = '55000';
  end if;
  return new;
end $$;
create trigger trg_invoice_version_guard before update on invoice_versions for each row execute function guard_invoice_version();
create function guard_invoice_item() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' then raise exception 'invoice lines are never edited; create a new invoice version' using errcode = '55000'; end if;
  if invoice_version_is_locked(new.invoice_version_id) then raise exception 'invoice version is acknowledged and immutable' using errcode = '55000'; end if;
  return new;
end $$;
create trigger trg_invoice_item_guard before insert or update on invoice_items for each row execute function guard_invoice_item();
create function ack_requires_matching_customer() returns trigger language plpgsql as $$
begin
  if not exists (select 1 from invoice_versions v join invoices i on i.id = v.invoice_id where v.id = new.invoice_version_id and i.customer_id = new.customer_id) then
    raise exception 'acknowledgement customer does not own this invoice' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger trg_ack_customer before insert on invoice_acknowledgements for each row execute function ack_requires_matching_customer();

-- payments ----------------------------------------------------------------------------------------------------------------------
create function check_payment_allocations() returns trigger language plpgsql as $$
declare pid uuid := coalesce(new.payment_id, old.payment_id); amt numeric; alloc numeric;
begin
  select amount into amt from payments where id = pid;
  select coalesce(sum(allocated_amount), 0) into alloc from payment_allocations where payment_id = pid;
  if alloc > amt then raise exception 'allocations (%) exceed payment amount (%)', alloc, amt using errcode = '23514'; end if;
  return null;
end $$;
create constraint trigger trg_check_allocations after insert or update on payment_allocations deferrable initially deferred
  for each row execute function check_payment_allocations();

-- delivery reminders stop only when delivery completes or is cancelled; acknowledgement never completes a delivery ----------------
create function stop_reminders_on_delivery() returns trigger language plpgsql as $$
begin
  if new.status in ('DELIVERED','CANCELLED') and old.status is distinct from new.status then
    update delivery_reminders set status = 'STOPPED' where delivery_id = new.id and status in ('SCHEDULED','SENT','ACKNOWLEDGED');
  end if;
  return new;
end $$;
create trigger trg_stop_reminders after update of status on deliveries for each row execute function stop_reminders_on_delivery();

-- document numbers --------------------------------------------------------------------------------------------------------------
create sequence doc_purchase_seq; create sequence doc_inward_seq; create sequence doc_order_seq; create sequence doc_invoice_seq;
create sequence doc_delivery_seq; create sequence doc_payment_seq; create sequence doc_return_seq; create sequence doc_complaint_seq;
create function next_doc_number(p_kind text) returns text language plpgsql as $$
declare pfx text; n bigint;
begin
  case p_kind
    when 'PURCHASE' then pfx := 'PO';  n := nextval('doc_purchase_seq');
    when 'INWARD'   then pfx := 'GRN'; n := nextval('doc_inward_seq');
    when 'ORDER'    then pfx := 'ORD'; n := nextval('doc_order_seq');
    when 'INVOICE'  then select coalesce(invoice_prefix, 'INV') into pfx from agency_profile where id = 1; pfx := coalesce(pfx, 'INV'); n := nextval('doc_invoice_seq');
    when 'DELIVERY' then pfx := 'DLV'; n := nextval('doc_delivery_seq');
    when 'PAYMENT'  then pfx := 'PAY'; n := nextval('doc_payment_seq');
    when 'RETURN'   then pfx := 'RET'; n := nextval('doc_return_seq');
    when 'COMPLAINT' then pfx := 'CMP'; n := nextval('doc_complaint_seq');
    else raise exception 'unknown document kind %', p_kind;
  end case;
  return pfx || '-' || lpad(n::text, 6, '0');   -- unique, increasing; not gap-free (a rolled-back transaction burns a number)
end $$;

-- approval workflows (administrator only, enforced in the database as well as the API) ----------------------------------------
create function approve_product(p_product uuid, p_user uuid, p_approve boolean, p_reason text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform require_admin(p_user);
  perform 1 from products where id = p_product for update;
  if not found then raise exception 'product not found' using errcode = 'P0002'; end if;
  if p_approve then update products set status = 'APPROVED', approved_by = p_user, approved_at = now(), rejection_reason = null, updated_by = p_user where id = p_product;
  else update products set status = 'REJECTED', rejection_reason = p_reason, updated_by = p_user where id = p_product; end if;
end $$;

create function approve_price(p_price uuid, p_user uuid, p_approve boolean, p_reason text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare pr product_prices%rowtype; zero constant uuid := '00000000-0000-0000-0000-000000000000';
begin
  perform require_admin(p_user);
  select * into pr from product_prices where id = p_price for update;
  if not found then raise exception 'price not found' using errcode = 'P0002'; end if;
  if pr.approval_status <> 'PENDING' then raise exception 'price already decided' using errcode = '55000'; end if;
  if p_approve then
    update product_prices set effective_to = pr.effective_from    -- the old approved price stays active until the new one starts
     where product_id = pr.product_id and coalesce(price_category_id, zero) = coalesce(pr.price_category_id, zero)
       and approval_status = 'APPROVED' and effective_from < pr.effective_from and (effective_to is null or effective_to > pr.effective_from);
    update product_prices set approval_status = 'APPROVED', approved_by = p_user, approved_at = now() where id = p_price;
  else
    update product_prices set approval_status = 'REJECTED', approved_by = p_user, approved_at = now(), rejection_reason = p_reason where id = p_price;
  end if;
end $$;

create function approve_stock_inward(p_inward uuid, p_user uuid, p_approve boolean, p_reason text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare si stock_inwards%rowtype; it record;
begin
  perform require_admin(p_user);
  select * into si from stock_inwards where id = p_inward for update;
  if not found then raise exception 'stock inward not found' using errcode = 'P0002'; end if;
  if si.status <> 'PENDING' then raise exception 'stock inward already decided' using errcode = '55000'; end if;
  insert into stock_approvals (stock_inward_id, action, action_by, reason) values (p_inward, case when p_approve then 'APPROVED' else 'REJECTED' end::decision_action, p_user, p_reason);
  update stock_inwards set status = case when p_approve then 'APPROVED' else 'REJECTED' end::inward_status, approved_by = p_user, approved_at = now() where id = p_inward;
  if p_approve then   -- only approved stock reaches the ledger, exactly once (status check + unique index)
    for it in select product_id, quantity_pieces, unit_cost from stock_inward_items where stock_inward_id = p_inward loop
      insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, reference_id, unit_cost, created_by)
      values (it.product_id, si.destination_location_id, 'INWARD_APPROVED', it.quantity_pieces, 'STOCK_INWARD', p_inward, it.unit_cost, p_user);
    end loop;
  end if;
end $$;

create function approve_vehicle_load(p_load uuid, p_user uuid, p_approve boolean) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare vl vehicle_loads%rowtype; godown uuid; veh uuid; it record; n int; src uuid; dst uuid; out_t text; in_t text;
begin
  if app_role() not in ('ADMIN','OFFICE_STAFF') or app_user_id() is distinct from p_user then raise exception 'staff approval required' using errcode = '42501'; end if;
  select * into vl from vehicle_loads where id = p_load for update;
  if not found then raise exception 'vehicle load not found' using errcode = 'P0002'; end if;
  if vl.status <> 'PENDING' then raise exception 'vehicle load already decided' using errcode = '55000'; end if;
  if vl.created_by = p_user and app_role() <> 'ADMIN' then raise exception 'you cannot approve a load you created' using errcode = '42501'; end if;
  update vehicle_loads set status = case when p_approve then 'APPROVED' else 'REJECTED' end, approved_by = p_user where id = p_load;
  if not p_approve then return; end if;
  select count(*) into n from stock_locations where location_type = 'GODOWN' and active;
  if n <> 1 then raise exception 'exactly one active godown is required (found %)', n using errcode = '55000'; end if;
  select id into godown from stock_locations where location_type = 'GODOWN' and active;
  select id into veh from stock_locations where vehicle_id = vl.vehicle_id and active;
  if veh is null then raise exception 'vehicle has no active stock location' using errcode = '55000'; end if;
  if vl.direction = 'LOAD' then src := godown; dst := veh; out_t := 'VEHICLE_LOAD_OUT'; in_t := 'VEHICLE_LOAD_IN';
  else src := veh; dst := godown; out_t := 'VEHICLE_UNLOAD_OUT'; in_t := 'VEHICLE_UNLOAD_IN'; end if;
  for it in select product_id, quantity_pieces from vehicle_load_items where vehicle_load_id = p_load loop
    insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, reference_id, created_by)
    values (it.product_id, src, out_t, -it.quantity_pieces, 'VEHICLE_LOAD', p_load, p_user);
    insert into stock_movements (product_id, stock_location_id, movement_type, quantity_delta_pieces, reference_type, reference_id, created_by)
    values (it.product_id, dst, in_t, it.quantity_pieces, 'VEHICLE_LOAD', p_load, p_user);
  end loop;
end $$;

create function approve_return(p_return uuid, p_user uuid, p_approve boolean, p_reason text default null) returns numeric language plpgsql security definer set search_path = public, pg_temp as $$
declare r returns%rowtype; total numeric; acct uuid;
begin
  perform require_admin(p_user);
  select * into r from returns where id = p_return for update;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
  if r.status <> 'REQUESTED' then raise exception 'return already decided' using errcode = '55000'; end if;
  update returns set status = case when p_approve then 'APPROVED' else 'REJECTED' end, reviewed_by = p_user, reviewed_at = now(),
         reason = coalesce(p_reason, reason) where id = p_return;
  if not p_approve then return 0; end if;
  select coalesce(sum(approved_value), 0) into total from return_items where return_id = p_return;
  if total <= 0 then raise exception 'approve at least one return line with a value first' using errcode = '23514'; end if;
  insert into wallet_accounts (customer_id) values (r.customer_id) on conflict (customer_id) do nothing;
  select id into acct from wallet_accounts where customer_id = r.customer_id;
  insert into wallet_transactions (wallet_account_id, transaction_type, amount, reference_type, reference_id, idempotency_key, created_by)
  values (acct, 'RETURN_CREDIT', total, 'RETURN', p_return, 'return:' || p_return, p_user);   -- unique key: one credit per return, ever
  return total;
end $$;

-- audit trail (before/after, never passwords) ----------------------------------------------------------------------------------
create function audit_row_change() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare b jsonb; a jsonb; eid text;
begin
  b := case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) - 'password_hash' end;
  a := case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) - 'password_hash' end;
  eid := coalesce(a ->> 'id', b ->> 'id');
  insert into audit_logs (actor_user_id, action, entity_type, entity_id, before_data, after_data, request_id, ip_address)
  values (app_user_id(), tg_table_name || '.' || lower(tg_op), tg_table_name,
          case when eid ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then eid::uuid end, b, a,
          nullif(current_setting('app.request_id', true), ''), nullif(current_setting('app.client_ip', true), '')::inet);
  return null;
end $$;
do $$ declare t text; begin
  foreach t in array array['agency_profile','products','product_prices','hsn_tax_codes','app_settings','stock_inwards','payments','returns','wallet_payout_requests','vehicle_loads','invoices'] loop
    execute format('create trigger trg_audit after insert or update or delete on %I for each row execute function audit_row_change()', t);
  end loop;
end $$;
create trigger trg_audit_ins after insert or delete on users for each row execute function audit_row_change();
create trigger trg_audit_upd after update on users for each row
  when (old.role is distinct from new.role or old.status is distinct from new.status or old.phone is distinct from new.phone
        or old.email is distinct from new.email or old.full_name is distinct from new.full_name or old.password_hash is distinct from new.password_hash)
  execute function audit_row_change();
create trigger trg_audit_ins after insert or delete on customers for each row execute function audit_row_change();
create trigger trg_audit_upd after update on customers for each row
  when (old.credit_limit is distinct from new.credit_limit or old.status is distinct from new.status or old.route_id is distinct from new.route_id)
  execute function audit_row_change();
