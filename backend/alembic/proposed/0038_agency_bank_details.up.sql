-- 0038_agency_bank_details (PROPOSED: not applied to production; waits for the owner's approval).
-- Additive: three nullable columns on the single agency_profile row. No row is inserted, no existing column is touched, and NO bank value is written
-- (the administrator types the values in Agency Profile; verify account number and IFSC against a cheque or passbook first).
-- Existing issued invoices are not rewritten: an invoice PDF reads the live agency profile exactly like the logo, UPI id and declaration already do.
alter table agency_profile add column if not exists bank_name varchar(100);
alter table agency_profile add column if not exists bank_account_number varchar(24);
alter table agency_profile add column if not exists bank_ifsc varchar(11);

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'ck_agency_bank_account_format') then
    alter table agency_profile add constraint ck_agency_bank_account_format check (bank_account_number is null or bank_account_number ~ '^[0-9]{6,24}$');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'ck_agency_bank_ifsc_format') then
    -- RBI format: 4 letters (bank), a literal 0, then 6 letters/digits (branch)
    alter table agency_profile add constraint ck_agency_bank_ifsc_format check (bank_ifsc is null or bank_ifsc ~ '^[A-Z]{4}0[A-Z0-9]{6}$');
  end if;
end $$;

comment on column agency_profile.bank_name is 'Bank printed on invoices (chosen from the bank list or typed by an Admin).';
comment on column agency_profile.bank_account_number is 'Account number printed on invoices. Admin-only to read/write through the agency profile API; never part of the staff agency card.';
comment on column agency_profile.bank_ifsc is 'IFSC printed on invoices, 11 characters (RBI format).';
