-- Rollback of 0055: deliberately a NO-OP. The five purge functions are NOT recreated here.
-- Why: recreating them would put back SECURITY DEFINER code that disables the append-only audit triggers, with EXECUTE for the runtime role (that is how 0020 and 0023-0026 created them),
-- and the owner has decided they are retired. A rollback must never reopen that exposure by itself.
-- If a purge is ever needed again, it is a new, reviewed change: replay the specific 0020 / 0023-0026 up script on purpose, then run 0053 straight away to revoke EXECUTE from
-- inaivo_app, service_role, anon, authenticated and PUBLIC. What the functions deleted is not restorable by any rollback; only a backup can do that.
do $mig$ begin
  raise notice '0055 rollback: nothing to undo (the purge functions are not recreated; see the header of this file)';
end $mig$;
