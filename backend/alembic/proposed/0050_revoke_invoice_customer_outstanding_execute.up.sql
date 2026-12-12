-- 0050 up (PROPOSED, not applied to production): stop the runtime role calling invoice_customer_outstanding(uuid, uuid) directly.
-- WHY: the function is SECURITY DEFINER and takes a customer id with no actor check, so a CUSTOMER session running SQL as inaivo_app could read ANOTHER customer's
-- outstanding balance (measured in a disposable database: another customer's 960.00, while RLS shows that session none of that customer's invoices). It is reachable
-- from no API route and from no policy or view: only other SECURITY DEFINER functions call it (invoice_write_lines, payment_record, payment_verify, and the older
-- invoice issue / payment functions they replaced). Those run as the function owner, who keeps EXECUTE, so every invoice and payment workflow is unchanged.
-- WHAT: EXECUTE is removed from PUBLIC, anon, authenticated and inaivo_app. The owner (and, in Supabase, service_role) keep what they have. Nothing else is touched.
-- Safe to re-run; a no-op where the function does not exist.
do $acl$
declare f regprocedure := to_regprocedure('public.invoice_customer_outstanding(uuid, uuid)');
begin
  if f is null then return; end if;
  execute format('revoke all on function %s from public', f);
  if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('revoke all on function %s from inaivo_app', f); end if;
end $acl$;
