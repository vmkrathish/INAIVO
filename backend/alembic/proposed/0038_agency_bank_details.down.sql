-- Rollback of 0038: removes the three bank columns (and any bank details typed since). Nothing else is touched.
alter table agency_profile drop constraint if exists ck_agency_bank_ifsc_format;
alter table agency_profile drop constraint if exists ck_agency_bank_account_format;
alter table agency_profile drop column if exists bank_ifsc;
alter table agency_profile drop column if exists bank_account_number;
alter table agency_profile drop column if exists bank_name;
