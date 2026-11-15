-- 0016_srs_upi_id (PROPOSED, not applied anywhere but local scratch databases).
-- Requires 0015 (adds agency_profile.upi_id). Data-only: sets the SRS Agencies UPI id on the existing single agency profile row (id = 1).
-- It never inserts a row, never overwrites a UPI id the administrator has already saved, and touches no other column.
update agency_profile set upi_id = 'kumarsrs2977@oksbi' where id = 1 and (upi_id is null or btrim(upi_id) = '');
