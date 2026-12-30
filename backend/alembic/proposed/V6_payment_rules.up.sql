-- V6 (PROPOSED): the Settings switches for UPI reference and office verification are now obeyed by the database.

create or replace function payment_rule(p_key text, p_default boolean) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select case when jsonb_typeof(setting_value) = 'boolean' then (setting_value #>> '{}')::boolean end from app_settings where setting_key = p_key), p_default)
$$;
revoke all on function payment_rule(text, boolean) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function payment_rule(text, boolean) from anon, authenticated; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then grant execute on function payment_rule(text, boolean) to inaivo_app; end if;
end $$;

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
  if p_method = 'UPI' and (ref is not null or payment_rule('payments.upi_reference_required', false)) and not payment_reference_ok(p_method, ref) then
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

CREATE OR REPLACE FUNCTION public.payment_submit(p_payment uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); p payments%rowtype;
begin
  if actor is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.received_by <> actor then raise exception 'only the person who recorded this collection can submit it' using errcode = '42501'; end if;
  if p.status <> 'PENDING' then raise exception 'this collection is already %', lower(p.status) using errcode = '55000'; end if;
  if p.submitted_at is not null then return p.id; end if;                                    -- replay

  perform set_config('app.payment_fn', 'on', true);
  update payments set submitted_at = now() where id = p.id;
  perform payment_event(p.id, 'SUBMITTED', actor, null);
  -- Settings: with office verification switched off the collection counts at once (the bill must still be open)
  if not payment_rule('payments.office_verification_required', true)
     and exists (select 1 from invoices i where i.id = p.context_invoice_id and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') for update) then
    update payments set status = 'CONFIRMED', verified_at = now(), flag_reason = null, flagged_at = null where id = p.id;
    perform payment_allocate(p.id, p.context_invoice_id, actor);
    perform payment_event(p.id, 'VERIFIED', actor, 'Confirmed automatically: office verification is switched off');
  end if;
  return p.id;
end $function$;

CREATE OR REPLACE FUNCTION public.delivery_complete_with_collection(p_delivery uuid, p_key text, p_amount numeric, p_method text, p_reference text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); k text := nullif(btrim(coalesce(p_key, '')), ''); amt numeric := coalesce(p_amount, 0); ref text := nullif(btrim(coalesce(p_reference, '')), '');
        d deliveries%rowtype; aid uuid; pay uuid; pk text; replay boolean; had_pay boolean; cu uuid; inv_no text; inv_total numeric; paid numeric; pending numeric; owed numeric; body text;
begin
  if actor is null or app_role() is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if k is null then raise exception 'an idempotency key is required' using errcode = '22023'; end if;
  if amt < 0 or amt <> round(amt, 2) then raise exception 'enter an amount of zero or more with at most 2 decimals' using errcode = '22023'; end if;
  if amt > 0 then
    if app_role() <> 'SALESMAN' then raise exception 'only the salesman records the money collected' using errcode = '42501'; end if;
    if p_method is null or p_method not in ('CASH', 'UPI', 'BANK_TRANSFER') then raise exception 'choose Cash, UPI or Bank Transfer' using errcode = '22023'; end if;

  end if;
  select * into d from deliveries where id = p_delivery;
  if not found then raise exception 'delivery not found' using errcode = 'P0002'; end if;
  pk := left(k, 88) || ':collect';
  replay := exists (select 1 from delivery_attempts where recorded_by = actor and client_key = k);
  had_pay := exists (select 1 from payments where received_by = actor and idempotency_key = pk);
  if replay and ((amt > 0) <> had_pay) then raise exception 'this idempotency key was already used for a different request' using errcode = '55000'; end if;

  perform set_config('inaivo.dlv_one_notice', p_delivery::text, true);                          -- the guard trigger drops delivery_record's generic notice for this delivery only
  aid := delivery_record(p_delivery, k, 'DELIVERED', null, '[]'::jsonb);                          -- steps 1: refuses a delivery that is not yours, closed, or on no active dispatch
  perform set_config('inaivo.dlv_one_notice', '', true);
  if amt > 0 then
    pay := payment_record(d.invoice_id, amt, p_method, ref, pk, true);                             -- step 2
    perform payment_submit(pay);                                                                    -- step 3
  end if;

  begin                                                                                             -- the notification can fail without undoing the delivery or the payment
    select c.user_id into cu from customers c where c.id = d.customer_id;
    select i.invoice_number, v.grand_total, s.paid_total, s.pending_on_invoice into inv_no, inv_total, paid, pending
      from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id where i.id = d.invoice_id;
    owed := invoice_customer_outstanding(d.customer_id, null);
    if cu is not null then
      body := concat('Invoice ', inv_no, ' was delivered. Invoice amount: Rs ', to_char(inv_total, 'FM9999999990.00'), '. ',
                     case when amt > 0 then concat('Collected by your salesman: Rs ', to_char(amt, 'FM9999999990.00'), ' by ', replace(initcap(replace(p_method, '_', ' ')), 'Upi', 'UPI'),
                                                   case when payment_rule('payments.office_verification_required', true) then ' (recorded, awaiting verification by the agency). ' else '. ' end)
                          else 'No payment was collected at delivery. ' end,
                     'Confirmed paid on this invoice: Rs ', to_char(paid, 'FM9999999990.00'), '. Remaining on this invoice: Rs ', to_char(greatest(inv_total - paid, 0), 'FM9999999990.00'), '. ',
                     'Your outstanding balance: Rs ', to_char(owed, 'FM9999999990.00'), case when amt > 0 and payment_rule('payments.office_verification_required', true) then ' (it reduces when the collection is verified).' else '.' end);
      insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
      values (cu, 'Delivery & payment update', body, 'DELIVERY_COLLECTION', 'DELIVERY', p_delivery, 'dlv-collect:' || aid) on conflict (recipient_user_id, dedupe_key) where dedupe_key is not null do nothing;
    end if;
  exception when others then
    raise warning 'delivery_complete_with_collection: the customer notification was not created (%)', sqlerrm;
  end;
  return jsonb_build_object('attemptId', aid, 'paymentId', pay, 'collected', amt, 'replay', replay);
end $function$;
