-- Rollback of 0039: restores the old seed name on the same row (same id guard).
update stock_locations
   set name = '[DEMO] Main godown'
 where id = 'e603fd3f-8eaf-4013-ac5e-f58bb784e632'
   and name = 'Main Godown'
   and location_type = 'GODOWN'
   and not exists (select 1 from stock_locations x where x.name = '[DEMO] Main godown');
