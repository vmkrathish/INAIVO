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
    if p_method = 'UPI' and not payment_reference_ok('UPI', ref) then raise exception 'a valid UPI transaction reference is required (6-40 letters, digits or . _ @ / -)' using errcode = '22023'; end if;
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
                                                   ' (recorded, awaiting verification by the agency). ')
                          else 'No payment was collected at delivery. ' end,
                     'Confirmed paid on this invoice: Rs ', to_char(paid, 'FM9999999990.00'), '. Remaining on this invoice: Rs ', to_char(greatest(inv_total - paid, 0), 'FM9999999990.00'), '. ',
                     'Your outstanding balance: Rs ', to_char(owed, 'FM9999999990.00'), case when amt > 0 then ' (it reduces when the collection is verified).' else '.' end);
      insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
      values (cu, 'Delivery & payment update', body, 'DELIVERY_COLLECTION', 'DELIVERY', p_delivery, 'dlv-collect:' || aid) on conflict (recipient_user_id, dedupe_key) where dedupe_key is not null do nothing;
    end if;
  exception when others then
    raise warning 'delivery_complete_with_collection: the customer notification was not created (%)', sqlerrm;
  end;
  return jsonb_build_object('attemptId', aid, 'paymentId', pay, 'collected', amt, 'replay', replay);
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
  if p.payment_method = 'UPI' and not payment_reference_ok('UPI', p.transaction_reference) then raise exception 'add the UPI transaction reference before submitting' using errcode = '22023'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set submitted_at = now() where id = p.id;
  perform payment_event(p.id, 'SUBMITTED', actor, null);
  return p.id;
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
