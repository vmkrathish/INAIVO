-- X1 (PROPOSED, NOT APPLIED TO PRODUCTION): line sales. A salesman sells the EXTRA stock on his vehicle, on the spot, with his own bill series (LS-YYMM-00001).
-- A line sale is a bill (invoice) with NO order, so it never enters order approval; the server keeps it out of dispatches. Office bill goods are never part of the
-- vehicle's ledger, so they cannot be sold here. Run: psql -v ON_ERROR_STOP=1 -1 -f X1_line_sales.up.sql

create sequence if not exists seq_line_sale;

create table if not exists line_sales (
  id uuid primary key default gen_random_uuid(),
  sale_number text not null unique,
  invoice_id uuid not null unique references invoices(id),
  customer_id uuid not null references customers(id),
  salesman_id uuid not null references users(id),
  vehicle_id uuid not null references vehicles(id),
  stock_location_id uuid not null references stock_locations(id),
  cash_customer boolean not null default false,
  buyer_name text,
  buyer_mobile text,
  total numeric(14,2) not null check (total >= 0),
  paid numeric(14,2) not null default 0 check (paid >= 0),
  payment_method text check (payment_method is null or payment_method in ('CASH','UPI')),
  payment_id uuid,                                  -- no foreign key: the owner's reset can clear payments on their own
  client_key text not null,
  created_at timestamptz not null default now(),
  cancelled_at timestamptz,
  cancelled_by uuid references users(id),
  cancel_reason text,
  unique (salesman_id, client_key)
);
create index if not exists ix_line_sales_customer on line_sales (customer_id);
create index if not exists ix_line_sales_location on line_sales (stock_location_id);
create index if not exists ix_line_sales_day on line_sales (created_at desc);
create index if not exists ix_line_sales_vehicle on line_sales (vehicle_id, created_at desc);
alter table line_sales enable row level security;
revoke all on line_sales from public;
grant select on line_sales to inaivo_app;
drop policy if exists line_sales_read on line_sales;
create policy line_sales_read on line_sales for select to inaivo_app using (app_is_staff() or salesman_id = app_user_id());

-- The single placeholder shop that walk-in buyers are billed to. It has a user row only because every shop needs one; that user can never sign in.
create or replace function line_sale_cash_customer() returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare cid uuid; uid uuid;
begin
  select c.id into cid from customers c join users u on u.id = c.user_id where u.phone = '0000000000';
  if found then return cid; end if;
  perform pg_advisory_xact_lock(hashtextextended('line_sale_cash_customer', 0));
  select c.id into cid from customers c join users u on u.id = c.user_id where u.phone = '0000000000';
  if found then return cid; end if;
  insert into users (full_name, phone, password_hash, role, status) values ('Cash customer', '0000000000', '!', 'CUSTOMER', 'INACTIVE') returning id into uid;
  insert into customers (user_id, shop_name, owner_name, address, city, postal_code, phone, status)
  values (uid, 'Cash customer', 'Walk-in', '-', '-', '000000', '0000000000', 'INACTIVE') returning id into cid;
  return cid;
end $$;

-- The stock place of one of the signed-in salesman's own active vehicles.
create or replace function line_sale_location(p_vehicle uuid) returns uuid language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare loc uuid;
begin
  if app_user_id() is null or app_role() is distinct from 'SALESMAN' then raise exception 'only a salesman makes a line sale' using errcode = '42501'; end if;
  select sl.id into loc from stock_locations sl join vehicles v on v.id = sl.vehicle_id
   where v.id = p_vehicle and v.active and sl.active and sl.location_type = 'VEHICLE' and app_salesman_has_location(sl.id);
  if loc is null then raise exception 'that vehicle is not assigned to you' using errcode = '42501'; end if;
  return loc;
end $$;

