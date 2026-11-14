-- Returns the functions to their 0005 state (unpinned). The qualified helper bodies are harmless and are kept.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable' and not p.prosecdef
             and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
             and exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%') loop
    execute format('alter function %s reset search_path', f.sig);
  end loop;
end $$;
