-- Rollback of 0043_payments_foundation. Restores the pre-0043 functions, policies and constraint, then removes everything 0043 added.
-- DATA-PROTECTION GUARD (hardened in Phase 9.4). The rollback drops payment_events, payment_reversals and the verification / flag / reversal / idempotency columns, and it rewrites REJECTED and
-- CANCELLED payments to FAILED. None of that can be undone, so it REFUSES (changes nothing) as soon as ANY of the following exists:
--   * a row in payment_events or payment_reversals;
--   * a payment in status REVERSED, REJECTED or CANCELLED;
--   * a payment that carries any 0043 metadata: idempotency_key, submitted_at, verified_by/at, rejected_by/at, review_note, flag_reason/flagged_at, reversed_by/at.
-- There is NO override: no setting, session variable or role changes the outcome (an earlier version honoured app.payment_rollback_ok, which a pooled connection could leak). Payments recorded
-- before 0043 (none of those fields) do not block it. To roll back after real payment use, restore from a verified backup or export and verify the history yourself first; this script never archives or
-- deletes it for you. The whole script runs in ONE transaction, so a refusal also stops every statement after the guard even in a client without ON_ERROR_STOP.
begin;
do $chk$
declare ev bigint := 0; rv bigint := 0; st bigint; meta bigint;
begin
  if to_regclass('public.payment_events') is not null then execute 'select count(*) from payment_events' into ev; end if;
  if to_regclass('public.payment_reversals') is not null then execute 'select count(*) from payment_reversals' into rv; end if;
  select count(*) into st from payments where status in ('REVERSED', 'REJECTED', 'CANCELLED');
  select count(*) into meta from payments
   where idempotency_key is not null or submitted_at is not null or verified_by is not null or verified_at is not null or rejected_by is not null or rejected_at is not null
      or review_note is not null or flag_reason is not null or flagged_at is not null or reversed_by is not null or reversed_at is not null;
  if ev > 0 or rv > 0 or st > 0 or meta > 0 then
    raise exception '0043 rollback refused: payment history exists (% payment events, % reversal records, % reversed/rejected/cancelled payments, % payments with verification, flag or idempotency data). Rolling back would destroy it irreversibly; restore from a verified backup instead.', ev, rv, st, meta using errcode = '55000';
  end if;
end $chk$;
drop trigger if exists trg_payments_guard on payments;     -- the guard would refuse REJECTED -> FAILED; it is dropped below anyway
insert into status_transitions values ('payment', 'REJECTED', 'FAILED'), ('payment', 'CANCELLED', 'FAILED') on conflict do nothing;   -- lets the generic transition trigger accept this one rollback step
update payments set status = 'FAILED' where status in ('REJECTED', 'CANCELLED');
delete from status_transitions where entity = 'payment' and from_status in ('REJECTED', 'CANCELLED');

-- the two patched functions back to their pre-0043 text
do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_cancel(uuid, text)'::regprocedure);
  d := replace(d, 'exists (select 1 from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = p_invoice and p.status = ''CONFIRMED'') or exists (select 1 from payments p where p.context_invoice_id = p_invoice and p.status = ''PENDING'')',
               'exists (select 1 from payment_allocations where invoice_id = p_invoice)');
  execute d;
  d := pg_get_functiondef('invoice_share_document(text)'::regprocedure);
  d := replace(d, '(select s.received_on_invoice from v_invoice_payment_summary s where s.invoice_id = i.id)',
               '(select coalesce(sum(p.amount), 0) from payments p where p.context_invoice_id = i.id and p.status = ''CONFIRMED'')');
  execute d;
end $mig$;

create or replace function invoice_customer_outstanding(p_customer uuid, p_exclude uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(greatest(v.grand_total - coalesce((select sum(a.allocated_amount) from payment_allocations a where a.invoice_id = i.id), 0), 0)), 0)::numeric(14,2)
  from invoices i join invoice_versions v on v.id = i.current_version_id
  where i.customer_id = p_customer and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and i.id is distinct from p_exclude
$$;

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

drop policy if exists own on payments;
create policy own on payments for select to inaivo_app using (customer_id = app_customer_id() or received_by = app_user_id());
drop policy if exists salesman_insert on payments;
create policy salesman_insert on payments for insert to inaivo_app with check (app_role() = 'SALESMAN' and received_by = app_user_id() and app_salesman_has_customer(customer_id));
drop policy if exists salesman_insert on collections;
create policy salesman_insert on collections for insert to inaivo_app with check (salesman_id = app_user_id() and app_salesman_has_customer(customer_id));

drop trigger if exists trg_payment_allocation_guard on payment_allocations;
drop trigger if exists trg_payments_guard on payments;
drop trigger if exists trg_payment_events_append_only on payment_events;
drop view if exists v_confirmed_payments;
drop view if exists v_invoice_payment_summary;
drop function if exists payment_record(uuid, numeric, text, text, text, boolean), payment_submit(uuid), payment_update_reference(uuid, text), payment_verify(uuid), payment_reject(uuid, text),
  payment_flag(uuid, text), payment_cancel(uuid, text), payment_reversal_request(uuid, text), payment_reverse(uuid, text), payment_reversal_decline(uuid, text), payment_event(uuid, text, uuid, text),
  payment_refresh_status(uuid, uuid), payment_allocate(uuid, uuid, uuid), payment_reference_ok(text, text), payments_guard(), payment_allocation_guard(), payment_history_guard();
drop table if exists payment_reversals;
drop table if exists payment_events;
delete from status_transitions where entity = 'payment' and to_status in ('REJECTED', 'CANCELLED');     -- ('PENDING'->'CONFIRMED'/'FAILED' and 'CONFIRMED'->'REVERSED' belong to the core schema)
drop index if exists uq_payments_idempotency;
drop index if exists ix_payments_pending;
alter table payments drop constraint if exists payments_status_check;
alter table payments add constraint payments_status_check check (status in ('PENDING','CONFIRMED','FAILED','REVERSED'));
alter table payments
  drop column if exists idempotency_key, drop column if exists submitted_at, drop column if exists verified_by, drop column if exists verified_at,
  drop column if exists rejected_by, drop column if exists rejected_at, drop column if exists review_note, drop column if exists flag_reason,
  drop column if exists flagged_at, drop column if exists reversed_by, drop column if exists reversed_at;
commit;
