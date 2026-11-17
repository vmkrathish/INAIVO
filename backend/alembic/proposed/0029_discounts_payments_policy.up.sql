-- 0029 invoice discounts, complementary authorisation, customer discount policy, payment overflow to older unpaid invoices. Additive and reversible.
--  * invoice_versions: discount_type (FIXED | PERCENT) / discount_value / discount_reason / discount_source (INVOICE | CUSTOMER_POLICY) / discount_applied_by / discount_applied_at.
--    discount_total (existing) is the rupee amount actually taken off. A discount lives on the invoice itself: a customer policy is only COPIED onto a new draft, so it can never override a negotiated one.
--  * invoice_items.discount holds the line's share of the discount; GST is worked out on the discounted (taxable) amount.
--  * invoice_items.authorised_by / authorised_at: who approved a complementary line, and when.
--  * customers.discount_type / discount_value: optional standing policy for a shop.
--  * payments.context_invoice_id: the invoice a payment was taken on. A payment first settles that invoice; any excess settles the customer's older unpaid invoices, oldest first.
alter table invoice_versions add column if not exists discount_type text check (discount_type is null or discount_type in ('FIXED','PERCENT'));
alter table invoice_versions add column if not exists discount_value numeric(14,2) check (discount_value is null or discount_value >= 0);
alter table invoice_versions add column if not exists discount_reason text;
alter table invoice_versions add column if not exists discount_source text check (discount_source is null or discount_source in ('INVOICE','CUSTOMER_POLICY'));
alter table invoice_versions add column if not exists discount_applied_by uuid references users (id);
alter table invoice_versions add column if not exists discount_applied_at timestamptz;
alter table invoice_items add column if not exists authorised_by uuid references users (id);
alter table invoice_items add column if not exists authorised_at timestamptz;
alter table customers add column if not exists discount_type text check (discount_type is null or discount_type in ('FIXED','PERCENT'));
alter table customers add column if not exists discount_value numeric(14,2) check (discount_value is null or discount_value >= 0);
alter table payments add column if not exists context_invoice_id uuid references invoices (id);
create index if not exists ix_payments_context_invoice_id on payments (context_invoice_id);

