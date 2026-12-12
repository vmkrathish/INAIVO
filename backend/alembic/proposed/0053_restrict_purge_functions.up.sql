-- 0053_restrict_purge_functions (PROPOSED: not applied to production; waits for the owner's approval).
-- Closes the runtime exposure of the permanent-removal ("purge") functions: purge_inactive_product, purge_demo_customer, purge_catalogue_product, purge_demo_account,
-- purge_demo_invoice_audit (and any later purge_* function). They are SECURITY DEFINER, run as the table owner, switch OFF the append-only / no-delete triggers while they work, and
-- were executable by the runtime role inaivo_app (and by Supabase's service_role through the default privileges).
--
-- Why EXECUTE is the boundary and not require_admin():
--   require_admin(p_user) only compares two SESSION SETTINGS (app.role = 'ADMIN', app.user_id = p_user). Any session that can run SQL as inaivo_app can set both with set_config()
--   and does not need a real administrator: the user id is not even looked up. (Demonstrated on a disposable database: a forged context with a random uuid deleted append-only audit rows.)
--   The same settings drive row-level security, so for ordinary requests they are the application's identity channel; for a function that bypasses the audit protections they are not enough.
--   A GRANT is checked by PostgreSQL against the real login role and cannot be changed from inside a session.
--
-- What this does: revokes EXECUTE on every public.purge_* function from PUBLIC, anon, authenticated, service_role and inaivo_app. The owner (the migration / maintenance login) keeps it.
-- What it does NOT do: change any function body, any table, any row, any trigger, or require_admin(). The administrator check inside the functions stays as a second factor.
-- service_role: traced in the repository: it is used only as the Storage HTTP key (storage/supabase.py) and never as a database role by the application, the CLI or the tests, so no workflow depends on it.
-- Break-glass (owner-controlled): see alembic/proposed/README.md, "Purge functions". In short: connect with the OWNER connection (MIGRATION_DATABASE_URL), set the context of a real active
--   administrator in one transaction, call the purge function, verify, commit. The runtime login can no longer do it.
-- Idempotent. Re-run it after any re-run of 0020, 0023, 0024, 0025 or 0026 (each of those grants EXECUTE to inaivo_app again).
do $mig$
declare f regprocedure; r text;
begin
  for f in select p.oid::regprocedure from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname like 'purge\_%' escape '\' loop
    execute format('revoke all on function %s from public', f);
    foreach r in array array['anon', 'authenticated', 'service_role', 'inaivo_app'] loop
      if exists (select 1 from pg_roles where rolname = r) then execute format('revoke all on function %s from %I', f, r); end if;
    end loop;
  end loop;
end $mig$;
