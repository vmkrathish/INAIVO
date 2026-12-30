-- X5 (PROPOSED): UPI / non-cash is never more than what is still to be paid; cash may be more, and reports show where the extra went.
CREATE OR REPLACE FUNCTION public.payment_record(p_invoice uuid, p_amount numeric, p_method text, p_reference text, p_key text, p_collect boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); inv invoices%rowtype; pay uuid; owed numeric; ex payments%rowtype; k text := nullif(btrim(coalesce(p_key, '')), ''); ref text := nullif(btrim(coalesce(p_reference, '')), ''); cust uuid;
begin
  if actor is null or app_role() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if p_collect then
    if app_role() <> 'SALESMAN' then raise exception 'only a salesman records a collection' using errcode = '42501'; end if;
  elsif not app_is_staff() then raise exception 'only agency staff can record a confirmed payment' using errcode = '42501';
  end if;
  if p_method is null or p_method not in ('CASH','UPI','BANK_TRANSFER','OTHER') then raise exception 'unknown payment method' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'enter a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  select customer_id into cust from invoices where id = p_invoice;
  if cust is null then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || cust::text, 0));          -- one payment action per customer at a time
  if k is not null then
    select * into ex from payments where received_by = actor and idempotency_key = k;
    if found then
      if ex.amount <> p_amount or ex.payment_method::text <> p_method or ex.context_invoice_id is distinct from p_invoice or ex.transaction_reference is distinct from ref then
        raise exception 'this idempotency key was already used for a different payment' using errcode = '55000';
      end if;
      return ex.id;
    end if;
  end if;
  select * into inv from invoices where id = p_invoice for update;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') or inv.issued_at is null then raise exception 'payments can only be recorded against an issued invoice' using errcode = '55000'; end if;
  if p_collect and not app_salesman_has_customer(inv.customer_id) then raise exception 'this customer is not assigned to you' using errcode = '42501'; end if;
  if p_method = 'UPI' and (ref is not null or payment_rule('payments.upi_reference_required', false)) and not payment_reference_ok(p_method, ref) then
    raise exception 'a valid UPI transaction reference is required (6-40 letters, digits or . _ @ / -)' using errcode = '22023';
  end if;
  if p_collect and p_method = 'UPI' and ref is not null and exists (select 1 from payments where lower(transaction_reference) = lower(ref) and status in ('PENDING','CONFIRMED')) then
    raise exception 'this UPI transaction ID is already recorded' using errcode = '55000';
  end if;
  -- UPI and other non-cash money is exact: never more than what is still to be paid. Cash may be more (no change): the extra
  -- clears older bills first and the rest stays in the shop's wallet.
  if p_method <> 'CASH' then
    owed := greatest(invoice_customer_outstanding(inv.customer_id, null)
                     - coalesce((select sum(amount) from payments where customer_id = inv.customer_id and status = 'PENDING'), 0), 0);
    if p_amount > owed then raise exception '% cannot be more than the Rs % still to be paid', case when p_method = 'UPI' then 'UPI' else 'This payment' end, to_char(owed, 'FM9999999990.00') using errcode = '55000'; end if;
  end if;
  perform set_config('app.payment_fn', 'on', true);
  insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by, context_invoice_id, idempotency_key, status, verified_by, verified_at)
  values (inv.customer_id, next_doc_number('PAYMENT'), p_method::payment_method, p_amount, ref, actor, p_invoice, k,
          case when p_collect then 'PENDING' else 'CONFIRMED' end, case when p_collect then null else actor end, case when p_collect then null else now() end) returning id into pay;
  perform payment_event(pay, 'RECORDED', actor, null);
  if p_collect then
    insert into collections (salesman_id, customer_id, payment_id, amount) values (actor, inv.customer_id, pay, p_amount);
  else
    perform payment_allocate(pay, p_invoice, actor);
  end if;
  return pay;
end $function$;

