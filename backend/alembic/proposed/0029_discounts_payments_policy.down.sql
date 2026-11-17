-- 0029 rollback: restores the 0027 line writer and the single-invoice payment function, then drops the added columns. Discount data is lost (drafts re-total without it).
create or replace function invoice_write_lines(p_invoice uuid, p_lines jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; v uuid; e jsonb; n int := 0; pid uuid; pr products%rowtype; oi order_items%rowtype; oid uuid;
  pcs bigint; rate numeric; ltype text; ppc int; amt numeric; r hsn_tax_codes%rowtype; intra boolean; cg numeric; sg numeric; ig numeric; trate numeric; seen uuid[] := '{}'; taken bigint;
  cs bigint; lo bigint; prate numeric; pmrp numeric; sub numeric; tc numeric; ts numeric; ti numeric; pre numeric; grand numeric; bal numeric;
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
    cs := pcs / ppc; lo := pcs % ppc;                                   -- whole cases and loose pieces (integer division)
    prate := round(rate / ppc, 2);                                      -- piece rate = case rate / pieces per case, to the paisa, as printed
    amt := cs * rate + least(lo * prate, rate);                         -- cases x case rate + loose pieces x piece rate (exact 2-decimal terms); loose pieces never cost more than one case
    select piece_mrp into pmrp from product_prices where product_id = pid and approval_status = 'APPROVED' and effective_from <= now()
      and (effective_to is null or effective_to > now()) order by effective_from desc limit 1;
    trate := 0; cg := 0; sg := 0; ig := 0;
    if ap.tax_enabled and amt > 0 then
      select * into r from hsn_tax_codes where hsn_code = pr.hsn_code and active;
      if found then
        trate := r.tax_rate;
        if intra then cg := round(amt * r.cgst_rate / 100, 2); sg := round(amt * r.sgst_rate / 100, 2); else ig := round(amt * r.igst_rate / 100, 2); end if;
      end if;
    end if;
    insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, hsn_code_snapshot, quantity_pieces, unit_price, discount, tax_rate, cgst_amount, sgst_amount, igst_amount,
                               line_total, line_no, product_code_snapshot, packaging_option_id, pieces_per_case, rate_per_case, line_type, order_item_id, piece_mrp, piece_rate)
    values (v, pid, pr.name, pr.hsn_code, pcs, round(rate / ppc, 4), 0, trate, cg, sg, ig, amt, n, pr.product_code, nullif(e->>'packaging_option_id', '')::uuid, ppc, rate, ltype, oid, pmrp, case when ltype = 'COMPLEMENTARY' then 0 else prate end);
  end loop;
  select sum(line_total), sum(cgst_amount), sum(sgst_amount), sum(igst_amount) into sub, tc, ts, ti from invoice_items where invoice_version_id = v;
  pre := sub + tc + ts + ti; grand := round(pre, 0);
  bal := invoice_customer_outstanding(inv.customer_id, p_invoice);
  update invoice_versions set subtotal = sub, discount_total = 0, cgst_total = tc, sgst_total = ts, igst_total = ti, wallet_adjustment = 0, round_off = grand - pre, grand_total = grand,
         balance_payable = bal, amount_payable = grand + bal, credit_available = greatest(coalesce(cu.credit_limit, 0) - (grand + bal), 0) where id = v;
end $$;

-- invoice_issue_draft: remove the authorisation carry-over again
do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_issue_draft(uuid)'::regprocedure);
  if position('authorised_by' in d) > 0 then
    d := replace(d, '''line_type'', line_type, ''order_item_id'', order_item_id, ''authorised_by'', authorised_by, ''authorised_at'', authorised_at)', '''line_type'', line_type, ''order_item_id'', order_item_id)');
    execute d;
  end if;
end $mig$;

do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_share_document(text)'::regprocedure);
  if position('discount_total' in d) > 0 then
    d := replace(d, '''amount_payable'', v.amount_payable, ''discount_total'', v.discount_total, ''discount_type'', v.discount_type, ''discount_value'', v.discount_value, ''received'', (select coalesce(sum(p.amount), 0) from payments p where p.context_invoice_id = i.id and p.status = ''CONFIRMED''),', '''amount_payable'', v.amount_payable,');
    execute d;
  end if;
end $mig$;

drop function if exists customer_update_own_shop(jsonb);
drop function if exists invoice_set_discount(uuid, text, numeric, text, text);

create or replace function invoice_record_payment(p_invoice uuid, p_amount numeric, p_method text, p_reference text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; v invoice_versions%rowtype; paid numeric; pay uuid;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') or inv.issued_at is null then raise exception 'payments can only be recorded against an issued invoice' using errcode = '55000'; end if;
  select * into v from invoice_versions where id = inv.current_version_id;
  select coalesce(sum(allocated_amount), 0) into paid from payment_allocations where invoice_id = p_invoice;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'enter a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  if p_amount > v.grand_total - paid then raise exception 'the payment is more than the % still due', (v.grand_total - paid) using errcode = '55000'; end if;
  insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by)
  values (inv.customer_id, next_doc_number('PAYMENT'), p_method::payment_method, p_amount, nullif(btrim(coalesce(p_reference, '')), ''), actor) returning id into pay;
  insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (pay, p_invoice, p_amount);
  update invoice_versions set payment_status = case when paid + p_amount >= grand_total then 'PAID' else 'PARTIALLY_PAID' end where id = v.id;
  update invoices set updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  return pay;
end $$;

alter table payments drop column if exists context_invoice_id;
alter table customers drop column if exists discount_value;
alter table customers drop column if exists discount_type;
alter table invoice_items drop column if exists authorised_at;
alter table invoice_items drop column if exists authorised_by;
alter table invoice_versions drop column if exists discount_applied_at;
alter table invoice_versions drop column if exists discount_applied_by;
alter table invoice_versions drop column if exists discount_source;
alter table invoice_versions drop column if exists discount_reason;
alter table invoice_versions drop column if exists discount_value;
alter table invoice_versions drop column if exists discount_type;
