-- OPTIONAL, owner's decision, NOT part of any migration: Supabase's own rls_auto_enable() (the function behind the "automatically enable RLS"
-- event trigger) can be executed by anon and authenticated, which Supabase's linter flags (0028/0029). It returns event_trigger, is pinned to
-- search_path = pg_catalog and can only enable row-level security, so the practical risk is nil, but revoking is the documented remediation.
-- EXECUTE is only checked when an event trigger is CREATED, so revoking does not stop the trigger from firing: this was proven in an
-- always-aborted transaction (a new table still received row-level security). Re-run this if you ever toggle the dashboard's
-- "Automatically enable RLS" setting, because recreating the function restores the default grants.
revoke execute on function public.rls_auto_enable() from public, anon, authenticated;