create or replace function line_sale_post(p_key text, p_vehicle uuid, p_customer uuid, p_buyer text, p_mobile text, p_lines jsonb, p_paid numeric, p_method text, p_reference text, p_expected numeric)
returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); loc uuid; k text := nullif(btrim(coalesce(p_key, '')), ''); ex uuid; q jsonb; total numeric; cash boolean := p_customer is null; cust uuid;
  paid numeric := coalesce(p_paid, 0); ref text := nullif(btrim(coalesce(p_reference, '')), ''); buyer text := nullif(btrim(coalesce(p_buyer, '')), ''); mobile text := nullif(btrim(coalesce(p_mobile, '')), '');
  inv uuid; v uuid; num text; sid uuid := gen_random_uuid(); pay uuid; due numeric; ap agency_profile%rowtype; cu customers%rowtype; route_name text; snap jsonb; e record; b text[];
begin
  if actor is null or app_role() is distinct from 'SALESMAN' then raise exception 'only a salesman makes a line sale' using errcode = '42501'; end if;
  if k is null or length(k) > 80 then raise exception 'an idempotency key is required' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('line_sale:' || actor::text, 0));          -- a double tap or a retry waits here and then finds the first bill
  select id into ex from line_sales where salesman_id = actor and client_key = k;
  if found then return ex; end if;
  loc := line_sale_location(p_vehicle);
  if mobile is not null and mobile !~ '^[0-9+]{8,15}$' then raise exception 'enter a valid mobile number' using errcode = '22023'; end if;
  q := line_sale_price(p_vehicle, p_customer, p_lines);
  total := (q ->> 'total')::numeric;
  if p_expected is not null and p_expected <> total then raise exception 'the price or discount changed; check the new total' using errcode = '40001'; end if;
  if paid < 0 or paid <> round(paid, 2) or (paid > total and (cash or p_method is distinct from 'CASH')) then raise exception 'the amount received must be between 0 and the bill total' using errcode = '22023'; end if;
  if cash and paid <> total then raise exception 'a cash customer pays the full amount' using errcode = '22023'; end if;
  if paid > 0 and (p_method is null or p_method not in ('CASH','UPI')) then raise exception 'choose Cash or UPI' using errcode = '22023'; end if;
  if paid > 0 and p_method = 'UPI' and (ref is not null or payment_rule('payments.upi_reference_required', false)) and not payment_reference_ok(p_method, ref) then
    raise exception 'a valid UPI transaction reference is required (6-40 letters, digits or . _ @ / -)' using errcode = '22023'; end if;
  if paid > 0 and p_method = 'UPI' and ref is not null and exists (select 1 from payments where lower(transaction_reference) = lower(ref) and status in ('PENDING','CONFIRMED')) then
    raise exception 'this UPI transaction ID is already recorded' using errcode = '55000'; end if;
  cust := coalesce(p_customer, line_sale_cash_customer());
  perform pg_advisory_xact_lock(hashtextextended('payment:' || cust::text, 0));
  select * into cu from customers where id = cust;

  insert into invoices (customer_id, status, source_type, idempotency_key, vehicle_number, notes, created_by, updated_by)
  select cust, 'DRAFT', 'MANUAL', 'LS:' || k, ve.registration_number, 'Line sale', actor, actor from vehicles ve where ve.id = p_vehicle returning id into inv;
  insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, discount_type, discount_value, discount_source, discount_applied_by, discount_applied_at, created_by)
  values (inv, 1, 0, 0, q ->> 'discountType', (q ->> 'discountValue')::numeric, case when q ->> 'discountType' is not null then 'CUSTOMER_POLICY' end,
          case when q ->> 'discountType' is not null then actor end, case when q ->> 'discountType' is not null then now() end, actor) returning id into v;
  update invoices set current_version_id = v where id = inv;
  perform invoice_write_lines(inv, (select jsonb_agg(jsonb_build_object('product_id', x ->> 'productId', 'packaging_option_id', x ->> 'packagingOptionId', 'quantity_pieces', (x ->> 'pieces')::bigint,
          'rate_per_case', (x ->> 'casePrice')::numeric, 'line_type', 'ORDERED')) from jsonb_array_elements(q -> 'lines') x));
  if (select grand_total from invoice_versions where id = v) <> total then raise exception 'the bill total could not be confirmed; please try again' using errcode = '55000'; end if;
  b := invoice_blockers(inv);
  if coalesce(array_length(b, 1), 0) > 0 then raise exception 'This bill cannot be issued yet: %', array_to_string(b, '; ') using errcode = '55000'; end if;

  select * into ap from agency_profile limit 1;
  select r.route_name into route_name from routes r where r.id = cu.route_id;
  snap := jsonb_build_object(
    'agency', jsonb_build_object('legal_name', ap.legal_name, 'display_name', ap.display_name, 'address_line1', ap.address_line1, 'address_line2', ap.address_line2, 'locality', ap.locality,
       'city', ap.city, 'district', ap.district, 'state', ap.state, 'postal_code', ap.postal_code, 'phone', ap.phone, 'email', ap.email, 'gstin', ap.gstin, 'fssai_number', ap.fssai_number,
       'upi_id', ap.upi_id, 'upi_payee_name', to_jsonb(ap) -> 'upi_payee_name', 'owner_name', ap.owner_name, 'invoice_footer', ap.invoice_footer, 'invoice_declaration', ap.invoice_declaration, 'logo_file_id', ap.logo_file_id,
       'bank_name', ap.bank_name, 'bank_account_number', ap.bank_account_number, 'bank_ifsc', ap.bank_ifsc),
    'buyer', case when cash then jsonb_build_object('shop_name', 'Cash customer', 'owner_name', buyer, 'phone', mobile)
             else jsonb_build_object('shop_name', cu.shop_name, 'owner_name', cu.owner_name, 'customer_code', cu.customer_code, 'phone', cu.phone, 'address', cu.address, 'city', cu.city,
                  'postal_code', cu.postal_code, 'gstin', cu.gstin, 'state', cu.state, 'route', route_name) end,
    'vehicle_number', (select vehicle_number from invoices where id = inv), 'notes', 'Line sale');
  update invoice_versions set snapshot = snap where id = v;
  num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-' || lpad(nextval('seq_line_sale')::text, 5, '0');
  update invoices set invoice_number = num, status = 'ISSUED', invoice_date = now(), issued_at = now(), issued_by = actor, updated_at = clock_timestamp(), updated_by = actor where id = inv;

  insert into line_sales (id, sale_number, invoice_id, customer_id, salesman_id, vehicle_id, stock_location_id, cash_customer, buyer_name, buyer_mobile, total, paid, payment_method, client_key)
  values (sid, num, inv, cust, actor, p_vehicle, loc, cash, case when cash then buyer end, case when cash then mobile end, total, paid, case when paid > 0 then p_method end, k);
  for e in select (x ->> 'productId')::uuid as pid, (x ->> 'pieces')::bigint as pcs from jsonb_array_elements(q -> 'lines') x order by 1 loop
    perform inv_post(e.pid, loc, 'SALE_OUT', -e.pcs, 'LINE_SALE', sid, null, actor, null);                -- refuses when the vehicle holds less than the sale
  end loop;

  if paid > 0 then
    select v2.grand_total - s.paid_total into due from invoice_versions v2 join v_invoice_payment_summary s on s.invoice_id = v2.invoice_id where v2.id = v;
    if paid > due and p_method <> 'CASH' then raise exception 'this shop already has advance money on account; only % is left to pay on this bill', due using errcode = '55000'; end if;
    perform set_config('app.payment_fn', 'on', true);
    insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by, context_invoice_id, idempotency_key, status)
    values (cust, next_doc_number('PAYMENT'), p_method::payment_method, paid, ref, actor, inv, 'ls:' || k, 'PENDING') returning id into pay;
    perform payment_event(pay, 'RECORDED', actor, null);
    insert into collections (salesman_id, customer_id, payment_id, amount) values (actor, cust, pay, paid);
    perform payment_submit(pay);                                                                          -- same office verification as every collection
    update line_sales set payment_id = pay where id = sid;
  end if;
  return sid;
