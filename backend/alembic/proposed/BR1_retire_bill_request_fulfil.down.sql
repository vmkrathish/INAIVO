-- Rollback of BR1: give inaivo_app execute on bill_request_fulfil back (as 0014 granted it).
grant execute on function bill_request_fulfil(uuid, text, jsonb) to inaivo_app;
