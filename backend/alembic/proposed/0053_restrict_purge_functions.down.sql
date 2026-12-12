-- Rollback of 0053: gives the runtime role (and service_role) EXECUTE on the existing purge functions again, exactly the pre-0053 privileges.
-- SECURITY IMPLICATION: this REOPENS the exposure. After it, any session that can run SQL as inaivo_app can forge the application context (set_config('app.role','ADMIN'), set_config('app.user_id', <any uuid>))
-- and run the purge functions, which delete rows after switching off the append-only / no-delete triggers (audit_logs, stock_movements, stock_inward_items, product_prices ...). Each function still
-- refuses anything that is not its hard-coded target, so the reach is bounded, but it is a bypass of the audit protections. Roll back only to restore the old maintenance procedure temporarily.
do $mig$
declare f regprocedure; r text;
begin
  for f in select p.oid::regprocedure from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.proname like 'purge\_%' escape '\' loop
    foreach r in array array['inaivo_app', 'service_role'] loop
      if exists (select 1 from pg_roles where rolname = r) then execute format('grant execute on function %s to %I', f, r); end if;
    end loop;
  end loop;
end $mig$;
