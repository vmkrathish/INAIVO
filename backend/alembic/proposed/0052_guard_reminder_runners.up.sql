-- 0052 up (PROPOSED, not applied to production): put a caller and clock guard in front of delivery_reminders_run(timestamptz) and order_reminders_run(timestamptz).
-- WHY: both are SECURITY DEFINER, global (they act on EVERY customer's deliveries and orders), have no actor check and take a caller-chosen clock. A customer or salesman session
-- running SQL as inaivo_app could create reminders and staff notifications for other customers' orders, and could stamp a reminder ten years ahead so the repeat chain stalls.
-- HOW (no function body is rewritten): each original is RENAMED to <name>_core (same body, same owner, same advisory-lock key, same idempotency) and EXECUTE on the core is
-- removed from the runtime role. A thin wrapper now carries the original name and signature. Called through a runtime login (session_user <> the function owner) it requires
-- a staff request context (app_is_staff()) or the background-worker flag (app_flag('worker'), set by the scheduler endpoint) and a clock within 60 seconds of now().
-- Called by the owner (migrations, tests) or by pg_cron under the owner's login, it behaves exactly as before. The application calls both with now() only, so office, admin
-- and scheduler behaviour is unchanged. No reminder row or notification is read, written or deleted by this migration.
-- TRUST LEVEL: the context is the per-request context the backend sets for every row-level-security decision; the guard is exactly as strong as RLS. The clock window does not depend on
-- the context at all: whoever calls, a reminder can only be created for the current moment.
-- Safe to re-run (self-healing: if an earlier migration re-created the original body over the wrapper, the core is refreshed from it). A no-op where a function does not exist.
-- NOTE: if 0044 / 0046 / 0047 are re-applied after this, re-apply 0052 as well (their CREATE OR REPLACE would put the unguarded body back under the public name).
do $mig$
declare
  n text; orig regprocedure; core regprocedure; wrapper regprocedure; is_wrapper boolean;
begin
  foreach n in array array['delivery_reminders_run', 'order_reminders_run'] loop
    orig := to_regprocedure(format('public.%I(timestamptz)', n));
    if orig is null then continue; end if;
    core := to_regprocedure(format('public.%I(timestamptz)', n || '_core'));
    select position('_core(' in p.prosrc) > 0 into is_wrapper from pg_proc p where p.oid = orig;
    if not is_wrapper then                       -- the public name still holds a real body (first run, or an earlier migration re-created it)
      if core is not null then execute format('drop function %s', core); end if;
      execute format('alter function %s rename to %I', orig, n || '_core');
      core := to_regprocedure(format('public.%I(timestamptz)', n || '_core'));
    end if;
    execute format($f$
      create or replace function public.%1$I(p_now timestamptz default now()) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $b$
      begin
        if session_user <> current_user then     -- a runtime login (inaivo_app), not the owner / a migration / pg_cron
          if not (coalesce(app_is_staff(), false) or coalesce(app_flag('worker'), false)) then
            raise exception 'Only staff or the reminder scheduler may run reminders' using errcode = '42501';
          end if;
          if p_now is null or abs(extract(epoch from (p_now - now()))) > 60 then
            raise exception 'The reminder clock must be the current time' using errcode = '22023';
          end if;
        end if;
        return public.%2$I(p_now);
      end $b$ $f$, n, n || '_core');
    wrapper := to_regprocedure(format('public.%I(timestamptz)', n));
    execute format('revoke all on function %s from public', wrapper);
    execute format('revoke all on function %s from public', core);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', wrapper); execute format('revoke all on function %s from anon', core); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', wrapper); execute format('revoke all on function %s from authenticated', core); end if;
    if exists (select 1 from pg_roles where rolname = 'inaivo_app') then
      execute format('revoke all on function %s from inaivo_app', core);
      execute format('grant execute on function %s to inaivo_app', wrapper);
    end if;
  end loop;
end $mig$;
