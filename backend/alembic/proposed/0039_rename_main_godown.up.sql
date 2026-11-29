-- 0039_rename_main_godown (PROPOSED: not applied to production; waits for the owner's approval).
-- Renames the ONE stock location "[DEMO] Main godown" to "Main Godown". The row keeps its id, so stock balances, movements, inwards, adjustments and every other
-- reference (all by id) are unchanged. Guarded three ways: matched by the known id AND the old name AND type GODOWN, and skipped when a location already has the new
-- name (name is unique), so it can never create or merge a duplicate. Re-running it is a no-op.
update stock_locations
   set name = 'Main Godown'
 where id = 'e603fd3f-8eaf-4013-ac5e-f58bb784e632'
   and name = '[DEMO] Main godown'
   and location_type = 'GODOWN'
   and not exists (select 1 from stock_locations x where x.name = 'Main Godown');
