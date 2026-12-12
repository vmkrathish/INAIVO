-- 0052 down: remove the guard wrappers and give the original runners back their names and the runtime role's EXECUTE (the state 0044 / 0046 / 0047 created).
-- SECURITY IMPLICATION: after this down, any session running SQL as inaivo_app (a customer or salesman session included) can again run both global reminder runners with a caller-chosen
-- clock: it can create reminders and staff notifications for other customers' orders and stamp them far in the future so repeats stall. Roll back only if the guard breaks a legitimate caller.
-- Existing reminder rows and notifications are untouched.
do $mig$
declare
  n text; orig regprocedure; core regprocedure;
begin
  foreach n in array array['delivery_reminders_run', 'order_reminders_run'] loop
    core := to_regprocedure(format('public.%I(timestamptz)', n || '_core'));
    if core is null then continue; end if;                                -- nothing to restore
    orig := to_regprocedure(format('public.%I(timestamptz)', n));
    if orig is not null then execute format('drop function %s', orig); end if;     -- the wrapper
    execute format('alter function %s rename to %I', core, n);
    orig := to_regprocedure(format('public.%I(timestamptz)', n));
    execute format('revoke all on function %s from public', orig);
    if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('grant execute on function %s to inaivo_app', orig); end if;
  end loop;
end $mig$;
