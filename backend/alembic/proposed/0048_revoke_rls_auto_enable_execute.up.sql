-- 0048 up (PROPOSED, not applied to production): close Supabase's rls_auto_enable() to every role that has no use for it.
-- Today production grants EXECUTE on public.rls_auto_enable() to PUBLIC (so also anon, authenticated and inaivo_app); Supabase's linter flags it (0028/0029)
-- because /rest/v1/rpc/rls_auto_enable lists it. It returns event_trigger, so PostgreSQL refuses a direct call ("trigger functions can only be called as
-- triggers"); the grant is nevertheless unnecessary. EXECUTE is checked when an event trigger is CREATED, not when it fires, so the "ensure_rls" event trigger keeps
-- enabling row-level security on new tables (proved in tests/test_security_hardening.py and by backend/scripts/verify_event_trigger_rls.sql).
-- Only PUBLIC, anon, authenticated and inaivo_app are touched: the owner and service_role keep what they have. Where the function does not exist (a plain PostgreSQL
-- test database) this does nothing. Re-run it if the dashboard's "Automatically enable RLS" setting is ever toggled, because recreating the function restores the default grants.
do $acl$
begin
  if to_regprocedure('public.rls_auto_enable()') is null then
    return;
  end if;
  revoke all on function public.rls_auto_enable() from public;
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function public.rls_auto_enable() from anon; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then revoke all on function public.rls_auto_enable() from authenticated; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then revoke all on function public.rls_auto_enable() from inaivo_app; end if;
end $acl$;
