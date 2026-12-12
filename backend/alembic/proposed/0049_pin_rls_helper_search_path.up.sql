-- 0049 up (PROPOSED, not applied to production): fix the search_path of the five RLS helper functions that Supabase's linter reports as mutable
-- (function_search_path_mutable): app_role, app_is_admin, app_is_staff, app_user_id, app_flag.
-- They are SECURITY INVOKER, STABLE, read only session settings (current_setting) and call one another; none reads a table. Their bodies are unchanged: only the
-- function setting is added, so a caller can no longer redirect the operators, casts or current_setting they use by choosing its own search_path.
-- COST (measured on a disposable database; see README.md): a function with a SET clause is not inlined by the planner, so a policy that calls a helper per row costs roughly
-- 3 microseconds more per row (1,000,000 rows: 93 ms -> 3.0 s in a disposable database). Production tables are tiny today; see the README before applying.
-- pg_catalog is always searched first, so these resolve exactly as before; 'public, pg_temp' matches every other INAIVO function.
do $pin$
declare f text;
begin
  foreach f in array array['app_role()', 'app_is_admin()', 'app_is_staff()', 'app_user_id()', 'app_flag(text)'] loop
    if to_regprocedure('public.' || f) is not null then
      execute format('alter function public.%s set search_path = public, pg_temp', f);
    end if;
  end loop;
end $pin$;
