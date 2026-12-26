drop trigger if exists trg_credit_on_issue on invoices;
drop function if exists credit_apply_on_issue(), credit_apply(uuid), collection_position(uuid), customer_advance(uuid);
CREATE OR REPLACE FUNCTION public.payment_record(p_invoice uuid, p_amount numeric, p_method text, p_reference text, p_key text, p_collect boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); inv invoices%rowtype; pay uuid; owed numeric; ex payments%rowtype; k text := nullif(btrim(coalesce(p_key, '')), ''); ref text := nullif(btrim(coalesce(p_reference, '')), ''); cust uuid;
begin
  if actor is null or app_role() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if p_collect then
    if app_role() <> 'SALESMAN' then raise exception 'only a salesman records a collection' using errcode = '42501'; end if;
  elsif not app_is_staff() then raise exception 'only agency staff can record a confirmed payment' using errcode = '42501';
  end if;
  if p_method is null or p_method not in ('CASH','UPI','BANK_TRANSFER','OTHER') then raise exception 'unknown payment method' using errcode = '22023'; end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'enter a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  select customer_id into cust from invoices where id = p_invoice;
  if cust is null then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || cust::text, 0));          -- one payment action per customer at a time
  if k is not null then
    select * into ex from payments where received_by = actor and idempotency_key = k;
    if found then
      if ex.amount <> p_amount or ex.payment_method::text <> p_method or ex.context_invoice_id is distinct from p_invoice or ex.transaction_reference is distinct from ref then
        raise exception 'this idempotency key was already used for a different payment' using errcode = '55000';
      end if;
      return ex.id;
    end if;
  end if;
  select * into inv from invoices where id = p_invoice for update;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') or inv.issued_at is null then raise exception 'payments can only be recorded against an issued invoice' using errcode = '55000'; end if;
  if p_collect and not app_salesman_has_customer(inv.customer_id) then raise exception 'this customer is not assigned to you' using errcode = '42501'; end if;
  if p_method = 'UPI' and (not p_collect or ref is not null) and not payment_reference_ok(p_method, ref) then
    raise exception 'a valid UPI transaction reference is required (6-40 letters, digits or . _ @ / -)' using errcode = '22023';
  end if;
  owed := invoice_customer_outstanding(inv.customer_id, null);
  if p_amount > owed then raise exception 'the payment is more than the % this customer owes', owed using errcode = '55000'; end if;
  perform set_config('app.payment_fn', 'on', true);
  insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by, context_invoice_id, idempotency_key, status, verified_by, verified_at)
  values (inv.customer_id, next_doc_number('PAYMENT'), p_method::payment_method, p_amount, ref, actor, p_invoice, k,
          case when p_collect then 'PENDING' else 'CONFIRMED' end, case when p_collect then null else actor end, case when p_collect then null else now() end) returning id into pay;
  perform payment_event(pay, 'RECORDED', actor, null);
  if p_collect then
    insert into collections (salesman_id, customer_id, payment_id, amount) values (actor, inv.customer_id, pay, p_amount);
  else
    perform payment_allocate(pay, p_invoice, actor);
  end if;
  return pay;
end $function$;

CREATE OR REPLACE FUNCTION public.payment_verify(p_payment uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := invoice_require_staff(); p payments%rowtype; inv invoices%rowtype; owed numeric;
begin
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.status <> 'PENDING' then raise exception 'this collection is already %', lower(p.status) using errcode = '55000'; end if;
  if p.received_by = actor then raise exception 'you cannot verify a collection you recorded yourself' using errcode = '42501'; end if;
  if p.submitted_at is null then raise exception 'the salesman has not submitted this collection yet' using errcode = '55000'; end if;
  if p.payment_method = 'UPI' and not payment_reference_ok('UPI', p.transaction_reference) then raise exception 'a valid UPI transaction reference is required before this can be confirmed' using errcode = '22023'; end if;
  select * into inv from invoices where id = p.context_invoice_id for update;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') then raise exception 'the invoice is no longer open for payment' using errcode = '55000'; end if;
  owed := invoice_customer_outstanding(p.customer_id, null);
  if p.amount > owed then raise exception 'the collection is more than the % this customer owes now; reject it', owed using errcode = '55000'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set status = 'CONFIRMED', verified_by = actor, verified_at = now(), flag_reason = null, flagged_at = null where id = p.id;
  perform payment_allocate(p.id, p.context_invoice_id, actor);
  perform payment_event(p.id, 'VERIFIED', actor, null);
  return p.id;
end $function$;

CREATE OR REPLACE FUNCTION public.invoice_cancel(p_invoice uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status = 'CANCELLED' then return; end if;                            -- idempotent
  if inv.status = 'DRAFT' then
    update invoices set status = 'CANCELLED', cancelled_at = now(), cancelled_by = actor, cancel_reason = nullif(btrim(coalesce(p_reason, '')), ''), updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
    return;
  end if;
  if not app_is_admin() then raise exception 'only the administrator can cancel an issued invoice' using errcode = '42501'; end if;
  if p_reason is null or btrim(p_reason) = '' then raise exception 'a reason is required to cancel an issued invoice' using errcode = '22023'; end if;
  if exists (select 1 from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = p_invoice and p.status = 'CONFIRMED') or exists (select 1 from payments p where p.context_invoice_id = p_invoice and p.status = 'PENDING') then raise exception 'this invoice has payments recorded and cannot be cancelled' using errcode = '55000'; end if;
  update invoices set status = 'CANCELLED', cancelled_at = now(), cancelled_by = actor, cancel_reason = btrim(p_reason), updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  update invoice_share_links set revoked_at = now(), revoked_by = actor where invoice_id = p_invoice and revoked_at is null;
end $function$;

CREATE OR REPLACE FUNCTION public.check_payment_allocations()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare pid uuid := coalesce(new.payment_id, old.payment_id); amt numeric; alloc numeric;
begin
  select amount into amt from payments where id = pid;
  select coalesce(sum(allocated_amount), 0) into alloc from payment_allocations where payment_id = pid;
  if alloc > amt then raise exception 'allocations (%) exceed payment amount (%)', alloc, amt using errcode = '23514'; end if;
  return null;
end $function$;
alter table payment_allocations drop column if exists from_credit;
