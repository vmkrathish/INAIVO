-- D2 (proposed, not applied to production): one boolean for "a payment on this invoice is awaiting verification", readable by whoever may see the invoice.
-- Why: payments are row-level protected (a customer may read only their own CONFIRMED payments), so the derived order payment status could never show PENDING_VERIFICATION to a customer.
-- This exposes ONLY that boolean. No amount, method, reference, note, collector or reconciliation detail leaves the function, and no table policy is widened.
create or replace function invoice_has_pending_payment(p_invoice uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select app_role() is not null
     and exists (select 1 from invoices i where i.id = p_invoice
                  and (app_is_staff() or (app_role() = 'CUSTOMER' and i.customer_id = app_customer_id()) or (app_role() = 'SALESMAN' and app_salesman_has_customer(i.customer_id))))
     and exists (select 1 from payments p where p.context_invoice_id = p_invoice and p.status = 'PENDING')
$$;
revoke all on function invoice_has_pending_payment(uuid) from public;
grant execute on function invoice_has_pending_payment(uuid) to inaivo_app;
-- Supabase grants EXECUTE on new public functions to anon/authenticated through default privileges, which "revoke ... from public" does not undo: take them away explicitly where those roles exist (same pattern as P1).
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on function invoice_has_pending_payment(uuid) from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on function invoice_has_pending_payment(uuid) from authenticated'; end if;
end $$;
