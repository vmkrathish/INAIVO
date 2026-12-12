-- 0050 down: give the runtime role EXECUTE on invoice_customer_outstanding(uuid, uuid) again (the state 0015 created).
-- SECURITY IMPLICATION: after this down, any session running SQL as inaivo_app (a compromised backend, SQL injection, a leaked runtime credential) can read any
-- customer's outstanding balance by passing that customer's id, bypassing row-level security. Only roll back if an unexpected caller of the function appears.
do $acl$
declare f regprocedure := to_regprocedure('public.invoice_customer_outstanding(uuid, uuid)');
begin
  if f is null then return; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('grant execute on function %s to inaivo_app', f); end if;
end $acl$;