-- What the salesman needs to make a bill: his sellable extra stock (with the approved case price) and every active shop.
create or replace function line_sale_setup(p_vehicle uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare loc uuid := line_sale_location(p_vehicle);
begin
  return jsonb_build_object(
    'products', coalesce((select jsonb_agg(x order by lower(x ->> 'name')) from (
        select jsonb_build_object('productId', p.id, 'name', p.name, 'code', p.product_code, 'piecesPerCase', o.piece_quantity,
                                  'available', b.quantity_pieces - inv_reserved(p.id, loc),
                                  'casePrice', (select pp.full_case_price from product_prices pp where pp.product_id = p.id and pp.approval_status = 'APPROVED'
                                                 and pp.effective_from <= now() and (pp.effective_to is null or pp.effective_to > now()) order by pp.effective_from desc limit 1)) as x
          from stock_balances b join products p on p.id = b.product_id
          join product_packaging_options o on o.product_id = p.id and o.unit_code = 'CASE' and o.active
         where b.stock_location_id = loc and b.quantity_pieces - inv_reserved(p.id, loc) > 0) q), '[]'::jsonb),
    'shops', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'shopName', c.shop_name, 'ownerName', c.owner_name, 'city', c.city, 'phone', c.phone,
                                  'discountType', c.discount_type, 'discountValue', c.discount_value, 'outstanding', invoice_customer_outstanding(c.id, null)) order by lower(c.shop_name))
          from customers c where c.status = 'ACTIVE'), '[]'::jsonb));
end $$;

-- One place works out money, for the preview and for the real bill: approved case price, the shop's saved discount, whole-rupee total (same rules as invoice_write_lines).
-- p_lines: [{"productId": uuid, "pieces": n}]
create or replace function line_sale_price(p_vehicle uuid, p_customer uuid, p_lines jsonb) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare loc uuid := line_sale_location(p_vehicle); l record; pr products%rowtype; o record; rate numeric; amt numeric; sub numeric := 0; disc numeric := 0; dt text; dv numeric; have bigint; acc jsonb := '[]'::jsonb;
begin
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'add at least one product' using errcode = '22023'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'a bill can have at most 200 products' using errcode = '22023'; end if;
  if p_customer is not null and not exists (select 1 from customers where id = p_customer and status = 'ACTIVE') then raise exception 'that shop is not available' using errcode = '22023'; end if;
  for l in select (x ->> 'productId')::uuid as pid, sum((x ->> 'pieces')::bigint)::bigint as pcs, bool_or(coalesce((x ->> 'pieces')::bigint, 0) < 1) as bad
             from jsonb_array_elements(p_lines) x group by 1 order by 1 loop
    if l.pid is null or l.pcs is null or l.bad then raise exception 'every product needs a quantity' using errcode = '22023'; end if;
    select * into pr from products where id = l.pid;
    if not found or pr.status::text <> 'APPROVED' then raise exception 'one of the products is not available' using errcode = '22023'; end if;
    select id, piece_quantity into o from product_packaging_options where product_id = l.pid and unit_code = 'CASE' and active;
    if not found then raise exception '% has no case size, so it cannot be billed', pr.name using errcode = '55000'; end if;
    select full_case_price into rate from product_prices where product_id = l.pid and approval_status = 'APPROVED' and effective_from <= now()
      and (effective_to is null or effective_to > now()) order by effective_from desc limit 1;
    if rate is null then raise exception '% has no approved price yet, so it cannot be sold', pr.name using errcode = '55000'; end if;
    have := coalesce((select quantity_pieces from stock_balances where stock_location_id = loc and product_id = l.pid), 0) - inv_reserved(l.pid, loc);
    if l.pcs > have then raise exception 'not enough % on your vehicle: % pieces available', pr.name, greatest(have, 0) using errcode = '55000'; end if;
    amt := (l.pcs / o.piece_quantity) * rate + least((l.pcs % o.piece_quantity) * round(rate / o.piece_quantity, 2), rate);
    sub := sub + amt;
    acc := acc || jsonb_build_array(jsonb_build_object('productId', l.pid, 'name', pr.name, 'pieces', l.pcs, 'piecesPerCase', o.piece_quantity, 'packagingOptionId', o.id, 'casePrice', rate, 'amount', amt));
  end loop;
  if p_customer is not null then
    select discount_type, discount_value into dt, dv from customers where id = p_customer;
    if dt = 'PERCENT' and coalesce(dv, 0) > 0 then dv := least(dv, 100); disc := round(sub * dv / 100, 2);
    elsif dt = 'FIXED' and coalesce(dv, 0) > 0 then dv := least(dv, sub); disc := dv;
    else dt := null; dv := null; end if;
  end if;
  return jsonb_build_object('lines', acc, 'subtotal', sub, 'discountType', dt, 'discountValue', dv, 'discount', disc, 'total', round(sub - disc, 0));
