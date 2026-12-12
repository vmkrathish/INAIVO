-- 0043_payments_foundation (Phase 1): pending collections, verification, reversal, idempotency and ONE balance read model.  NOT applied to production.
-- Idempotent (safe to run twice). Additive: no existing payment, allocation, invoice or stock row is changed, deleted or rewritten.
--   * A confirmed office payment behaves exactly as before (FIFO, same maths) and is still recorded as CONFIRMED.
--   * A salesman records a PENDING collection: NO allocation, so it never reduces what the customer owes. Verification (office) confirms it and allocates FIFO.
--   * A reversal marks the payment REVERSED and keeps the payment row and its allocations; every balance excludes a REVERSED payment through v_invoice_payment_summary.
--   * Payment history is append-only (payment_events); reversals have their own table (payment_reversals).
-- The block below RAISES (it never repairs data) if existing rows would break the new rules.

do $chk$
begin
  if to_regclass('payment_events') is null    -- first application only: once 0043 is in, a reversed payment legitimately keeps its allocations
     and exists (select 1 from payment_allocations a join payments p on p.id = a.payment_id where p.status <> 'CONFIRMED') then
    raise exception '0043: allocations exist on a payment that is not CONFIRMED; inspect and correct them first (nothing was changed)';
  end if;
  if exists (select 1 from payments p join (select payment_id, sum(allocated_amount) s from payment_allocations group by payment_id) x on x.payment_id = p.id where x.s > p.amount) then
    raise exception '0043: a payment is allocated for more than its amount; inspect it first (nothing was changed)';
  end if;
end $chk$;

-- 1. payments: new states and bookkeeping columns ------------------------------------------------------------------------------------------------------
alter table payments
  add column if not exists idempotency_key varchar(100),
  add column if not exists submitted_at timestamptz,
  add column if not exists verified_by uuid references users (id),
  add column if not exists verified_at timestamptz,
  add column if not exists rejected_by uuid references users (id),
  add column if not exists rejected_at timestamptz,
  add column if not exists review_note text,
  add column if not exists flag_reason text,
  add column if not exists flagged_at timestamptz,
  add column if not exists reversed_by uuid references users (id),
  add column if not exists reversed_at timestamptz;

do $st$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'payments'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%status%PENDING%' loop
    execute format('alter table payments drop constraint %I', c);
  end loop;
  alter table payments add constraint payments_status_check check (status in ('PENDING','CONFIRMED','FAILED','REJECTED','REVERSED','CANCELLED'));
end $st$;

create unique index if not exists uq_payments_idempotency on payments (received_by, idempotency_key) where idempotency_key is not null;
create index if not exists ix_payments_pending on payments (customer_id) where status = 'PENDING';

-- 2. history + reversals ---------------------------------------------------------------------------------------------------------------------------------
create table if not exists payment_events (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references payments (id),
  event varchar(30) not null check (event in ('RECORDED','SUBMITTED','VERIFIED','REJECTED','FLAGGED','REFERENCE_UPDATED','REVERSAL_REQUESTED','REVERSAL_DECLINED','REVERSED','CANCELLED')),
  actor_id uuid not null references users (id),
  note text,
  created_at timestamptz not null default now()
);
alter table payment_events drop constraint if exists payment_events_event_check;
alter table payment_events add constraint payment_events_event_check check (event in ('RECORDED','SUBMITTED','VERIFIED','REJECTED','FLAGGED','REFERENCE_UPDATED','REVERSAL_REQUESTED','REVERSAL_DECLINED','REVERSED','CANCELLED'));
create index if not exists ix_payment_events_payment on payment_events (payment_id, created_at);
create index if not exists ix_payment_events_actor on payment_events (actor_id);

create table if not exists payment_reversals (
  id uuid primary key default gen_random_uuid(),
  payment_id uuid not null references payments (id),
  status varchar(12) not null check (status in ('REQUESTED','EXECUTED','DECLINED')),
  reason text not null check (btrim(reason) <> ''),
  requested_by uuid not null references users (id),
  requested_at timestamptz not null default now(),
  decided_by uuid references users (id),
  decided_at timestamptz,
  decision_note text,
  constraint ck_payment_reversal_decided check (status = 'REQUESTED' or (decided_by is not null and decided_at is not null))
);
create unique index if not exists uq_payment_reversal_open on payment_reversals (payment_id) where status = 'REQUESTED';
create unique index if not exists uq_payment_reversal_done on payment_reversals (payment_id) where status = 'EXECUTED';

