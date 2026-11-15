-- Reverts 0017. Dropping the column discards the stored payee name (the UPI QR then falls back to the agency display name).
alter table if exists agency_profile drop column if exists upi_payee_name;
