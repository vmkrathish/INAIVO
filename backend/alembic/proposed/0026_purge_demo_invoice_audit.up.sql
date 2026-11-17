-- 0026: removes the 4 audit rows left about ONE never-issued demo draft invoice (f9b0d6e0-...) of the already-deleted demo customer e5d780a1-...
-- (invoices.insert, invoices.update, invoice.draft_created, invoices.delete). Owner-authorised: the invoice was a DRAFT with no number, no order, no issue date and no
-- amounts, so no legally required financial record is lost. Hard-coded ids; refuses if the invoice or customer still exists or any row differs from the expected shape.
-- audit_logs.trg_append_only is switched off only for this delete and restored immediately.
create function purge_demo_invoice_audit(p_admin uuid) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c_ids constant uuid[] := array['0f1ea454-17ee-4590-9ef2-b238f848fbb9','4a687286-8fb3-49ac-bd1d-9121e9137c9a','96151f0b-c51e-4ad7-8c8e-0830a9a5902a','a6f72e4b-9acb-456d-b4be-00006406a492'];
  c_inv constant uuid := 'f9b0d6e0-e0d0-4931-9849-f6402414b74a';
  n bigint; k bigint;
begin
  perform require_admin(p_admin);
  if exists (select 1 from invoices where id = c_inv or customer_id = 'e5d780a1-3454-4c35-bf7d-4334bdc67e0d') or exists (select 1 from customers where id = 'e5d780a1-3454-4c35-bf7d-4334bdc67e0d') then
    raise exception 'the demo invoice or customer still exists; nothing removed' using errcode = '23503';
  end if;
  select count(*) into n from audit_logs where id = any(c_ids) and entity_id = c_inv and action in ('invoices.insert','invoices.update','invoice.draft_created','invoices.delete');
  if n <> 4 then raise exception 'expected 4 audit rows for the demo invoice, found %; nothing removed', n using errcode = '23514'; end if;
  select count(*) into n from audit_logs where id = any(c_ids) and coalesce(after_data->>'invoice_number', before_data->>'invoice_number') is not null;
  if n > 0 then raise exception 'a row carries an invoice number; nothing removed' using errcode = '23514'; end if;
  alter table audit_logs disable trigger trg_append_only;
  delete from audit_logs where id = any(c_ids);
  get diagnostics k = row_count;
  alter table audit_logs enable trigger trg_append_only;
  return jsonb_build_object('audit_logs', k);
end $$;
revoke all on function purge_demo_invoice_audit(uuid) from public;
grant execute on function purge_demo_invoice_audit(uuid) to inaivo_app;