end $$;

create or replace function line_sale_head(s line_sales) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('id', s.id, 'saleNumber', s.sale_number, 'createdAt', s.created_at, 'cashCustomer', s.cash_customer,
    'shopName', c.shop_name, 'buyerName', s.buyer_name, 'buyerMobile', s.buyer_mobile, 'total', s.total, 'paid', s.paid, 'credit', greatest(s.total - s.paid, 0), 'extra', greatest(s.paid - s.total, 0), 'method', s.payment_method,
    'paymentStatus', (select p.status from payments p where p.id = s.payment_id), 'cancelled', s.cancelled_at is not null, 'cancelReason', s.cancel_reason,
    'salesmanName', u.full_name, 'vehicleId', s.vehicle_id, 'vehicleName', ve.vehicle_name, 'registrationNumber', ve.registration_number)
  from customers c, users u, vehicles ve where c.id = s.customer_id and u.id = s.salesman_id and ve.id = s.vehicle_id
$$;

create or replace function line_sale_day(p_day date, p_vehicle uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare staff boolean := app_is_staff(); actor uuid := app_user_id(); d date := coalesce(p_day, (now() at time zone 'Asia/Kolkata')::date); res jsonb;
begin
  if actor is null or not (staff or app_role() = 'SALESMAN') then raise exception 'not allowed' using errcode = '42501'; end if;
  with s as (select x.* from line_sales x where (x.created_at at time zone 'Asia/Kolkata')::date = d and (staff or x.salesman_id = actor) and (p_vehicle is null or x.vehicle_id = p_vehicle)),
  it as (select i.product_id, i.product_name_snapshot as name, max(i.pieces_per_case) as per, sum(i.quantity_pieces)::bigint as pieces, sum(i.line_total) as amount
           from s join invoices inv on inv.id = s.invoice_id join invoice_items i on i.invoice_version_id = inv.current_version_id where s.cancelled_at is null group by 1, 2)
  select jsonb_build_object('date', d,
    'sales', coalesce((select jsonb_agg(line_sale_head(x) order by x.created_at desc) from line_sales x where x.id in (select id from s)), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('productId', product_id, 'name', name, 'piecesPerCase', per, 'pieces', pieces, 'amount', amount) order by lower(name)) from it), '[]'::jsonb),
    'totals', (select jsonb_build_object('bills', count(*) filter (where cancelled_at is null), 'cancelled', count(*) filter (where cancelled_at is not null),
        'total', coalesce(sum(total) filter (where cancelled_at is null), 0),
        'cash', coalesce(sum(paid) filter (where cancelled_at is null and payment_method = 'CASH'), 0),
        'upi', coalesce(sum(paid) filter (where cancelled_at is null and payment_method = 'UPI'), 0),
        'credit', coalesce(sum(greatest(total - paid, 0)) filter (where cancelled_at is null), 0)) from s)) into res;
  return res;
