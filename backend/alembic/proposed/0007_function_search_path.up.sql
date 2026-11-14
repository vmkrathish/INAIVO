-- Part 7 (PROPOSED, not yet applied to Supabase): fixed search_path on INAIVO functions that read tables, and qualified references.
--
-- Why: a function without a fixed search_path resolves unqualified table names through the CALLING session's path, and the temporary
-- schema (pg_temp) is searched first for tables. The runtime role holds TEMPORARY (inherited from PUBLIC), so a session could create
-- `temp table status_transitions` / `invoice_acknowledgements` and make a rule trigger read ITS table instead of the real one.
-- tests/test_search_path.py demonstrates the bypass on 0005 and its absence after this migration.
--
-- Not pinned on purpose: app_user_id, app_role, app_flag, app_is_staff, app_is_admin. They are tiny SQL functions inside every RLS
-- policy; a SET clause stops PostgreSQL inlining them (measured: a 300,000-row staff query went from 60 ms to 2.3-6 s). They touch only
-- pg_catalog built-ins and (after this migration) schema-qualified helpers, so there is no table or function to shadow.

-- 1. qualify references inside the helpers that stay inlinable
create or replace function app_is_staff() returns boolean language sql stable as $$ select public.app_role() in ('ADMIN','OFFICE_STAFF') $$;
create or replace function app_is_admin() returns boolean language sql stable as $$ select public.app_role() = 'ADMIN' $$;

-- 2. qualify the dynamic SQL in guard_decided_children (the table name comes from a trigger argument)
create or replace function guard_decided_children() returns trigger language plpgsql as $$
declare fk uuid := coalesce(nullif(to_jsonb(new) ->> tg_argv[1], ''), to_jsonb(old) ->> tg_argv[1])::uuid; st text;
begin
  if current_user <> 'inaivo_app' then return coalesce(new, old); end if;
  execute format('select %I::text from public.%I where id = $1', tg_argv[2], tg_argv[0]) into st using fk;
  if st is distinct from tg_argv[3] then raise exception '% is no longer editable (status %)', tg_argv[0], st using errcode = '55000'; end if;
  return coalesce(new, old);
end $$;

-- 3. pin the search_path of every INAIVO function that reads tables (the SECURITY DEFINER ones are already pinned)
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
             and p.proname not in ('app_user_id', 'app_role', 'app_flag', 'app_is_staff', 'app_is_admin')
             and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
             and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%') loop
    execute format('alter function %s set search_path = public, pg_temp', f.sig);
  end loop;
end $$;
