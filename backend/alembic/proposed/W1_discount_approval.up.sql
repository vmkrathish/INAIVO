-- W1 (PROPOSED, UNNUMBERED, NOT APPLIED ANYWHERE): customer default discount snapshot + office discount request / administrator approval.
-- Sits on P1 (order_billing_internal, order_discount_set / _confirm, order_generate_invoice, p1_lock_order, p1_audit) and on customers.discount_type / discount_value (0029).
-- Apply order: after P1b. Roll back with W1_discount_approval.down.sql BEFORE P1b.down. No tax is calculated here: amounts are the tax-inclusive prices already on the order.

-- ---- 1. the default discount an order was created with (a snapshot: later changes to the customer never touch an existing order) ---------------------------------
alter table orders
  add column if not exists default_discount_type text check (default_discount_type is null or default_discount_type in ('PERCENT', 'FIXED')),
  add column if not exists default_discount_value numeric(14,2) check (default_discount_value is null or default_discount_value > 0);

create or replace function orders_default_discount_snapshot() returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'INSERT' then
    new.default_discount_type := null; new.default_discount_value := null;          -- whatever a client sent is discarded
    if new.order_type = 'CUSTOMER_ORDER' then
      select c.discount_type, c.discount_value into new.default_discount_type, new.default_discount_value from customers c where c.id = new.customer_id;
      if new.default_discount_type is null or coalesce(new.default_discount_value, 0) <= 0 then new.default_discount_type := null; new.default_discount_value := null; end if;
    end if;
  elsif (new.default_discount_type, new.default_discount_value) is distinct from (old.default_discount_type, old.default_discount_value) then
    raise exception 'the default discount recorded on an order never changes' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_orders_default_discount on orders;
create trigger trg_orders_default_discount before insert or update on orders for each row execute function orders_default_discount_snapshot();

-- ---- 2. office discount requests ---------------------------------------------------------------------------------------------------------------------------------
create table if not exists order_discount_requests (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references orders(id),
  requested_by uuid not null references users(id),
  discount_type text not null check (discount_type in ('PERCENT', 'FIXED')),
  discount_value numeric(14,2) not null check (discount_value > 0),
  requested_amount numeric(14,2) not null check (requested_amount >= 0),
  reason text,
  billing_rev integer not null,                       -- the order revision the request was made against: a changed order makes it stale
  status text not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED', 'SUPERSEDED')),
  decided_by uuid references users(id),
  decided_at timestamptz,
  decision_note text,
  applied_amount numeric(14,2),
  created_at timestamptz not null default now(),
  check ((status = 'PENDING') = (decided_at is null))
);
create unique index if not exists uq_order_discount_one_pending on order_discount_requests (order_id) where status = 'PENDING';
create index if not exists ix_order_discount_requests_order on order_discount_requests (order_id, created_at desc);
alter table order_discount_requests enable row level security;
drop policy if exists staff_select on order_discount_requests;
create policy staff_select on order_discount_requests for select to inaivo_app using (app_is_admin() or requested_by = app_user_id());   -- customers and salesmen read nothing here
revoke all on order_discount_requests from public;
grant select on order_discount_requests to inaivo_app;                                                                      -- writes happen only inside the functions below

