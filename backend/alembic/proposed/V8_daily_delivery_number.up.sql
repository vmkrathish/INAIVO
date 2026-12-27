-- V8: delivery numbers are DLV-YYYYMMDD-001 and restart every day (agency time). Old numbers are not changed.
create or replace function delivery_next_number() returns text language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare pfx text; n bigint;
begin
  pfx := 'DLV-' || to_char(now() at time zone coalesce((select timezone from agency_profile limit 1), 'Asia/Kolkata'), 'YYYYMMDD') || '-';
  perform pg_advisory_xact_lock(hashtext(pfx));   -- two dispatches at the same moment cannot take the same number
  select coalesce(max(substr(delivery_number, length(pfx) + 1)::bigint), 0) + 1 into n from deliveries
   where delivery_number like pfx || '%' and substr(delivery_number, length(pfx) + 1) ~ '^[0-9]+$';
  return pfx || case when n < 1000 then lpad(n::text, 3, '0') else n::text end;   -- after 999 the number grows, it never stops
end $$;
revoke all on function delivery_next_number() from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function delivery_next_number() from anon, authenticated; end if;
end $$;

create or replace function next_doc_number(p_kind text) returns text language plpgsql set search_path to 'public', 'pg_temp' as $$
declare pfx text; n bigint;
begin
  case p_kind
    when 'PURCHASE' then pfx := 'PO';  n := nextval('doc_purchase_seq');
    when 'INWARD'   then pfx := 'GRN'; n := nextval('doc_inward_seq');
    when 'ORDER'    then pfx := 'ORD'; n := nextval('doc_order_seq');
    when 'INVOICE'  then select coalesce(invoice_prefix, 'INV') into pfx from agency_profile where id = 1; pfx := coalesce(pfx, 'INV'); n := nextval('doc_invoice_seq');
    when 'DELIVERY' then return delivery_next_number();   -- restarts at 001 every day
    when 'PAYMENT'  then pfx := 'PAY'; n := nextval('doc_payment_seq');
    when 'RETURN'   then pfx := 'RET'; n := nextval('doc_return_seq');
    when 'COMPLAINT' then pfx := 'CMP'; n := nextval('doc_complaint_seq');
    else raise exception 'unknown document kind %', p_kind;
  end case;
  return pfx || '-' || lpad(n::text, 6, '0');   -- unique, increasing; not gap-free (a rolled-back transaction burns a number)
end $$;
