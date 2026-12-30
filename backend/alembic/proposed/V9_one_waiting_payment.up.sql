-- V9: while money entered for a bill is waiting for the office to check it, nothing else can be entered for that bill.
create or replace function payment_one_waiting() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare amt numeric;
begin
  if new.context_invoice_id is null then return new; end if;
  select amount into amt from payments where context_invoice_id = new.context_invoice_id and status = 'PENDING' and id <> new.id limit 1;
  if found then
    raise exception 'Rs % is already entered for this bill and is waiting for the office to check it. Verify or reject that entry first.', amt using errcode = '55000';
  end if;
  return new;
end $$;
revoke all on function payment_one_waiting() from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function payment_one_waiting() from anon, authenticated; end if;
end $$;
drop trigger if exists trg_payment_one_waiting on payments;
create trigger trg_payment_one_waiting before insert on payments for each row execute function payment_one_waiting();