end $$;

-- What one payment paid over its own bill: how much cleared older bills and how much stayed in the shop's wallet.
-- While it waits for the office check this is what it will do; after the check it is what it did.
create or replace function payment_extra(p_payment uuid) returns table (older numeric, wallet numeric)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare p payments%rowtype; total_used numeric; other_used numeric; due numeric; others numeric; over_bill numeric;
begin
  select * into p from payments x where x.id = p_payment;
  if not found or p.context_invoice_id is null then return; end if;
  if not app_is_staff() and p.received_by is distinct from app_user_id() then return; end if;
  if p.status = 'CONFIRMED' then
    select coalesce(sum(a.allocated_amount), 0), coalesce(sum(a.allocated_amount) filter (where a.invoice_id <> p.context_invoice_id), 0)
      into total_used, other_used from payment_allocations a join invoices i on i.id = a.invoice_id
     where a.payment_id = p.id and not a.from_credit and i.status <> 'CANCELLED';
    older := other_used; wallet := greatest(p.amount - total_used, 0);
  elsif p.status = 'PENDING' then
    select coalesce(sum(greatest(v.grand_total - s.paid_total, 0)) filter (where i.id = p.context_invoice_id), 0),
           coalesce(sum(greatest(v.grand_total - s.paid_total, 0)) filter (where i.id <> p.context_invoice_id), 0)
      into due, others from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
     where i.customer_id = p.customer_id and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED');
    over_bill := greatest(p.amount - due, 0); older := least(over_bill, others); wallet := over_bill - older;
  else
    return;
  end if;
  return next;
end $$;

revoke all on function payment_extra(uuid) from public;
do $acl$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function payment_extra(uuid) from anon; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then revoke all on function payment_extra(uuid) from authenticated; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then grant execute on function payment_extra(uuid) to inaivo_app; end if;
end $acl$;
