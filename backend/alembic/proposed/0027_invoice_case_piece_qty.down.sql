-- reverts 0027: restores the 0015 amount formula and drops the per-piece columns (printed piece MRP / rate are not kept).
create or replace function invoice_write_lines(p_invoice uuid, p_lines jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; v uuid; e jsonb; n int := 0; pid uuid; pr products%rowtype; oi order_items%rowtype; oid uuid;
  pcs bigint; rate numeric; ltype text; ppc int; amt numeric; r hsn_tax_codes%rowtype; intra boolean; cg numeric; sg numeric; ig numeric; trate numeric; seen uuid[] := '{}'; taken bigint;
  sub numeric; tc numeric; ts numeric; ti numeric; pre numeric; grand numeric; bal numeric;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' or inv.issued_at is not null then raise exception 'only a draft invoice can be edited' using errcode = '55000'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'an invoice needs at least one line' using errcode = '22023'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'an invoice can have at most 200 lines' using errcode = '22023'; end if;
  select * into ap from agency_profile limit 1; select * into cu from customers where id = inv.customer_id; v := inv.current_version_id;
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
    amt := round(rate * pcs / ppc, 2);
    trate := 0; cg := 0; sg := 0; ig := 0;
    if ap.tax_enabled and amt > 0 then
      select * into r from hsn_tax_codes where hsn_code = pr.hsn_code and active;
      if found then
        trate := r.tax_rate;
        if intra then cg := round(amt * r.cgst_rate / 100, 2); sg := round(amt * r.sgst_rate / 100, 2); else ig := round(amt * r.igst_rate / 100, 2); end if;
      end if;
    end if;
    insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, hsn_code_snapshot, quantity_pieces, unit_price, discount, tax_rate, cgst_amount, sgst_amount, igst_amount,
                               line_total, line_no, product_code_snapshot, packaging_option_id, pieces_per_case, rate_per_case, line_type, order_item_id)
    values (v, pid, pr.name, pr.hsn_code, pcs, round(rate / ppc, 4), 0, trate, cg, sg, ig, amt, n, pr.product_code, nullif(e->>'packaging_option_id', '')::uuid, ppc, rate, ltype, oid);
  end loop;
  select sum(line_total), sum(cgst_amount), sum(sgst_amount), sum(igst_amount) into sub, tc, ts, ti from invoice_items where invoice_version_id = v;
  pre := sub + tc + ts + ti; grand := round(pre, 0);
  bal := invoice_customer_outstanding(inv.customer_id, p_invoice);
  update invoice_versions set subtotal = sub, discount_total = 0, cgst_total = tc, sgst_total = ts, igst_total = ti, wallet_adjustment = 0, round_off = grand - pre, grand_total = grand,
         balance_payable = bal, amount_payable = grand + bal, credit_available = greatest(coalesce(cu.credit_limit, 0) - (grand + bal), 0) where id = v;
end $$;

do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_share_document(text)'::regprocedure);
  if position('piece_rate' in d) > 0 then
    d := replace(d, ' ''piece_mrp'', x.piece_mrp, ''piece_rate'', x.piece_rate,', '');
    execute d;
  end if;
end $mig$;

alter table invoice_items drop column if exists piece_rate;
alter table invoice_items drop column if exists piece_mrp;
