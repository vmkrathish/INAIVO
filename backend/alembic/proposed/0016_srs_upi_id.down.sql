-- Reverts 0016 only if the stored value is still exactly the seeded one (an id the administrator has since changed is left alone).
update agency_profile set upi_id = null where id = 1 and upi_id = 'kumarsrs2977@oksbi';
