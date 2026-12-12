-- Proves that migration 0048 (EXECUTE on rls_auto_enable() revoked from PUBLIC, anon, authenticated, inaivo_app) does NOT stop Supabase's "automatically enable RLS"
-- event trigger from working. Needs a SUPERUSER (event triggers can only be created by one) and a DISPOSABLE database: run it only on a throw-away local database, e.g.
--   psql -d <disposable_db> -v ON_ERROR_STOP=1 -f scripts/verify_event_trigger_rls.sql
-- Everything runs in one transaction that is rolled back; success is the notice "EVENT_TRIGGER_OK".
begin;
create role evt_probe nologin;
grant create, usage on schema public to evt_probe;
create function public.rls_auto_enable() returns event_trigger language plpgsql security definer set search_path to 'pg_catalog' as $f$
declare cmd record; tbl name;
begin
  for cmd in select * from pg_event_trigger_ddl_commands() where command_tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') and object_type in ('table', 'partitioned table') loop
    if cmd.schema_name = 'public' then
      select c.relname into tbl from pg_catalog.pg_class c where c.oid = cmd.objid;
      execute format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
    end if;
  end loop;
end $f$;
create event trigger ensure_rls on ddl_command_end execute function public.rls_auto_enable();
grant execute on function public.rls_auto_enable() to public;                       -- production's state today
\ir ../alembic/proposed/0048_revoke_rls_auto_enable_execute.up.sql
do $t$
declare ok boolean; can boolean;
begin
  select has_function_privilege('evt_probe', 'public.rls_auto_enable()'::regprocedure, 'execute') into can;
  if can then raise exception 'EVENT_TRIGGER_FAILED: evt_probe still has EXECUTE'; end if;
  set local role evt_probe;                                                          -- a role without EXECUTE creates a table: the trigger must still fire
  create table public.evt_probe_table (a int);
  reset role;
  select relrowsecurity into ok from pg_class where oid = 'public.evt_probe_table'::regclass;
  if not ok then raise exception 'EVENT_TRIGGER_FAILED: RLS was not enabled on a new table'; end if;
  raise notice 'EVENT_TRIGGER_OK: a role without EXECUTE created a table and the event trigger still enabled RLS on it';
end $t$;
rollback;
