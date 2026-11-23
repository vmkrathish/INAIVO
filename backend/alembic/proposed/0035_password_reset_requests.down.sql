-- Rollback of 0035. Drops the reset-request history (requests and codes only; no user, role or password is touched).
drop table if exists password_reset_codes;
drop table if exists password_reset_requests;