end $$;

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
  if paid < 0 or paid <> round(paid, 2) or paid > total then raise exception 'the amount received must be between 0 and the bill total' using errcode = '22023'; end if;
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
  num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMM') || '-' || lpad(nextval('seq_line_sale')::text, 5, '0');
  update invoices set invoice_number = num, status = 'ISSUED', invoice_date = now(), issued_at = now(), issued_by = actor, updated_at = clock_timestamp(), updated_by = actor where id = inv;

  insert into line_sales (id, sale_number, invoice_id, customer_id, salesman_id, vehicle_id, stock_location_id, cash_customer, buyer_name, buyer_mobile, total, paid, payment_method, client_key)
  values (sid, num, inv, cust, actor, p_vehicle, loc, cash, case when cash then buyer end, case when cash then mobile end, total, paid, case when paid > 0 then p_method end, k);
  for e in select (x ->> 'productId')::uuid as pid, (x ->> 'pieces')::bigint as pcs from jsonb_array_elements(q -> 'lines') x order by 1 loop
    perform inv_post(e.pid, loc, 'SALE_OUT', -e.pcs, 'LINE_SALE', sid, null, actor, null);                -- refuses when the vehicle holds less than the sale
  end loop;

  if paid > 0 then
    select v2.grand_total - s.paid_total into due from invoice_versions v2 join v_invoice_payment_summary s on s.invoice_id = v2.invoice_id where v2.id = v;
    if paid > due then raise exception 'this shop already has advance money on account; only % is left to pay on this bill', due using errcode = '55000'; end if;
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

-- The salesman takes back a wrong bill the same day: stock returns to his vehicle, the unverified money entry is rejected, the bill stays on record as cancelled.
create or replace function line_sale_cancel(p_sale uuid, p_reason text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); s line_sales%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), ''); i record;
begin
  if actor is null or app_role() is distinct from 'SALESMAN' then raise exception 'only the salesman who made the bill can cancel it' using errcode = '42501'; end if;
  select * into s from line_sales where id = p_sale and salesman_id = actor for update;
  if not found then raise exception 'bill not found' using errcode = 'P0002'; end if;
  if s.cancelled_at is not null then return; end if;
  if why is null or length(why) < 3 then raise exception 'write the reason for cancelling' using errcode = '22023'; end if;
  if (s.created_at at time zone 'Asia/Kolkata')::date <> (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'a bill can be cancelled only on the day it was made; ask the office' using errcode = '55000'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || s.customer_id::text, 0));
  if exists (select 1 from payments p where p.id = s.payment_id and p.status = 'CONFIRMED') then
    raise exception 'the office has already verified the money for this bill; ask the office' using errcode = '55000'; end if;
  if exists (select 1 from payments p where p.context_invoice_id = s.invoice_id and p.id is distinct from s.payment_id and p.status in ('PENDING','CONFIRMED')) then
    raise exception 'another payment is recorded against this bill; ask the office' using errcode = '55000'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set status = 'REJECTED', rejected_by = actor, rejected_at = now(), review_note = 'Line sale cancelled: ' || why where id = s.payment_id and status = 'PENDING';
  if found then perform payment_event(s.payment_id, 'REJECTED', actor, why); end if;
  update invoices set status = 'CANCELLED', cancelled_at = now(), cancelled_by = actor, cancel_reason = why, updated_at = clock_timestamp(), updated_by = actor where id = s.invoice_id;
  update invoice_share_links set revoked_at = now(), revoked_by = actor where invoice_id = s.invoice_id and revoked_at is null;
  for i in select product_id, sum(quantity_pieces)::bigint as q from invoice_items it join invoices x on x.current_version_id = it.invoice_version_id where x.id = s.invoice_id group by product_id order by product_id loop
    perform inv_post(i.product_id, s.stock_location_id, 'SALE_OUT', i.q, 'LINE_SALE_CANCEL', s.id, null, actor, why);
  end loop;
  update line_sales set cancelled_at = now(), cancelled_by = actor, cancel_reason = why where id = s.id;
