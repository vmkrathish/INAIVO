-- V3 (PROPOSED): money beyond what a shop owes becomes its credit and pays the next bill; a UPI transaction ID counts once.
alter table payment_allocations add column from_credit boolean not null default false;

-- confirmed money of a shop that is not applied to any live bill
create function customer_advance(p_customer uuid) returns numeric language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if app_user_id() is not null and not app_is_staff() and not (app_role() = 'SALESMAN' and app_salesman_has_customer(p_customer)) and p_customer is distinct from app_customer_id() then
    raise exception 'not your customer' using errcode = '42501'; end if;
  return (select coalesce(sum(p.amount - coalesce((select sum(a.allocated_amount) from payment_allocations a join invoices i on i.id = a.invoice_id
                                                    where a.payment_id = p.id and i.status <> 'CANCELLED'), 0)), 0)::numeric(14,2)
            from payments p where p.customer_id = p_customer and p.status = 'CONFIRMED');
end $$;

-- what a shop owes, split for the person at the door (the salesman cannot read other people's payment rows himself)
create function collection_position(p_invoice uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare cust uuid; this_due numeric; older numeric; waiting numeric; credit numeric;
begin
  select customer_id into cust from invoices where id = p_invoice;
  if cust is null then return null; end if;
  if not app_is_staff() and not (app_role() = 'SALESMAN' and app_salesman_has_customer(cust)) then raise exception 'not your customer' using errcode = '42501'; end if;
  select coalesce(sum(greatest(v.grand_total - s.paid_total, 0)) filter (where i.id = p_invoice), 0), coalesce(sum(greatest(v.grand_total - s.paid_total, 0)) filter (where i.id <> p_invoice), 0)
    into this_due, older
    from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
   where i.customer_id = cust and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED');
  select coalesce(sum(amount), 0) into waiting from payments where customer_id = cust and status = 'PENDING';
  credit := customer_advance(cust);
  return jsonb_build_object('thisBillDue', this_due::numeric(14,2), 'olderDue', older::numeric(14,2), 'awaitingOffice', waiting::numeric(14,2), 'credit', credit);
end $$;

-- the credit pays open bills, oldest first
create function credit_apply(p_customer uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare actor uuid := app_user_id(); pay record; bill record; free numeric; take numeric;
begin
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p_customer::text, 0));
  for pay in select p.id, p.amount from payments p where p.customer_id = p_customer and p.status = 'CONFIRMED' order by p.received_at, p.id loop
    free := pay.amount - coalesce((select sum(a.allocated_amount) from payment_allocations a join invoices i on i.id = a.invoice_id where a.payment_id = pay.id and i.status <> 'CANCELLED'), 0);
    continue when free <= 0;
    for bill in select i.id, v.grand_total - s.paid_total as due from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
                 where i.customer_id = p_customer and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and v.grand_total > s.paid_total
                   and not exists (select 1 from payment_allocations x where x.payment_id = pay.id and x.invoice_id = i.id) order by i.issued_at, i.id loop
      exit when free <= 0;
      take := least(free, bill.due);
      insert into payment_allocations (payment_id, invoice_id, allocated_amount, from_credit) values (pay.id, bill.id, take, true);
      free := free - take;
      perform payment_refresh_status(bill.id, coalesce(actor, (select received_by from payments where id = pay.id)));
    end loop;
  end loop;
end $$;

create function credit_apply_on_issue() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform credit_apply(new.customer_id);
  return null;
end $$;
create constraint trigger trg_credit_on_issue after update of status on invoices deferrable initially deferred
  for each row when (old.status = 'DRAFT' and new.status = 'ISSUED') execute function credit_apply_on_issue();

revoke all on function customer_advance(uuid), collection_position(uuid), credit_apply(uuid), credit_apply_on_issue() from public;
grant execute on function customer_advance(uuid), collection_position(uuid) to inaivo_app;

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
  if p_collect and p_method = 'UPI' and ref is not null and exists (select 1 from payments where lower(transaction_reference) = lower(ref) and status in ('PENDING','CONFIRMED')) then
    raise exception 'this UPI transaction ID is already recorded' using errcode = '55000';
  end if;
  -- a salesman may take more than is owed: once confirmed it stays with the shop as credit. Office entry keeps the old limit.
  owed := invoice_customer_outstanding(inv.customer_id, null);
  if not p_collect and p_amount > owed then raise exception 'the payment is more than the % this customer owes', owed using errcode = '55000'; end if;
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
  if exists (select 1 from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = p_invoice and p.status = 'CONFIRMED' and not a.from_credit) or exists (select 1 from payments p where p.context_invoice_id = p_invoice and p.status = 'PENDING') then raise exception 'this invoice has payments recorded and cannot be cancelled' using errcode = '55000'; end if;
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
  select coalesce(sum(allocated_amount), 0) into alloc from payment_allocations a join invoices i on i.id = a.invoice_id where a.payment_id = pid and i.status <> 'CANCELLED';   -- money used on a cancelled bill is free again
  if alloc > amt then raise exception 'allocations (%) exceed payment amount (%)', alloc, amt using errcode = '23514'; end if;
  return null;
end $function$;