create or replace function payment_history_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  raise exception 'payment history is append-only' using errcode = '55000';
end $$;
drop trigger if exists trg_payment_events_append_only on payment_events;
create trigger trg_payment_events_append_only before update or delete on payment_events for each row execute function payment_history_guard();

-- 3. guards ----------------------------------------------------------------------------------------------------------------------------------------------
-- the core schema already allows PENDING->CONFIRMED / FAILED and CONFIRMED->REVERSED (generic trigger trg_status); 0043 adds the rejection and the collector's cancellation
insert into status_transitions (entity, from_status, to_status) values ('payment','PENDING','CONFIRMED'), ('payment','PENDING','REJECTED'), ('payment','PENDING','CANCELLED'), ('payment','CONFIRMED','REVERSED') on conflict do nothing;

-- A payment's money facts never change. Its status moves only along status_transitions and only through the payment_* functions below (they set app.payment_fn).
create or replace function payments_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if new.customer_id <> old.customer_id or new.amount <> old.amount or new.payment_method <> old.payment_method or new.received_by <> old.received_by
     or new.payment_reference <> old.payment_reference or new.received_at <> old.received_at or new.context_invoice_id is distinct from old.context_invoice_id
     or new.idempotency_key is distinct from old.idempotency_key then
    raise exception 'a payment''s customer, amount, method, collector and reference can never be changed' using errcode = '55000';
  end if;
  if new.transaction_reference is distinct from old.transaction_reference and old.status <> 'PENDING' then
    raise exception 'the transaction reference of a settled payment can never be changed' using errcode = '55000';
  end if;
  if new.status <> old.status then
    if not exists (select 1 from status_transitions where entity = 'payment' and from_status = old.status and to_status = new.status) then
      raise exception 'a payment cannot move from % to %', old.status, new.status using errcode = '55000';
    end if;
    if not app_flag('payment_fn') then raise exception 'payment status changes only through the payment workflow' using errcode = '42501'; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_payments_guard on payments;
create trigger trg_payments_guard before update on payments for each row execute function payments_guard();

