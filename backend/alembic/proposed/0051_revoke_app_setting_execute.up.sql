-- 0051 up (PROPOSED, not applied to production): stop the runtime role calling app_setting(text, jsonb) directly.
-- WHY: app_setting() is SECURITY DEFINER and reads ANY key of app_settings without an actor check. The table itself is readable by staff only (policy staff_read; the
-- tests assert that salesmen and customers cannot even read settings), but a SALESMAN or CUSTOMER session running SQL as inaivo_app could read any setting through the function.
-- Nothing is lost: no API route, view, policy or invoker-rights function calls it (the application reads settings straight from the table under RLS); only other SECURITY DEFINER
-- functions use it (delivery_setting_int, the delivery and order reminder runners, delivery_record, the notification helpers), and those run as the owner, who keeps EXECUTE.
-- Safe to re-run; a no-op where the function does not exist.
do $acl$
declare f regprocedure := to_regprocedure('public.app_setting(text, jsonb)');
begin
  if f is null then return; end if;
  execute format('revoke all on function %s from public', f);
  if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('revoke all on function %s from inaivo_app', f); end if;
end $acl$;
