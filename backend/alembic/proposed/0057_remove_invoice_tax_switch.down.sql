-- 0057 down: restore the four functions exactly as production ran them before 0057 (read from the production-equivalent database on 2026-12-10), including the tax branches.
-- Requires agency_profile.tax_enabled to exist: if 0058 was applied, run 0058 down first.
CREATE OR REPLACE FUNCTION public.invoice_blockers(p_invoice uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; b text[] := '{}'; x record;
begin
  select * into inv from invoices where id = p_invoice;
  select * into ap from agency_profile limit 1;
  if not found or ap.invoice_prefix is null or btrim(ap.invoice_prefix) = '' then return array['Set the invoice prefix in the Agency Profile first']; end if;
  if ap.tax_enabled then
    select * into cu from customers where id = inv.customer_id;
    if btrim(coalesce(cu.state, '')) = '' or btrim(coalesce(ap.state, '')) = '' then
      b := array_append(b, 'Tax invoicing is on but the place of supply is unknown: set the state in the Agency Profile and on the customer'); end if;
    for x in select distinct i.hsn_code_snapshot as hsn, i.product_name_snapshot as pname from invoice_items i where i.invoice_version_id = inv.current_version_id and i.line_total > 0 loop
      if x.hsn is null or btrim(x.hsn) = '' then b := array_append(b, 'Product "' || x.pname || '" has no HSN code');
      elsif not exists (select 1 from hsn_tax_codes h where h.hsn_code = x.hsn and h.active) then b := array_append(b, 'HSN code ' || x.hsn || ' has no active GST rule'); end if;
    end loop;
  end if;
  return b;
end $function$;

CREATE OR REPLACE FUNCTION public.invoice_issue(p_order uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare o orders%rowtype; ap record; n bigint; v uuid; inv uuid;
begin
  select * into o from orders where id = p_order;
  select invoice_prefix, tax_enabled into ap from agency_profile limit 1;
  if not found or ap.invoice_prefix is null or btrim(ap.invoice_prefix) = '' then
    raise exception 'invoice setup is incomplete: set the invoice prefix in Agency Profile first' using errcode = '55000'; end if;
  if ap.tax_enabled then
    raise exception 'invoice setup is incomplete: tax invoicing is switched on but no GST/HSN rules are configured, so no invoice can be issued yet' using errcode = '55000'; end if;
  n := nextval('doc_invoice_seq');
  insert into invoices (invoice_number, customer_id, order_id, created_by)
  values (btrim(ap.invoice_prefix) || '-' || to_char(now(), 'YYMM') || '-' || lpad(n::text, 5, '0'), o.customer_id, p_order, p_actor) returning id into inv;
  insert into invoice_versions (invoice_id, version_number, subtotal, discount_total, grand_total, created_by) values (inv, 1, o.subtotal, 0, o.subtotal, p_actor) returning id into v;
  insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total)
  select v, product_id, product_name_snapshot, quantity_pieces, unit_price, line_total from order_items where order_id = p_order;
  update invoices set current_version_id = v where id = inv;
  return inv;
end $function$;

CREATE OR REPLACE FUNCTION public.invoice_issue_draft(p_invoice uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; b text[]; num text; snap jsonb; lines jsonb; route_name text;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' then raise exception 'only a draft can be issued' using errcode = '55000'; end if;
  select jsonb_agg(jsonb_build_object('product_id', product_id, 'packaging_option_id', packaging_option_id, 'quantity_pieces', quantity_pieces, 'rate_per_case', rate_per_case,
           'line_type', line_type, 'order_item_id', order_item_id, 'authorised_by', authorised_by, 'authorised_at', authorised_at) order by line_no)
    into lines from invoice_items where invoice_version_id = inv.current_version_id;
  perform invoice_write_lines(p_invoice, lines);
  b := invoice_blockers(p_invoice);
  if coalesce(array_length(b, 1), 0) > 0 then raise exception 'This invoice cannot be issued yet: %', array_to_string(b, '; ') using errcode = '55000'; end if;
  select * into ap from agency_profile limit 1; select * into cu from customers where id = inv.customer_id;
  select r.route_name into route_name from routes r where r.id = cu.route_id;
  snap := jsonb_build_object(
    'agency', jsonb_build_object('legal_name', ap.legal_name, 'display_name', ap.display_name, 'address_line1', ap.address_line1, 'address_line2', ap.address_line2, 'locality', ap.locality,
       'city', ap.city, 'district', ap.district, 'state', ap.state, 'postal_code', ap.postal_code, 'phone', ap.phone, 'email', ap.email, 'gstin', ap.gstin, 'fssai_number', ap.fssai_number,
       'upi_id', ap.upi_id, 'upi_payee_name', to_jsonb(ap) -> 'upi_payee_name', 'owner_name', ap.owner_name, 'invoice_footer', ap.invoice_footer, 'invoice_declaration', ap.invoice_declaration, 'logo_file_id', ap.logo_file_id,
       'bank_name', ap.bank_name, 'bank_account_number', ap.bank_account_number, 'bank_ifsc', ap.bank_ifsc),
    'buyer', jsonb_build_object('shop_name', cu.shop_name, 'owner_name', cu.owner_name, 'customer_code', cu.customer_code, 'phone', cu.phone, 'address', cu.address, 'city', cu.city,
       'postal_code', cu.postal_code, 'gstin', cu.gstin, 'state', cu.state, 'route', route_name),
    'tax_enabled', ap.tax_enabled, 'vehicle_number', inv.vehicle_number, 'notes', inv.notes);
  update invoice_versions set snapshot = snap where id = inv.current_version_id;
  num := invoice_next_number();
  update invoices set invoice_number = num, status = 'ISSUED', invoice_date = now(), issued_at = now(), issued_by = actor, updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  if inv.order_id is not null then update orders set status = 'INVOICED' where id = inv.order_id and status = 'CONFIRMED'; end if;
  return p_invoice;
end $function$;

CREATE OR REPLACE FUNCTION public.invoice_write_lines(p_invoice uuid, p_lines jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
        if intra then  -- gst-inclusive: back the GST out of the price; CGST + SGST add up to the GST exactly
          sg := round(taxable * (r.cgst_rate + r.sgst_rate) / (100 + r.cgst_rate + r.sgst_rate), 2);
          cg := coalesce(round(sg * r.cgst_rate / nullif(r.cgst_rate + r.sgst_rate, 0), 2), 0); sg := sg - cg;
        else ig := round(taxable * r.igst_rate / (100 + r.igst_rate), 2); end if;
      end if;
    end if;
    insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, hsn_code_snapshot, quantity_pieces, unit_price, discount, tax_rate, cgst_amount, sgst_amount, igst_amount,
                               line_total, line_no, product_code_snapshot, packaging_option_id, pieces_per_case, rate_per_case, line_type, order_item_id, piece_mrp, piece_rate, authorised_by, authorised_at)
    values (v, (it.j->>'pid')::uuid, it.j->>'name', it.j->>'hsn', (it.j->>'pcs')::bigint, round((it.j->>'rate')::numeric / (it.j->>'ppc')::int, 4), share, trate, cg, sg, ig, amt, (it.j->>'n')::int,
            it.j->>'code', nullif(it.j->>'pack', '')::uuid, (it.j->>'ppc')::int, (it.j->>'rate')::numeric, it.j->>'ltype', nullif(it.j->>'oid', '')::uuid, nullif(it.j->>'pmrp', '')::numeric,
            (it.j->>'prate')::numeric, nullif(it.j->>'aby', '')::uuid, nullif(it.j->>'aat', '')::timestamptz);
    tc := tc + cg; ts := ts + sg; ti := ti + ig;
  end loop;
  pre := sub - disc; grand := round(pre, 0);
  bal := invoice_customer_outstanding(inv.customer_id, p_invoice);
  update invoice_versions set subtotal = sub, discount_total = disc, cgst_total = tc, sgst_total = ts, igst_total = ti, wallet_adjustment = 0, round_off = grand - pre, grand_total = grand,
         balance_payable = bal, amount_payable = grand + bal, credit_available = greatest(coalesce(cu.credit_limit, 0) - (grand + bal), 0) where id = v;
end $function$;

-- invoice_share_document: only a database whose function was patched by 0057 up (the 0018 live-agency version) gets the pair back; production's snapshot-only version is left untouched.
do $share$
declare d text; patched text;
begin
  if to_regprocedure('public.invoice_share_document(text)') is null then return; end if;
  d := pg_get_functiondef('public.invoice_share_document(text)'::regprocedure);
  patched := replace(d, '''logo_file_id'', ap.logo_file_id);', '''logo_file_id'', ap.logo_file_id, ''tax_enabled'', ap.tax_enabled);');
  if patched <> d then execute patched; end if;
end $share$;
