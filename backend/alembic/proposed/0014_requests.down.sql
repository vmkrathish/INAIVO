-- 0014_requests rollback. Removes only what 0014 added. Orders and ledger rows that a posted bill request created are NOT touched (they are ordinary FIELD_SALE
-- orders and ledger movements, valid on their own); only the request tables that pointed at them go. Refuses to run if any request is still in flight.
do $$ begin
  if to_regclass('public.bill_requests') is not null and exists (select 1 from bill_requests where status in ('SUBMITTED', 'APPROVED')) then
    raise exception 'rollback refused: bill requests are still waiting for review or posting';
  end if;
  if to_regclass('public.customer_requests') is not null and exists (select 1 from customer_requests where status = 'PENDING') then
    raise exception 'rollback refused: customer requests are still pending';
  end if;
end $$;
drop function if exists customer_duplicate_check(text, text, text);
drop function if exists bill_request_fulfil(uuid, text, jsonb);
drop table if exists bill_request_events, bill_request_items, bill_requests cascade;
drop function if exists bill_request_item_guard();
drop function if exists bill_request_guard();
drop table if exists customer_request_events, customer_requests cascade;
drop sequence if exists seq_bill_request;
drop sequence if exists seq_customer_request;
