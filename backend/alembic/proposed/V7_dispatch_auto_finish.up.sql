-- V7 (PROPOSED): when the last bill on a dispatch is settled by a delivery, the dispatch finishes by itself and the admin and office are told.
-- Deferred to commit, so the money recorded in the same transaction as the last delivery is included in the message.

create or replace function dispatch_auto_finish() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare rd route_dispatches%rowtype; done int; total int; cash numeric; other numeric; who text;
begin
  select * into rd from route_dispatches where id = new.dispatch_id for update;
  if rd.status is distinct from 'OUT_FOR_DELIVERY' then return null; end if;        -- the office completing or cancelling it sets the status first
  if exists (select 1 from route_dispatch_invoices where dispatch_id = rd.id and state = 'OUT_FOR_DELIVERY') then return null; end if;
  select count(*) filter (where state = 'DELIVERED'), count(*) into done, total from route_dispatch_invoices where dispatch_id = rd.id;
  if done = 0 then return null; end if;                                             -- nothing was delivered: leave it for the office to decide
  update route_dispatches set status = 'COMPLETED', completed_at = now(), completed_by = app_user_id(), updated_at = now() where id = rd.id;
  insert into route_dispatch_events (dispatch_id, event, note, created_by) values (rd.id, 'COMPLETED', 'all bills delivered', app_user_id());
  select coalesce(sum(p.amount) filter (where p.payment_method::text = 'CASH'), 0), coalesce(sum(p.amount) filter (where p.payment_method::text <> 'CASH'), 0) into cash, other
    from payments p join route_dispatch_invoices di on di.invoice_id = p.context_invoice_id
   where di.dispatch_id = rd.id and p.status in ('PENDING', 'CONFIRMED') and p.received_at >= rd.created_at;
  select full_name into who from users where id = rd.salesman_id;
  insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
  select u.id, concat('Dispatch ', rd.dispatch_number, ' is finished'),
         concat(done, ' of ', total, ' bill(s) delivered', case when who is not null then ' by ' || who else '' end,
                '. Collected Rs ', to_char(cash + other, 'FM999999990.00'), ' (cash ', to_char(cash, 'FM999999990.00'), ', UPI/bank ', to_char(other, 'FM999999990.00'), ').'),
         'DISPATCH_FINISHED', 'route_dispatch', rd.id, 'dispatch-done:' || rd.id
    from users u where u.role in ('ADMIN', 'OFFICE_STAFF') and u.status = 'ACTIVE'
  on conflict do nothing;
  return null;
end $$;

revoke all on function dispatch_auto_finish() from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function dispatch_auto_finish() from anon, authenticated; end if;
end $$;

drop trigger if exists trg_dispatch_auto_finish on route_dispatch_invoices;
create constraint trigger trg_dispatch_auto_finish after update of state on route_dispatch_invoices
  deferrable initially deferred for each row
  when (old.state = 'OUT_FOR_DELIVERY' and new.state <> 'OUT_FOR_DELIVERY')
  execute function dispatch_auto_finish();