end $$;

-- One row of the list / the head of a bill.
create or replace function line_sale_head(s line_sales) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('id', s.id, 'saleNumber', s.sale_number, 'createdAt', s.created_at, 'cashCustomer', s.cash_customer,
    'shopName', c.shop_name, 'buyerName', s.buyer_name, 'buyerMobile', s.buyer_mobile, 'total', s.total, 'paid', s.paid, 'credit', s.total - s.paid, 'method', s.payment_method,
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
        'credit', coalesce(sum(total - paid) filter (where cancelled_at is null), 0)) from s)) into res;
  return res;
end $$;

create or replace function line_sale_get(p_sale uuid) returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare s line_sales%rowtype; res jsonb;
begin
  if app_user_id() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into s from line_sales where id = p_sale and (app_is_staff() or salesman_id = app_user_id());
  if not found then raise exception 'bill not found' using errcode = 'P0002'; end if;
  select line_sale_head(s) || jsonb_build_object('subtotal', v.subtotal, 'discount', v.discount_total, 'discountType', v.discount_type, 'discountValue', v.discount_value, 'roundOff', v.round_off,
      'agency', v.snapshot -> 'agency', 'buyer', v.snapshot -> 'buyer',
      'items', (select jsonb_agg(jsonb_build_object('name', i.product_name_snapshot, 'pieces', i.quantity_pieces, 'piecesPerCase', i.pieces_per_case, 'casePrice', i.rate_per_case, 'amount', i.line_total) order by i.line_no)
                  from invoice_items i where i.invoice_version_id = v.id))
    into res from invoices x join invoice_versions v on v.id = x.current_version_id where x.id = s.invoice_id;
  return res;
end $$;

-- Money received on a bill, for the salesman who delivers it. A salesman may read only the payments he took himself, so money taken by the office or
-- by another salesman showed as not paid on his screen. Totals only: no payment rows, and only for staff or the assigned salesman.
create or replace function delivery_bill_money(p_invoice uuid) returns table (paid_total numeric, pending_total numeric)
language sql stable security definer set search_path = public, pg_temp as $$
  select s.paid_total, s.pending_on_invoice from v_invoice_payment_summary s
  where s.invoice_id = p_invoice
    and (app_is_staff() or exists (select 1 from deliveries d where d.invoice_id = p_invoice and d.assigned_salesman_id = app_user_id()));
$$;
revoke all on function delivery_bill_money(uuid) from public;
grant execute on function delivery_bill_money(uuid) to inaivo_app;

revoke all on function line_sale_cash_customer(), line_sale_location(uuid), line_sale_setup(uuid), line_sale_price(uuid, uuid, jsonb), line_sale_post(text, uuid, uuid, text, text, jsonb, numeric, text, text, numeric),
  line_sale_cancel(uuid, text), line_sale_head(line_sales), line_sale_day(date, uuid), line_sale_get(uuid) from public;
grant execute on function line_sale_setup(uuid), line_sale_price(uuid, uuid, jsonb), line_sale_post(text, uuid, uuid, text, text, jsonb, numeric, text, text, numeric),
  line_sale_cancel(uuid, text), line_sale_day(date, uuid), line_sale_get(uuid) to inaivo_app;
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'line\_sale\_%' or p.proname = 'delivery_bill_money') loop
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on line_sales from anon; revoke all on sequence seq_line_sale from anon; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then revoke all on line_sales from authenticated; revoke all on sequence seq_line_sale from authenticated; end if;
end $acl$;

-- The owner's data reset must clear line sales together with the bills they point at.
do $reset$
declare f record; d text; patched text;
begin
  for f in select p.oid from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosrc like '%''p1_invoice_permit'',''invoices''%' loop
    d := pg_get_functiondef(f.oid);
    if d like '%''line_sales''%' then continue; end if;
    patched := replace(d, '''p1_invoice_permit'',''invoices''', '''p1_invoice_permit'',''line_sales'',''invoices''');
    execute patched;
  end loop;
end $reset$;
