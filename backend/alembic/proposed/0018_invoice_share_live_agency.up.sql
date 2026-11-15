-- 0018: the shared (public-link) invoice PDF prints the current saved Agency Profile and logo; the invoice's own snapshot still supplies buyer, lines, tax and totals.
-- Only this function is replaced; no table, column, policy, grant or data changes. Grants survive CREATE OR REPLACE.
create or replace function invoice_share_document(p_token_hash text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l invoice_share_links%rowtype; i invoices%rowtype; v invoice_versions%rowtype; lines jsonb; logo jsonb; ag jsonb; ap agency_profile%rowtype;
begin
  select * into l from invoice_share_links s where s.token_hash = p_token_hash and s.revoked_at is null and s.expires_at > now() for update;
  if not found then return null; end if;
  select * into i from invoices where id = l.invoice_id and issued_at is not null and status <> 'CANCELLED';
  if not found then return null; end if;
  select * into v from invoice_versions where id = i.current_version_id;
  select coalesce(jsonb_agg(jsonb_build_object('line_no', x.line_no, 'product_name', x.product_name_snapshot, 'hsn_code', x.hsn_code_snapshot, 'quantity_pieces', x.quantity_pieces,
         'pieces_per_case', x.pieces_per_case, 'rate_per_case', x.rate_per_case, 'unit_price', x.unit_price, 'line_total', x.line_total, 'line_type', x.line_type) order by x.line_no nulls last, x.id), '[]'::jsonb)
    into lines from invoice_items x where x.invoice_version_id = v.id;
  -- the agency block and the logo are the CURRENT saved Agency Profile; the invoice's own buyer, lines, tax and totals stay from its frozen snapshot
  select * into ap from agency_profile order by id limit 1;
  ag := jsonb_build_object('legal_name', ap.legal_name, 'display_name', ap.display_name, 'address_line1', ap.address_line1, 'address_line2', ap.address_line2, 'locality', ap.locality,
        'city', ap.city, 'district', ap.district, 'state', ap.state, 'postal_code', ap.postal_code, 'phone', ap.phone, 'email', ap.email, 'gstin', ap.gstin, 'fssai_number', ap.fssai_number,
        'upi_id', ap.upi_id, 'upi_payee_name', ap.upi_payee_name, 'owner_name', ap.owner_name, 'invoice_footer', ap.invoice_footer, 'invoice_declaration', ap.invoice_declaration,
        'logo_file_id', ap.logo_file_id, 'tax_enabled', ap.tax_enabled);
  select jsonb_build_object('bucket', f.bucket_name, 'path', f.object_path) into logo from file_assets f
   where f.id = ap.logo_file_id and f.upload_status = 'UPLOADED';
  update invoice_share_links s set access_count = s.access_count + 1, last_accessed_at = now() where s.id = l.id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_number', i.invoice_number, 'status', i.status, 'issued_at', i.issued_at, 'vehicle_number', i.vehicle_number,
    'snapshot', v.snapshot, 'agency', ag, 'subtotal', v.subtotal, 'cgst_total', v.cgst_total, 'sgst_total', v.sgst_total, 'igst_total', v.igst_total, 'round_off', v.round_off,
    'grand_total', v.grand_total, 'balance_payable', v.balance_payable, 'credit_available', v.credit_available, 'amount_payable', v.amount_payable, 'lines', lines, 'logo', logo);
end $$;