-- ---- 3. the existing discount functions, tightened (bodies are P1's, plus one guard each) -----------------------------------------------------------------------
create or replace function order_discount_set(p_order uuid, p_type text, p_value numeric, p_reason text, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; t text := nullif(upper(btrim(coalesce(p_type, ''))), 'NONE'); v numeric := coalesce(p_value, 0); amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before entering a discount' using errcode = '55000'; end if;
  if t = '' then t := null; end if;
  if app_role() is distinct from 'ADMIN' and (t is not null or o.discount_type is not null or o.default_discount_type is not null) then   -- W1: only an administrator sets or changes a discount
    raise exception 'only an administrator can set or change a discount; office staff request it for approval' using errcode = '42501';
  end if;
  if t is not null and t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  amt := bill_discount_amount(o.prepared_subtotal, t, v);                                                        -- validates the value and the limit against the eligible subtotal
  if t is not null and v = 0 then t := null; end if;
  update order_billing_internal set draft_discount_type = t, draft_discount_value = case when t is null then null else v end, draft_discount_amount = amt,
         discount_reason = nullif(btrim(coalesce(p_reason, '')), ''), discount_applied_by = actor, discount_applied_at = now(), discount_confirmed_by = null, discount_confirmed_at = null, updated_at = now()
   where order_id = p_order;
  update orders set billing_rev = billing_rev + 1, discount_type = null, discount_value = null, discount_amount = null, final_amount = null, discount_confirmed_rev = null where id = p_order;
  perform p1_audit(actor, 'order.discount_set', p_order, jsonb_build_object('type', t, 'value', case when t is null then null else v end, 'amount', amt, 'reason', nullif(btrim(coalesce(p_reason, '')), '')));
end $$;

create or replace function order_discount_confirm(p_order uuid, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; d order_billing_internal%rowtype; amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities first' using errcode = '55000'; end if;
  select * into d from order_billing_internal where order_id = p_order;
  if app_role() is distinct from 'ADMIN' and (d.draft_discount_type is not null or o.default_discount_type is not null) then   -- W1
    raise exception 'only an administrator can confirm a discount; apply the customer default or request approval' using errcode = '42501';
  end if;
  amt := bill_discount_amount(o.prepared_subtotal, d.draft_discount_type, d.draft_discount_value);                -- recomputed here: the stored draft amount is never trusted
  update orders set discount_type = d.draft_discount_type, discount_value = d.draft_discount_value, discount_amount = amt, final_amount = round(o.prepared_subtotal - amt, 0),
         billing_rev = billing_rev + 1, discount_confirmed_rev = billing_rev + 1 where id = p_order;
  update order_billing_internal set draft_discount_amount = amt, discount_confirmed_by = actor, discount_confirmed_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.discount_confirmed', p_order, jsonb_build_object('type', d.draft_discount_type, 'value', d.draft_discount_value, 'amount', amt, 'finalAmount', round(o.prepared_subtotal - amt, 0)));
end $$;

create or replace function order_generate_invoice(p_order uuid, p_expected integer, p_key text default null) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid; known uuid; m text;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before generating the invoice' using errcode = '55000'; end if;
  if exists (select 1 from order_discount_requests where order_id = p_order and status = 'PENDING') then   -- W1: never invoice around an undecided discount request
    raise exception 'a discount request is waiting for administrator approval' using errcode = '55000'; end if;
  if o.discount_confirmed_rev is distinct from o.billing_rev then raise exception 'confirm the discount (or no discount) for these quantities before generating the invoice' using errcode = '55000'; end if;
  select b.invoice_id into known from order_billing_internal b join invoices i on i.id = b.invoice_id and i.status <> 'CANCELLED' where b.order_id = p_order;
  if known is not null then                                                                                      -- repeating the request returns the same invoice, after proving it is still right
    m := p1_invoice_mismatch(p_order, known);
    if m is not null then raise exception 'the invoice draft is out of step with the order (%); synchronise it', m using errcode = '55000'; end if;
    return known;
  end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice that was not made from its preparation' using errcode = '55000'; end if;
  perform p1_issue_permit(p_order);                                                                               -- lets invoices_p1_order_guard through for THIS order, this transaction only
  inv := invoice_create_draft(o.customer_id, p_order, p_key, p1_invoice_lines(p_order), null, null);
  perform p1_clear_permit(p_order);
  if (select order_id from invoices where id = inv) is distinct from p_order then raise exception 'that idempotency key belongs to another invoice' using errcode = '22023'; end if;
  if o.discount_type is not null then perform invoice_set_discount(inv, o.discount_type, o.discount_value, null, 'INVOICE'); end if;   -- no internal reason is ever copied onto the invoice
  m := p1_invoice_mismatch(p_order, inv);
  if m is not null then raise exception 'the invoice could not be generated: %', m using errcode = '55000'; end if;   -- rolls the whole transaction back: no half-built invoice, no tax ever added
  update order_billing_internal set invoice_id = inv, invoice_generated_by = actor, invoice_generated_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.invoice_generated', p_order, jsonb_build_object('invoiceId', inv, 'finalAmount', o.final_amount));
  return inv;
end $$;

-- ---- 4. apply the customer's default discount (pre-authorised by the administrator who configured it) ---------------------------------------------------------------
create or replace function order_discount_apply_default(p_order uuid, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before applying a discount' using errcode = '55000'; end if;
  if o.default_discount_type is null then raise exception 'this customer has no default discount' using errcode = '55000'; end if;
  if exists (select 1 from order_discount_requests where order_id = p_order and status = 'PENDING') then raise exception 'a discount request is waiting for administrator approval' using errcode = '55000'; end if;
  amt := bill_discount_amount(o.prepared_subtotal, o.default_discount_type, o.default_discount_value);
  update order_billing_internal set draft_discount_type = o.default_discount_type, draft_discount_value = o.default_discount_value, draft_discount_amount = amt, discount_reason = 'Customer default discount',
         discount_applied_by = actor, discount_applied_at = now(), discount_confirmed_by = actor, discount_confirmed_at = now(), updated_at = now() where order_id = p_order;
  update orders set discount_type = o.default_discount_type, discount_value = o.default_discount_value, discount_amount = amt, final_amount = round(o.prepared_subtotal - amt, 0),
         billing_rev = billing_rev + 1, discount_confirmed_rev = billing_rev + 1 where id = p_order;
  perform p1_audit(actor, 'order.discount_default_applied', p_order, jsonb_build_object('type', o.default_discount_type, 'value', o.default_discount_value, 'amount', amt));
end $$;

-- ---- 5. office requests, administrator decides --------------------------------------------------------------------------------------------------------------------------
create or replace function order_discount_request(p_order uuid, p_type text, p_value numeric, p_reason text, p_expected integer) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; t text := upper(btrim(coalesce(p_type, ''))); v numeric := coalesce(p_value, 0); amt numeric; rid uuid;
begin
  if app_role() is distinct from 'OFFICE_STAFF' then raise exception 'only office staff request a discount for approval; an administrator applies it directly' using errcode = '42501'; end if;
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before requesting a discount' using errcode = '55000'; end if;
  if t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  if v <= 0 then raise exception 'enter a discount greater than zero' using errcode = '22023'; end if;
  amt := bill_discount_amount(o.prepared_subtotal, t, v);                                          -- validates the value and the limit against the eligible subtotal
  update order_discount_requests set status = 'SUPERSEDED', decided_at = now(), decision_note = 'replaced by a newer request' where order_id = p_order and status = 'PENDING';
  insert into order_discount_requests (order_id, requested_by, discount_type, discount_value, requested_amount, reason, billing_rev)
  values (p_order, actor, t, v, amt, nullif(btrim(coalesce(p_reason, '')), ''), o.billing_rev) returning id into rid;
  perform p1_audit(actor, 'order.discount_requested', p_order, jsonb_build_object('requestId', rid, 'type', t, 'value', v, 'amount', amt, 'reason', nullif(btrim(coalesce(p_reason, '')), '')));
  return rid;
end $$;

-- returns APPROVED, REJECTED or STALE (the order changed after the request: the request is closed and must be made again)
create or replace function order_discount_decide(p_request uuid, p_approve boolean, p_note text) returns text language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r order_discount_requests%rowtype; o orders%rowtype; amt numeric; note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if app_role() is distinct from 'ADMIN' then raise exception 'only an administrator decides a discount request' using errcode = '42501'; end if;
  select * into r from order_discount_requests where id = p_request for update;
  if not found then raise exception 'discount request not found' using errcode = 'P0002'; end if;
  if r.status <> 'PENDING' then raise exception 'this discount request was already decided' using errcode = '55000'; end if;
  if not coalesce(p_approve, false) and (note is null or length(note) < 3) then raise exception 'give a reason for rejecting the discount' using errcode = '22023'; end if;
  o := p1_lock_order(r.order_id, null);
  if o.billing_rev <> r.billing_rev or o.preparation_status is distinct from 'PREPARED' then
    update order_discount_requests set status = 'SUPERSEDED', decided_by = actor, decided_at = now(), decision_note = 'the order changed after the request' where id = p_request;
    perform p1_audit(actor, 'order.discount_request_stale', r.order_id, jsonb_build_object('requestId', p_request));
    return 'STALE';
  end if;
  if not coalesce(p_approve, false) then
    update order_discount_requests set status = 'REJECTED', decided_by = actor, decided_at = now(), decision_note = note where id = p_request;
    perform p1_audit(actor, 'order.discount_rejected', r.order_id, jsonb_build_object('requestId', p_request, 'reason', note));
    return 'REJECTED';
  end if;
  amt := bill_discount_amount(o.prepared_subtotal, r.discount_type, r.discount_value);              -- recomputed: the stored request amount is never trusted
  update order_billing_internal set draft_discount_type = r.discount_type, draft_discount_value = r.discount_value, draft_discount_amount = amt, discount_reason = r.reason,
         discount_applied_by = r.requested_by, discount_applied_at = r.created_at, discount_confirmed_by = actor, discount_confirmed_at = now(), updated_at = now() where order_id = r.order_id;
  update orders set discount_type = r.discount_type, discount_value = r.discount_value, discount_amount = amt, final_amount = round(o.prepared_subtotal - amt, 0),
         billing_rev = billing_rev + 1, discount_confirmed_rev = billing_rev + 1 where id = r.order_id;
  update order_discount_requests set status = 'APPROVED', decided_by = actor, decided_at = now(), decision_note = note, applied_amount = amt where id = p_request;
  perform p1_audit(actor, 'order.discount_approved', r.order_id, jsonb_build_object('requestId', p_request, 'type', r.discount_type, 'value', r.discount_value, 'amount', amt, 'finalAmount', round(o.prepared_subtotal - amt, 0)));
  return 'APPROVED';
end $$;

revoke all on function orders_default_discount_snapshot(), order_discount_apply_default(uuid, integer), order_discount_request(uuid, text, numeric, text, integer), order_discount_decide(uuid, boolean, text) from public;
grant execute on function order_discount_apply_default(uuid, integer), order_discount_request(uuid, text, numeric, text, integer), order_discount_decide(uuid, boolean, text) to inaivo_app;

-- ---- 6. the customer picker also shows and searches the customer ID (customer code) -------------------------------------------------------------------------------
drop function if exists order_customer_picker(text, integer);
create or replace function order_customer_picker(p_search text default null, p_limit integer default 100) returns table (id uuid, customer_code text, shop_name text, owner_name text, city text, phone text)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $p$
declare q text := nullif(btrim(coalesce(p_search, '')), '');
begin
  if app_user_id() is null or app_role() not in ('ADMIN', 'OFFICE_STAFF', 'SALESMAN') then raise exception 'only agency staff and salesmen can choose a customer for an order' using errcode = '42501'; end if;
  return query select c.id, c.customer_code::text, c.shop_name::text, c.owner_name::text, c.city::text, c.phone::text from customers c
   where c.status = 'ACTIVE' and (app_role() <> 'SALESMAN' or app_salesman_has_customer(c.id))      -- a salesman is offered only the customers on routes he works (the assignment policy)
     and (q is null or c.customer_code ilike '%' || q || '%' or c.shop_name ilike '%' || q || '%' or c.owner_name ilike '%' || q || '%' or c.phone ilike '%' || q || '%')
   order by c.shop_name limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $p$;
revoke all on function order_customer_picker(text, integer) from public;
grant execute on function order_customer_picker(text, integer) to inaivo_app;