create or replace function invoice_write_lines(p_invoice uuid, p_lines jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; vr invoice_versions%rowtype; v uuid; e jsonb; n int := 0; pid uuid; pr products%rowtype; oi order_items%rowtype; oid uuid;
  pcs bigint; rate numeric; ltype text; ppc int; amt numeric; r hsn_tax_codes%rowtype; intra boolean; cg numeric; sg numeric; ig numeric; trate numeric; seen uuid[] := '{}';
  cs bigint; lo bigint; prate numeric; pmrp numeric; sub numeric; disc numeric := 0; left_disc numeric; share numeric; taxable numeric; it record; idx int := 0; cnt int;
  tc numeric; ts numeric; ti numeric; pre numeric; grand numeric; bal numeric; auth_by uuid; auth_at timestamptz; acc jsonb := '[]'::jsonb; all_disc numeric;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' or inv.issued_at is not null then raise exception 'only a draft invoice can be edited' using errcode = '55000'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'an invoice needs at least one line' using errcode = '22023'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'an invoice can have at most 200 lines' using errcode = '22023'; end if;
  select * into ap from agency_profile limit 1; select * into cu from customers where id = inv.customer_id; v := inv.current_version_id;
  select * into vr from invoice_versions where id = v;
  intra := btrim(coalesce(cu.state, '')) <> '' and lower(btrim(cu.state)) = lower(btrim(coalesce(ap.state, '')));
  delete from invoice_items where invoice_version_id = v;
  for e in select * from jsonb_array_elements(p_lines) loop
    n := n + 1;
    pid := nullif(e->>'product_id', '')::uuid; oid := nullif(e->>'order_item_id', '')::uuid;
    pcs := (e->>'quantity_pieces')::bigint; ltype := coalesce(e->>'line_type', 'ORDERED');
    if pid is null or pcs is null or pcs < 1 then raise exception 'line %: product and a positive quantity are required', n using errcode = '22023'; end if;
    if ltype not in ('ORDERED','COMPLEMENTARY') then raise exception 'line %: unknown line type', n using errcode = '22023'; end if;
    rate := case when ltype = 'COMPLEMENTARY' then 0 else (e->>'rate_per_case')::numeric end;
    if rate is null or rate < 0 or rate <> round(rate, 2) then raise exception 'line %: the rate per case must be a non-negative amount with at most 2 decimals', n using errcode = '22023'; end if;
    select * into pr from products where id = pid;
    if not found then raise exception 'line %: product not found', n using errcode = 'P0002'; end if;
    select piece_quantity into ppc from product_packaging_options where product_id = pid and unit_code = 'CASE' and active;
    if ppc is null then raise exception 'line %: % has no case size, so it cannot be invoiced per case', n, pr.name using errcode = '55000'; end if;
    if inv.order_id is not null and ltype = 'ORDERED' then
      if oid is null then raise exception 'line %: lines of an order invoice must come from the order (add complementary lines separately)', n using errcode = '55000'; end if;
      select * into oi from order_items where id = oid and order_id = inv.order_id and product_id = pid;
      if not found then raise exception 'line %: not an item of this order', n using errcode = '55000'; end if;
      if oid = any (seen) then raise exception 'line %: an order item can appear once', n using errcode = '55000'; end if;
      seen := seen || oid;
      if pcs > oi.quantity_pieces then raise exception 'line %: more than the % pieces ordered', n, oi.quantity_pieces using errcode = '55000'; end if;
    elsif oid is not null and ltype = 'COMPLEMENTARY' then oid := null;
    elsif inv.order_id is null and oid is not null then raise exception 'line %: this invoice is not linked to an order', n using errcode = '55000'; end if;
    cs := pcs / ppc; lo := pcs % ppc;
    prate := round(rate / ppc, 2);
    amt := cs * rate + least(lo * prate, rate);
    select piece_mrp into pmrp from product_prices where product_id = pid and approval_status = 'APPROVED' and effective_from <= now()
      and (effective_to is null or effective_to > now()) order by effective_from desc limit 1;
    auth_by := null; auth_at := null;
    if ltype = 'COMPLEMENTARY' then auth_by := nullif(e->>'authorised_by', '')::uuid; auth_at := coalesce(nullif(e->>'authorised_at', '')::timestamptz, now()); end if;
    acc := acc || jsonb_build_array(jsonb_build_object('pid', pid, 'name', pr.name, 'hsn', pr.hsn_code, 'pcs', pcs, 'rate', rate, 'ppc', ppc, 'amt', amt, 'n', n, 'code', pr.product_code,
              'pack', nullif(e->>'packaging_option_id', ''), 'ltype', ltype, 'oid', oid, 'pmrp', pmrp, 'prate', case when ltype = 'COMPLEMENTARY' then 0 else prate end, 'aby', auth_by, 'aat', auth_at));
  end loop;
  select sum((x->>'amt')::numeric), count(*) into sub, cnt from jsonb_array_elements(acc) x;
  -- the invoice's own discount (FIXED rupees or PERCENT of the subtotal); validated here as well as at the API, so no path can store a bad one
  if vr.discount_type = 'FIXED' then
    disc := coalesce(vr.discount_value, 0);
    if disc > sub then raise exception 'the discount (%) is more than the bill amount (%)', disc, sub using errcode = '22023'; end if;
  elsif vr.discount_type = 'PERCENT' then
    if coalesce(vr.discount_value, 0) > 100 then raise exception 'a percentage discount cannot be more than 100' using errcode = '22023'; end if;
    disc := round(sub * coalesce(vr.discount_value, 0) / 100, 2);
  end if;
  -- share the discount across the lines in proportion to their amounts (last line takes the remainder), then work out GST on what is left of each line.
  -- Lines are written once (invoice_items rows are never updated), so everything is worked out before the insert.
  all_disc := disc; left_disc := disc; tc := 0; ts := 0; ti := 0; disc := 0;
  for it in select x as j from jsonb_array_elements(acc) x loop
    idx := idx + 1; amt := (it.j->>'amt')::numeric;
    share := case when sub = 0 then 0 when idx = cnt then left_disc else round(all_disc * amt / sub, 2) end;
    share := greatest(least(share, amt), 0); left_disc := left_disc - share; disc := disc + share;
    taxable := amt - share; trate := 0; cg := 0; sg := 0; ig := 0;
    if ap.tax_enabled and taxable > 0 then
      select * into r from hsn_tax_codes where hsn_code = it.j->>'hsn' and active;
      if found then
        trate := r.tax_rate;
        if intra then cg := round(taxable * r.cgst_rate / 100, 2); sg := round(taxable * r.sgst_rate / 100, 2); else ig := round(taxable * r.igst_rate / 100, 2); end if;
      end if;
    end if;
    insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, hsn_code_snapshot, quantity_pieces, unit_price, discount, tax_rate, cgst_amount, sgst_amount, igst_amount,
                               line_total, line_no, product_code_snapshot, packaging_option_id, pieces_per_case, rate_per_case, line_type, order_item_id, piece_mrp, piece_rate, authorised_by, authorised_at)
    values (v, (it.j->>'pid')::uuid, it.j->>'name', it.j->>'hsn', (it.j->>'pcs')::bigint, round((it.j->>'rate')::numeric / (it.j->>'ppc')::int, 4), share, trate, cg, sg, ig, amt, (it.j->>'n')::int,
            it.j->>'code', nullif(it.j->>'pack', '')::uuid, (it.j->>'ppc')::int, (it.j->>'rate')::numeric, it.j->>'ltype', nullif(it.j->>'oid', '')::uuid, nullif(it.j->>'pmrp', '')::numeric,
            (it.j->>'prate')::numeric, nullif(it.j->>'aby', '')::uuid, nullif(it.j->>'aat', '')::timestamptz);
    tc := tc + cg; ts := ts + sg; ti := ti + ig;
  end loop;
  pre := sub - disc + tc + ts + ti; grand := round(pre, 0);
  bal := invoice_customer_outstanding(inv.customer_id, p_invoice);
  update invoice_versions set subtotal = sub, discount_total = disc, cgst_total = tc, sgst_total = ts, igst_total = ti, wallet_adjustment = 0, round_off = grand - pre, grand_total = grand,
         balance_payable = bal, amount_payable = grand + bal, credit_available = greatest(coalesce(cu.credit_limit, 0) - (grand + bal), 0) where id = v;
