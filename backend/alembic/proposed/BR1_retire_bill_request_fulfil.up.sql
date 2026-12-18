-- BR1 (PROPOSED, NOT APPLIED): retire the Bill Requests posting path. Revoke-only and reversible: the tables and every historical row stay.
-- The application no longer calls bill_request_fulfil; this stops the database role from calling it directly either.
-- Do NOT apply to production without separate approval.
revoke execute on function bill_request_fulfil(uuid, text, jsonb) from inaivo_app;
