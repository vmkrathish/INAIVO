-- 0055_retire_purge_functions (PROPOSED: not applied to production; waits for the owner's approval).
-- Owner decision (Phase 9): the five permanent-removal functions are retired. Their one-off jobs are finished (production check, 2026-12-06, SELECT only: the demo login, the demo draft-invoice
-- audit rows, the [DEMO] customers and any non-approved product are all gone), nothing in the database calls them, and the application CLI commands that used them were removed in the same change.
--   purge_inactive_product(uuid, uuid)            0020
--   purge_demo_customer(uuid, uuid)               0023
--   purge_catalogue_product(uuid, uuid, text)     0024
--   purge_demo_account(uuid, uuid, int)           0025
--   purge_demo_invoice_audit(uuid)                0026
-- Each was SECURITY DEFINER, owned by the migration owner, and switched off the append-only / no-delete triggers while it ran. Dropping them removes that capability for good, so
-- 0053's revocations no longer have anything to protect once this has run (0053 stays in the chain: it closes the exposure if only 0053 is applied, and on a fresh install replaying 0020-0026).
-- No table, column, row, trigger or grant on any other object is touched. No data is deleted: only the five function definitions are dropped.
-- Idempotent: names are looked up in pg_proc, so a second run finds nothing. Historical migrations 0020-0026 are not edited; replaying one of them re-creates its function, which this
-- script (or 0053) closes again.
do $mig$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
              and p.proname in ('purge_inactive_product', 'purge_demo_customer', 'purge_catalogue_product', 'purge_demo_account', 'purge_demo_invoice_audit') loop
    execute format('drop function %s', f);   -- no CASCADE: if anything still depends on one, the migration stops instead of dropping the dependent
  end loop;
end $mig$;
