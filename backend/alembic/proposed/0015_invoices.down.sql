-- 0015_invoices DOWN. Refuses (changes nothing) while it would destroy business data: drafts, numbered-by-0015 invoices, share links or recorded 0015 payments are
-- evidence. Export or cancel them first. Dropping the added columns discards the customer codes / states, agency UPI-FSSAI-declaration text and the stored snapshots.
do $$ begin
  if exists (select 1 from invoices where status = 'DRAFT' or issued_at is not null or invoice_number is null) then
    raise exception 'refusing to roll back 0015: drafts or invoices issued by the new workflow exist (export them first)' using errcode = '55000'; end if;
  if exists (select 1 from invoice_share_links) then raise exception 'refusing to roll back 0015: share links exist' using errcode = '55000'; end if;
end $$;

-- restore the Phase 2 order_invoice
create or replace function order_invoice(p_order uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can issue an invoice' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.status in ('SUBMITTED', 'CANCELLED') then raise exception 'an invoice can only be issued for a confirmed order' using errcode = '55000'; end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice' using errcode = '55000'; end if;
  inv := invoice_issue(p_order, actor);
  if o.status = 'CONFIRMED' then update orders set status = 'INVOICED' where id = p_order; end if;   -- delivered orders keep their status
  return inv;
end $$;

drop function if exists invoice_share_document(text), invoice_share_revoke(uuid), invoice_share_create(uuid, text, integer),
  invoice_record_payment(uuid, numeric, text, text), invoice_reissue_draft(uuid, text), invoice_cancel(uuid, text), invoice_issue_draft(uuid), invoice_next_number(),
  invoice_save_draft(uuid, jsonb, text, text, timestamptz), invoice_create_draft(uuid, uuid, text, jsonb, text, text, uuid), invoice_blockers(uuid), invoice_write_lines(uuid, jsonb),
  invoice_customer_outstanding(uuid, uuid), invoice_visible(uuid), invoice_require_staff();

drop trigger if exists trg_invoice_item_issued on invoice_items;
create trigger trg_no_delete before delete on invoice_items for each row execute function forbid_delete();
drop trigger if exists trg_invoice_version_issued on invoice_versions; drop trigger if exists trg_invoice_header_guard on invoices;
drop function if exists guard_invoice_item_issued(), guard_invoice_version_issued(), guard_invoice_header();

drop policy own on invoices;
create policy own on invoices for select to inaivo_app using (customer_id = app_customer_id() or app_salesman_has_customer(customer_id));

drop table invoice_share_links; drop table invoice_day_counters;

alter table invoice_items drop constraint ck_invoice_item_complementary;
alter table invoice_items drop column line_no, drop column product_code_snapshot, drop column packaging_option_id, drop column pieces_per_case, drop column rate_per_case,
  drop column line_type, drop column order_item_id;
alter table invoice_versions drop column balance_payable, drop column credit_available, drop column amount_payable, drop column snapshot;

delete from status_transitions where entity = 'invoice' and (from_status = 'DRAFT' or to_status = 'DRAFT');
alter table invoices drop constraint ck_invoice_number_when_issued;
drop index if exists uq_invoices_idem, ix_invoices_status_date, ix_invoices_replaces;
alter table invoices drop column source_type, drop column idempotency_key, drop column vehicle_number, drop column notes, drop column issued_at, drop column issued_by,
  drop column cancelled_at, drop column cancelled_by, drop column cancel_reason, drop column replaces_invoice_id, drop column updated_at, drop column updated_by;
alter table invoices drop constraint invoices_status_check;
alter table invoices add constraint invoices_status_check check (status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED','CANCELLED'));
alter table invoices alter column invoice_number set not null;

alter table customers drop constraint uq_customers_code;
alter table customers drop column customer_code, drop column state;
drop sequence customer_code_seq;
alter table agency_profile drop column if exists upi_id, drop column if exists fssai_number, drop column if exists invoice_declaration;
