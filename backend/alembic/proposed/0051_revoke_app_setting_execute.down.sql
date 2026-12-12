-- 0051 down: give the runtime role EXECUTE on app_setting(text, jsonb) again (the state 0044 created).
-- SECURITY IMPLICATION: after this down, any session running SQL as inaivo_app (including a customer or salesman session) can read any app_settings value by key, bypassing the
-- staff-only row-level security on the table. The values are operational (attempt limits, quiet hours, notification switches, paused-payment switches), not credentials.
do $acl$
declare f regprocedure := to_regprocedure('public.app_setting(text, jsonb)');
begin
  if f is null then return; end if;
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('grant execute on function %s to inaivo_app', f); end if;
end $acl$;
