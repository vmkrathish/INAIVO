-- 0041_invoice_snapshot_bank_details (PROPOSED: not applied to production; waits for the owner's approval).
-- Issuing an invoice now also freezes the agency's bank name, account number and IFSC inside the invoice-version snapshot, next to the rest of the agency block,
-- so an issued invoice keeps printing the bank details it was issued with even after the Agency Profile is edited.
-- Only invoice_issue_draft is replaced (its body is the one currently running in production; the single change is the three bank_* keys in the snapshot agency object).
-- No table, column, policy, grant or existing row is touched: invoices already issued keep their snapshot exactly as it is (they simply have no bank_* keys).
-- Requires 0038 (the bank columns).
create or replace function public.invoice_issue_draft(p_invoice uuid) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $function$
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