end $$;

-- Change a draft's discount. p_type NULL / 'NONE' clears it (an explicit "no discount" that a customer policy will not undo). Admin / office staff only (checked by the API as well).
create or replace function invoice_set_discount(p_invoice uuid, p_type text, p_value numeric, p_reason text, p_source text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; lines jsonb; t text := nullif(upper(btrim(coalesce(p_type, ''))), 'NONE'); val numeric := coalesce(p_value, 0);
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' or inv.issued_at is not null then raise exception 'only a draft invoice can have its discount changed' using errcode = '55000'; end if;
  if t = '' then t := null; end if;
  if t is not null and t not in ('FIXED','PERCENT') then raise exception 'the discount type must be FIXED or PERCENT' using errcode = '22023'; end if;
  if val < 0 or val <> round(val, 2) then raise exception 'the discount must be a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  if t = 'PERCENT' and val > 100 then raise exception 'a percentage discount cannot be more than 100' using errcode = '22023'; end if;
  if t is not null and val = 0 then t := null; end if;
  update invoice_versions set discount_type = t, discount_value = case when t is null then null else val end, discount_reason = nullif(btrim(coalesce(p_reason, '')), ''),
         discount_source = coalesce(nullif(p_source, ''), 'INVOICE'), discount_applied_by = actor, discount_applied_at = clock_timestamp() where id = inv.current_version_id;
  select jsonb_agg(jsonb_build_object('product_id', product_id, 'packaging_option_id', packaging_option_id, 'quantity_pieces', quantity_pieces, 'rate_per_case', rate_per_case,
           'line_type', line_type, 'order_item_id', order_item_id, 'authorised_by', authorised_by, 'authorised_at', authorised_at) order by line_no)
    into lines from invoice_items where invoice_version_id = inv.current_version_id;
  if lines is not null then perform invoice_write_lines(p_invoice, lines); end if;
  update invoices set updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
end $$;

revoke all on function invoice_set_discount(uuid, text, numeric, text, text) from public;
grant execute on function invoice_set_discount(uuid, text, numeric, text, text) to inaivo_app;

-- invoice_issue_draft re-writes the lines from the stored items: carry the complementary authorisation through that round trip. Patched in place from its live definition.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_issue_draft(uuid)'::regprocedure);
  if position('authorised_by' in d) = 0 then
    d := replace(d, '''line_type'', line_type, ''order_item_id'', order_item_id)', '''line_type'', line_type, ''order_item_id'', order_item_id, ''authorised_by'', authorised_by, ''authorised_at'', authorised_at)');
    if position('authorised_by' in d) = 0 then raise exception 'invoice_issue_draft has an unexpected shape; 0029 not applied'; end if;
    execute d;
  end if;
end $mig$;

-- A payment settles the invoice it was taken on first; whatever is left over settles the customer's older unpaid invoices, oldest first. One payment row, one allocation per invoice touched.
create or replace function invoice_record_payment(p_invoice uuid, p_amount numeric, p_method text, p_reference text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; pay uuid; owed numeric; rem numeric; r record; take numeric;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') or inv.issued_at is null then raise exception 'payments can only be recorded against an issued invoice' using errcode = '55000'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'enter a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  perform 1 from invoices where customer_id = inv.customer_id and status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') order by issued_at, id for update;   -- serialise payments for one customer
  owed := invoice_customer_outstanding(inv.customer_id, null);
  if p_amount > owed then raise exception 'the payment is more than the % this customer owes', owed using errcode = '55000'; end if;
  insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by, context_invoice_id)
  values (inv.customer_id, next_doc_number('PAYMENT'), p_method::payment_method, p_amount, nullif(btrim(coalesce(p_reference, '')), ''), actor, p_invoice) returning id into pay;
  rem := p_amount;
  for r in select i.id, vv.id as vid, vv.grand_total, coalesce((select sum(a.allocated_amount) from payment_allocations a where a.invoice_id = i.id), 0) as paid
             from invoices i join invoice_versions vv on vv.id = i.current_version_id
            where i.customer_id = inv.customer_id and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED')
            order by (i.id = p_invoice) desc, i.issued_at, i.id loop
    exit when rem <= 0;
    take := least(rem, r.grand_total - r.paid);
    continue when take <= 0;
    insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (pay, r.id, take);
    rem := rem - take;
    update invoice_versions set payment_status = case when r.paid + take >= grand_total then 'PAID' else 'PARTIALLY_PAID' end where id = r.vid;
    update invoices set updated_at = clock_timestamp(), updated_by = actor where id = r.id;
  end loop;
  return pay;
end $$;

-- The shared (public) PDF prints the same discount and payment-received figures. invoice_share_document is patched IN PLACE from its live definition.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_share_document(text)'::regprocedure);
  if position('discount_total' in d) = 0 then
    d := replace(d, '''amount_payable'', v.amount_payable,', '''amount_payable'', v.amount_payable, ''discount_total'', v.discount_total, ''discount_type'', v.discount_type, ''discount_value'', v.discount_value, ''received'', (select coalesce(sum(p.amount), 0) from payments p where p.context_invoice_id = i.id and p.status = ''CONFIRMED''),');
    if position('discount_total' in d) = 0 then raise exception 'invoice_share_document has an unexpected shape; 0029 not applied'; end if;
    execute d;
  end if;
end $mig$;

-- A customer corrects their OWN shop details. The customers table has no customer-level write policy (they must not touch credit limit, route or status), so this narrow function updates
-- only the shop-profile columns of the row that belongs to the signed-in account. A key that is absent from p_changes is left alone; a key sent as null clears that column.
create or replace function customer_update_own_shop(p_changes jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare a uuid := app_user_id(); c customers%rowtype;
begin
  if a is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into c from customers where user_id = a for update;
  if not found then raise exception 'only a customer account has a shop profile' using errcode = '42501'; end if;
  update customers set
    shop_name = case when jsonb_exists(p_changes, 'shop_name') then p_changes->>'shop_name' else shop_name end,
    owner_name = case when jsonb_exists(p_changes, 'owner_name') then p_changes->>'owner_name' else owner_name end,
    address = case when jsonb_exists(p_changes, 'address') then p_changes->>'address' else address end,
    city = case when jsonb_exists(p_changes, 'city') then p_changes->>'city' else city end,
    postal_code = case when jsonb_exists(p_changes, 'postal_code') then p_changes->>'postal_code' else postal_code end,
    state = case when jsonb_exists(p_changes, 'state') then p_changes->>'state' else state end,
    gstin = case when jsonb_exists(p_changes, 'gstin') then p_changes->>'gstin' else gstin end,
    phone = case when jsonb_exists(p_changes, 'phone') then p_changes->>'phone' else phone end,
    latitude = case when jsonb_exists(p_changes, 'latitude') then (p_changes->>'latitude')::numeric else latitude end,
    longitude = case when jsonb_exists(p_changes, 'latitude') then (p_changes->>'longitude')::numeric else longitude end,
    location_updated_at = case when jsonb_exists(p_changes, 'latitude') then (case when p_changes->>'latitude' is null then null else now() end) else location_updated_at end,
    updated_by = a, updated_at = now()
  where id = c.id;
end $$;
revoke all on function customer_update_own_shop(jsonb) from public;
grant execute on function customer_update_own_shop(jsonb) to inaivo_app;
