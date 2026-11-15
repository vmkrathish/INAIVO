-- 0017_upi_payee_name (PROPOSED, not applied anywhere but local scratch databases).
-- Additive and independent of the invoice tables: one nullable column on the existing single agency_profile row, plus the SRS Agency payee name.
-- It never inserts a row, never overwrites a payee name the administrator has already saved, and touches no other column.
alter table agency_profile add column if not exists upi_payee_name varchar(100);
update agency_profile set upi_payee_name = 'Kumar' where id = 1 and (upi_payee_name is null or btrim(upi_payee_name) = '');
