create or replace function next_doc_number(p_kind text) returns text language plpgsql set search_path to 'public', 'pg_temp' as $$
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
drop function if exists delivery_next_number();