-- Allocations exist only for CONFIRMED payments and are never edited (a reversal keeps them; the read model ignores a reversed payment's allocations).
create or replace function payment_allocation_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'UPDATE' then raise exception 'a payment allocation is never edited' using errcode = '55000'; end if;
  if not exists (select 1 from payments p where p.id = new.payment_id and p.status = 'CONFIRMED') then
    raise exception 'allocations can only be created for a confirmed payment' using errcode = '55000';
  end if;
  return new;
end $$;
drop trigger if exists trg_payment_allocation_guard on payment_allocations;
create trigger trg_payment_allocation_guard before insert or update on payment_allocations for each row execute function payment_allocation_guard();

-- 4. ONE read model for money received -------------------------------------------------------------------------------------------------------------------
-- paid_total = allocations of CONFIRMED payments; received_on_invoice = CONFIRMED payments taken on that invoice; pending_on_invoice is shown but NEVER subtracted.
create or replace view v_invoice_payment_summary with (security_invoker = true) as
select i.id as invoice_id,
       coalesce((select sum(a.allocated_amount) from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = i.id and p.status = 'CONFIRMED'), 0)::numeric(14,2) as paid_total,
       coalesce((select sum(p.amount) from payments p where p.context_invoice_id = i.id and p.status = 'CONFIRMED'), 0)::numeric(14,2) as received_on_invoice,
       coalesce((select sum(p.amount) from payments p where p.context_invoice_id = i.id and p.status = 'PENDING'), 0)::numeric(14,2) as pending_on_invoice
from invoices i;

-- every "money collected" total (dashboard) reads this one definition of a payment that counts
create or replace view v_confirmed_payments with (security_invoker = true) as select * from payments where status = 'CONFIRMED';

create or replace function invoice_customer_outstanding(p_customer uuid, p_exclude uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(greatest(v.grand_total - s.paid_total, 0)), 0)::numeric(14,2)
  from invoices i join invoice_versions v on v.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
  where i.customer_id = p_customer and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and i.id is distinct from p_exclude
$$;

-- 5. reference rule + helpers ----------------------------------------------------------------------------------------------------------------------------
create or replace function payment_reference_ok(p_method text, p_ref text) returns boolean language sql immutable set search_path to 'public', 'pg_temp' as $$
  select case when p_method = 'UPI' then coalesce(p_ref ~ '^[A-Za-z0-9][A-Za-z0-9._@/-]{5,39}$', false) else true end
$$;

create or replace function payment_event(p_payment uuid, p_event text, p_actor uuid, p_note text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into payment_events (payment_id, event, actor_id, note) values (p_payment, p_event, p_actor, p_note)
$$;

create or replace function payment_refresh_status(p_invoice uuid, p_actor uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  update invoice_versions v set payment_status = case when s.paid_total >= v.grand_total then 'PAID' when s.paid_total > 0 then 'PARTIALLY_PAID' else 'UNPAID' end
    from invoices i join v_invoice_payment_summary s on s.invoice_id = i.id
   where i.id = p_invoice and v.id = i.current_version_id;
  update invoices set updated_at = clock_timestamp(), updated_by = p_actor where id = p_invoice;
end $$;

-- FIFO: the invoice the payment was taken on first, then the customer's older unpaid invoices, oldest first. Same rule as before 0043.
create or replace function payment_allocate(p_payment uuid, p_invoice uuid, p_actor uuid) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare pay payments%rowtype; rem numeric; r record; take numeric;
begin
  select * into pay from payments where id = p_payment;
  rem := pay.amount;
  for r in select i.id, s.paid_total as paid, vv.grand_total
             from invoices i join invoice_versions vv on vv.id = i.current_version_id join v_invoice_payment_summary s on s.invoice_id = i.id
            where i.customer_id = pay.customer_id and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED')
            order by (i.id = p_invoice) desc, i.issued_at, i.id loop
    exit when rem <= 0;
    take := least(rem, r.grand_total - r.paid);
    continue when take <= 0;
    insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (p_payment, r.id, take);
    rem := rem - take;
    perform payment_refresh_status(r.id, p_actor);
  end loop;
end $$;

-- 6. workflow functions ----------------------------------------------------------------------------------------------------------------------------------
-- p_collect = false: agency staff, CONFIRMED at once (the pre-0043 behaviour). p_collect = true: a salesman for his own customer, PENDING (no allocation).
-- A repeat with the same (user, key) returns the original payment; a different amount/method/invoice under the same key is refused.
create or replace function payment_record(p_invoice uuid, p_amount numeric, p_method text, p_reference text, p_key text, p_collect boolean) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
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
end $$;

-- the pre-0043 entry point keeps its signature (staff, confirmed, no key)
create or replace function invoice_record_payment(p_invoice uuid, p_amount numeric, p_method text, p_reference text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  perform invoice_require_staff();
  return payment_record(p_invoice, p_amount, p_method, p_reference, null, false);
end $$;

create or replace function payment_submit(p_payment uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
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
end $$;

create or replace function payment_update_reference(p_payment uuid, p_reference text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); p payments%rowtype; ref text := nullif(btrim(coalesce(p_reference, '')), '');
begin
  if actor is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into p from payments where id = p_payment for update;
  if not found then raise exception 'payment not found' using errcode = 'P0002'; end if;
  if p.received_by <> actor then raise exception 'only the person who recorded this collection can edit it' using errcode = '42501'; end if;
  if p.status <> 'PENDING' or p.submitted_at is not null then raise exception 'only a collection that has not been submitted can be edited' using errcode = '55000'; end if;
  if p.payment_method <> 'UPI' then raise exception 'only a UPI collection has a transaction reference' using errcode = '22023'; end if;
  if not payment_reference_ok('UPI', ref) then raise exception 'a valid UPI transaction reference is required (6-40 letters, digits or . _ @ / -)' using errcode = '22023'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set transaction_reference = ref, flag_reason = null, flagged_at = null where id = p.id;
  perform payment_event(p.id, 'REFERENCE_UPDATED', actor, null);
  return p.id;
end $$;

-- The collector withdraws his own collection, but only while it is PENDING and not submitted (a flagged one, sent back by the office, counts as not submitted).
-- Nothing is deleted: the row, its history and its collection link stay; the status becomes CANCELLED (terminal) and an append-only event records who and when.
-- It never allocates anything, so no balance changes. A repeat returns the same payment. The reason is optional.
create or replace function payment_cancel(p_payment uuid, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); p payments%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if actor is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.received_by <> actor then raise exception 'only the person who recorded this collection can cancel it' using errcode = '42501'; end if;
  if p.status = 'CANCELLED' then return p.id; end if;                                         -- replay
  if p.status <> 'PENDING' then raise exception 'this collection is already %', lower(p.status) using errcode = '55000'; end if;
  if p.submitted_at is not null then raise exception 'a submitted collection can no longer be cancelled; ask the office to reject it' using errcode = '55000'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set status = 'CANCELLED' where id = p.id;
  perform payment_event(p.id, 'CANCELLED', actor, why);
  return p.id;
end $$;

create or replace function payment_verify(p_payment uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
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
end $$;

create or replace function payment_reject(p_payment uuid, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); p payments%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if why is null then raise exception 'a reason is required to reject a collection' using errcode = '22023'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.status <> 'PENDING' then raise exception 'this collection is already %', lower(p.status) using errcode = '55000'; end if;
  if p.received_by = actor then raise exception 'you cannot decide on a collection you recorded yourself' using errcode = '42501'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set status = 'REJECTED', rejected_by = actor, rejected_at = now(), review_note = why where id = p.id;
  perform payment_event(p.id, 'REJECTED', actor, why);
  return p.id;
end $$;

-- Sends a submitted collection back to the salesman (e.g. a missing or doubtful UPI reference) without rejecting it.
create or replace function payment_flag(p_payment uuid, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); p payments%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if why is null then raise exception 'a reason is required to flag a collection' using errcode = '22023'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.status <> 'PENDING' then raise exception 'this collection is already %', lower(p.status) using errcode = '55000'; end if;
  if p.received_by = actor then raise exception 'you cannot decide on a collection you recorded yourself' using errcode = '42501'; end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set flag_reason = why, flagged_at = now(), submitted_at = null where id = p.id;
  perform payment_event(p.id, 'FLAGGED', actor, why);
  return p.id;
end $$;

-- Office (or admin) asks for a reversal; only the administrator executes it.
create or replace function payment_reversal_request(p_payment uuid, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); p payments%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), ''); rid uuid;
begin
  if why is null then raise exception 'a reason is required to request a reversal' using errcode = '22023'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.status <> 'CONFIRMED' then raise exception 'only a confirmed payment can be reversed' using errcode = '55000'; end if;
  select id into rid from payment_reversals where payment_id = p.id and status = 'REQUESTED';
  if found then return rid; end if;                                                           -- replay: one open request per payment
  insert into payment_reversals (payment_id, status, reason, requested_by) values (p.id, 'REQUESTED', why, actor) returning id into rid;
  perform payment_event(p.id, 'REVERSAL_REQUESTED', actor, why);
  return rid;
end $$;

create or replace function payment_reverse(p_payment uuid, p_reason text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); p payments%rowtype; why text := nullif(btrim(coalesce(p_reason, '')), ''); rid uuid; a record;
begin
  if actor is null or not app_is_admin() then raise exception 'only the administrator can reverse a payment' using errcode = '42501'; end if;
  if why is null then raise exception 'a reason is required to reverse a payment' using errcode = '22023'; end if;
  select customer_id into p.customer_id from payments where id = p_payment;
  if p.customer_id is null then raise exception 'payment not found' using errcode = 'P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('payment:' || p.customer_id::text, 0));
  select * into p from payments where id = p_payment for update;
  if p.status = 'REVERSED' then select id into rid from payment_reversals where payment_id = p.id and status = 'EXECUTED'; return rid; end if;   -- replay
  if p.status <> 'CONFIRMED' then raise exception 'only a confirmed payment can be reversed' using errcode = '55000'; end if;
  select id into rid from payment_reversals where payment_id = p.id and status = 'REQUESTED' for update;
  if found then
    update payment_reversals set status = 'EXECUTED', decided_by = actor, decided_at = now(), decision_note = why where id = rid;
  else
    insert into payment_reversals (payment_id, status, reason, requested_by, decided_by, decided_at, decision_note) values (p.id, 'EXECUTED', why, actor, actor, now(), why) returning id into rid;
  end if;
  perform set_config('app.payment_fn', 'on', true);
  update payments set status = 'REVERSED', reversed_by = actor, reversed_at = now() where id = p.id;
  for a in select distinct invoice_id from payment_allocations where payment_id = p.id loop
    perform payment_refresh_status(a.invoice_id, actor);
  end loop;
  perform payment_event(p.id, 'REVERSED', actor, why);
  return rid;
end $$;

create or replace function payment_reversal_decline(p_request uuid, p_note text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r payment_reversals%rowtype; why text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if actor is null or not app_is_admin() then raise exception 'only the administrator can decide on a reversal request' using errcode = '42501'; end if;
  if why is null then raise exception 'a reason is required to decline a reversal request' using errcode = '22023'; end if;
  select * into r from payment_reversals where id = p_request for update;
  if not found then raise exception 'reversal request not found' using errcode = 'P0002'; end if;
  if r.status <> 'REQUESTED' then raise exception 'this request is already %', lower(r.status) using errcode = '55000'; end if;
  update payment_reversals set status = 'DECLINED', decided_by = actor, decided_at = now(), decision_note = why where id = r.id;
  perform payment_event(r.payment_id, 'REVERSAL_DECLINED', actor, why);
  return r.id;
end $$;

-- 7. other consumers of the same rules ---------------------------------------------------------------------------------------------------------------------
-- An invoice with confirmed or pending money cannot be cancelled; the public share PDF reads the read model. Both patched in place from the live definition.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('invoice_cancel(uuid, text)'::regprocedure);
  if position('exists (select 1 from payment_allocations where invoice_id = p_invoice)' in d) > 0 then
    d := replace(d, 'exists (select 1 from payment_allocations where invoice_id = p_invoice)',
      'exists (select 1 from payment_allocations a join payments p on p.id = a.payment_id where a.invoice_id = p_invoice and p.status = ''CONFIRMED'') or exists (select 1 from payments p where p.context_invoice_id = p_invoice and p.status = ''PENDING'')');
    execute d;
  end if;
  d := pg_get_functiondef('invoice_share_document(text)'::regprocedure);
  if position('(select coalesce(sum(p.amount), 0) from payments p where p.context_invoice_id = i.id and p.status = ''CONFIRMED'')' in d) > 0 then
    d := replace(d, '(select coalesce(sum(p.amount), 0) from payments p where p.context_invoice_id = i.id and p.status = ''CONFIRMED'')',
      '(select s.received_on_invoice from v_invoice_payment_summary s where s.invoice_id = i.id)');
    execute d;
  end if;
end $mig$;

-- 8. row-level security -----------------------------------------------------------------------------------------------------------------------------------
drop policy if exists own on payments;
create policy own on payments for select to inaivo_app using ((customer_id = app_customer_id() and status = 'CONFIRMED') or received_by = app_user_id());
drop policy if exists salesman_insert on payments;
create policy salesman_insert on payments for insert to inaivo_app with check (app_role() = 'SALESMAN' and received_by = app_user_id() and app_salesman_has_customer(customer_id)
  and status = 'PENDING' and submitted_at is null and verified_by is null);
drop policy if exists salesman_insert on collections;
create policy salesman_insert on collections for insert to inaivo_app with check (salesman_id = app_user_id() and app_salesman_has_customer(customer_id)
  and exists (select 1 from payments p where p.id = payment_id and p.status = 'PENDING'));

alter table payment_events enable row level security;
alter table payment_reversals enable row level security;
drop policy if exists staff_read on payment_events;
create policy staff_read on payment_events for select to inaivo_app using (app_is_staff());
drop policy if exists own_read on payment_events;
create policy own_read on payment_events for select to inaivo_app using (app_role() = 'SALESMAN' and exists (select 1 from payments p where p.id = payment_id));
drop policy if exists staff_read on payment_reversals;
create policy staff_read on payment_reversals for select to inaivo_app using (app_is_staff());

grant select on payment_events, payment_reversals, v_invoice_payment_summary, v_confirmed_payments to inaivo_app;
do $g$
declare f text;
begin
  for f in select unnest(array['payment_record(uuid,numeric,text,text,text,boolean)','payment_submit(uuid)','payment_update_reference(uuid,text)','payment_verify(uuid)','payment_reject(uuid,text)',
                               'payment_flag(uuid,text)','payment_cancel(uuid,text)','payment_reversal_request(uuid,text)','payment_reverse(uuid,text)','payment_reversal_decline(uuid,text)','payment_event(uuid,text,uuid,text)',
                               'payment_refresh_status(uuid,uuid)','payment_allocate(uuid,uuid,uuid)','payment_reference_ok(text,text)']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon, authenticated', f); end if;
  end loop;
  if exists (select 1 from pg_roles where rolname = 'anon') then
    revoke all on payment_events, payment_reversals, v_invoice_payment_summary, v_confirmed_payments from anon, authenticated;
  end if;
end $g$;
grant execute on function payment_record(uuid,numeric,text,text,text,boolean), payment_submit(uuid), payment_update_reference(uuid,text), payment_verify(uuid), payment_reject(uuid,text),
  payment_flag(uuid,text), payment_cancel(uuid,text), payment_reversal_request(uuid,text), payment_reverse(uuid,text), payment_reversal_decline(uuid,text), payment_reference_ok(text,text) to inaivo_app;

-- function privileges (hardening): every function this migration creates, replaces or patches in place (invoice_cancel, invoice_share_document) is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['invoice_customer_outstanding', 'invoice_record_payment', 'payment_allocate', 'payment_allocation_guard', 'payment_cancel', 'payment_event', 'payment_flag', 'payment_history_guard', 'payment_record', 'payment_reference_ok', 'payment_refresh_status', 'payment_reject', 'payment_reversal_decline', 'payment_reversal_request', 'payment_reverse', 'payment_submit', 'payment_update_reference', 'payment_verify', 'payments_guard', 'invoice_cancel', 'invoice_share_document']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
