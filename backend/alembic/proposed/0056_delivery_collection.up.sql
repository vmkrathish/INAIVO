-- 0056_delivery_collection (Phase 12.3; PROPOSED: not applied to production). Requires 0043 (payments) and 0044/0046/0047 (deliveries).
-- Idempotent (create or replace). Adds ONE function, plus ONE tiny guard trigger on notifications (below), and no table, column, policy or grant to anything else:
--   delivery_complete_with_collection(delivery, idempotency key, amount, method, reference)
-- It is the salesman's single "Delivered Successfully + money collected" action, run as ONE transaction made only of the existing, tested building blocks:
--   1. delivery_record(..., 'DELIVERED', ...)        the delivery attempt, its append-only events, the stock rules (an order-linked invoice posts NO stock here; a manual invoice only when
--                                                    delivery.stock_posting is on), the "Your order was delivered" customer notification
--   2. payment_record(..., p_collect => true)         a PENDING collection linked to the customer, the invoice and the salesman; the existing amount rules (up to what the customer owes)
--   3. payment_submit(...)                            submits it for the office to verify. A PENDING collection NEVER reduces what the customer owes: only the office's verification does
--                                                    (payment_verify allocates it). No balance is stored or edited anywhere: the customer's outstanding is still derived from the ledger.
-- If any step refuses (for example the amount is more than the customer owes) the whole action rolls back: a delivery is never recorded without the collection the salesman entered.
-- Retrying with the same idempotency key records nothing twice (delivery, payment and notification are each replay-safe), and a key reused for a different amount is refused.
-- ONE customer notification per delivery (Phase 12.3C): delivery_record() also writes its own generic 'DELIVERY_UPDATE' notice. Inside THIS function only, a guard trigger
-- (delivery_one_notice_guard) skips that single generic row for the delivery being completed (marked by a transaction-local setting), so the customer gets exactly one consolidated
-- 'DELIVERY_COLLECTION' notice (delivery confirmation, amount and mode, awaiting verification, remaining on the invoice, outstanding). delivery_record itself is NOT changed,
-- every other delivery path still sends its normal notice, and no existing notification is deleted or edited.
-- A zero amount records the delivery only. A failed notification cannot undo the delivery or the payment (it runs in its own sub-transaction).
-- Only the assigned salesman can record money; office staff can still record a delivery on his behalf with amount 0 (delivery_record's own rule).

create or replace function delivery_one_notice_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $g$
begin
  -- only the generic delivery notice of the delivery that delivery_complete_with_collection() is completing right now (transaction-local marker); everything else passes untouched
  if new.reference_type = 'DELIVERY' and new.reference_id::text = nullif(current_setting('inaivo.dlv_one_notice', true), '') then return null; end if;
  return new;
end $g$;
revoke all on function delivery_one_notice_guard() from public;
drop trigger if exists t_delivery_one_notice on notifications;
create trigger t_delivery_one_notice before insert on notifications for each row when (new.notification_type = 'DELIVERY_UPDATE') execute function delivery_one_notice_guard();

create or replace function delivery_complete_with_collection(p_delivery uuid, p_key text, p_amount numeric, p_method text, p_reference text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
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
end $$;

revoke all on function delivery_complete_with_collection(uuid, text, numeric, text, text) from public;
do $acl$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on function delivery_complete_with_collection(uuid, text, numeric, text, text) from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on function delivery_complete_with_collection(uuid, text, numeric, text, text) from authenticated'; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute 'grant execute on function delivery_complete_with_collection(uuid, text, numeric, text, text) to inaivo_app'; end if;
end $acl$;
