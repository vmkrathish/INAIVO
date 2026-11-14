-- Part 5: the trigger-guard functions created after the revoke step in 0003 still carried PUBLIC execute, which Supabase's anon and
-- authenticated roles inherit. Revoke it for every INAIVO function (Supabase's own rls_auto_enable and extension functions are untouched).
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') loop
    execute format('revoke all on function %s from public', f.sig);
    execute format('grant execute on function %s to inaivo_app', f.sig);
  end loop;
end $$;
-- functions created by later migrations start without PUBLIC execute
alter default privileges in schema public revoke execute on functions from public;
