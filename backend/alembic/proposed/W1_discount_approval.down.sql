-- Rolls back W1 (PROPOSED, NOT APPLIED). A no-op when W1 was never applied. Restores P1's own discount functions exactly, then removes the request table and the
-- default-discount snapshot. Refuses while any discount request exists (history is not silently destroyed), unless the test-only override inaivo.p1_down_force = 'on' is set.
do $w1$
declare has_requests boolean;
begin
  if to_regprocedure('order_discount_decide(uuid, boolean, text)') is null then return; end if;
  execute 'select exists (select 1 from order_discount_requests)' into has_requests;
  if has_requests and coalesce(current_setting('inaivo.p1_down_force', true), '') <> 'on' then
    raise exception 'W1 rollback refused: discount requests exist; export them first' using errcode = '55000';
  end if;
  execute 'drop function if exists order_discount_decide(uuid, boolean, text)';
  execute 'drop function if exists order_discount_request(uuid, text, numeric, text, integer)';
  execute 'drop function if exists order_discount_apply_default(uuid, integer)';
  execute $f$create or replace function order_discount_set(p_order uuid, p_type text, p_value numeric, p_reason text, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; t text := nullif(upper(btrim(coalesce(p_type, ''))), 'NONE'); v numeric := coalesce(p_value, 0); amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before entering a discount' using errcode = '55000'; end if;
  if t = '' then t := null; end if;
  if t is not null and t not in ('PERCENT', 'FIXED') then raise exception 'the discount type must be PERCENT or FIXED' using errcode = '22023'; end if;
  amt := bill_discount_amount(o.prepared_subtotal, t, v);                                                        -- validates the value and the limit against the eligible subtotal
  if t is not null and v = 0 then t := null; end if;
  update order_billing_internal set draft_discount_type = t, draft_discount_value = case when t is null then null else v end, draft_discount_amount = amt,
         discount_reason = nullif(btrim(coalesce(p_reason, '')), ''), discount_applied_by = actor, discount_applied_at = now(), discount_confirmed_by = null, discount_confirmed_at = null, updated_at = now()
   where order_id = p_order;
  update orders set billing_rev = billing_rev + 1, discount_type = null, discount_value = null, discount_amount = null, final_amount = null, discount_confirmed_rev = null where id = p_order;
  perform p1_audit(actor, 'order.discount_set', p_order, jsonb_build_object('type', t, 'value', case when t is null then null else v end, 'amount', amt, 'reason', nullif(btrim(coalesce(p_reason, '')), '')));
end $$;$f$;
  execute $f$create or replace function order_discount_confirm(p_order uuid, p_expected integer) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; d order_billing_internal%rowtype; amt numeric;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities first' using errcode = '55000'; end if;
  select * into d from order_billing_internal where order_id = p_order;
  amt := bill_discount_amount(o.prepared_subtotal, d.draft_discount_type, d.draft_discount_value);                -- recomputed here: the stored draft amount is never trusted
  update orders set discount_type = d.draft_discount_type, discount_value = d.draft_discount_value, discount_amount = amt, final_amount = round(o.prepared_subtotal - amt, 0),
         billing_rev = billing_rev + 1, discount_confirmed_rev = billing_rev + 1 where id = p_order;
  update order_billing_internal set draft_discount_amount = amt, discount_confirmed_by = actor, discount_confirmed_at = now(), updated_at = now() where order_id = p_order;
  perform p1_audit(actor, 'order.discount_confirmed', p_order, jsonb_build_object('type', d.draft_discount_type, 'value', d.draft_discount_value, 'amount', amt, 'finalAmount', round(o.prepared_subtotal - amt, 0)));
end $$;$f$;
  execute $f$create or replace function order_generate_invoice(p_order uuid, p_expected integer, p_key text default null) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid; known uuid; m text;
begin
  if p_expected is null then raise exception 'the order revision is required' using errcode = '22023'; end if;
  o := p1_lock_order(p_order, p_expected);
  if o.preparation_status is distinct from 'PREPARED' then raise exception 'confirm the prepared quantities before generating the invoice' using errcode = '55000'; end if;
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
end $$;$f$;
  execute 'drop table if exists order_discount_requests';
  execute 'drop trigger if exists trg_orders_default_discount on orders';
  execute 'drop function if exists orders_default_discount_snapshot()';
  execute 'alter table orders drop column if exists default_discount_value, drop column if exists default_discount_type';
  execute 'drop function if exists order_customer_picker(text, integer)';
  execute $f$create or replace function order_customer_picker(p_search text default null, p_limit integer default 100) returns table (id uuid, shop_name text, owner_name text, city text, phone text)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_user_id() is null or app_role() not in ('ADMIN', 'OFFICE_STAFF', 'SALESMAN') then raise exception 'only agency staff and salesmen can choose a customer for an order' using errcode = '42501'; end if;
  return query select c.id, c.shop_name::text, c.owner_name::text, c.city::text, c.phone::text from customers c
   where c.status = 'ACTIVE' and (nullif(btrim(coalesce(p_search, '')), '') is null or c.shop_name ilike '%' || btrim(p_search) || '%' or c.owner_name ilike '%' || btrim(p_search) || '%' or c.phone ilike '%' || btrim(p_search) || '%')
   order by c.shop_name limit least(greatest(coalesce(p_limit, 100), 1), 200);
end $$;$f$;
  execute 'revoke all on function order_customer_picker(text, integer) from public';
  execute 'grant execute on function order_customer_picker(text, integer) to inaivo_app';
end $w1$;
