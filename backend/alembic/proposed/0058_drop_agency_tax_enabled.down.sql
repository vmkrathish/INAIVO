-- 0058 down: put the column back with the definition 0001 gave it (boolean not null default true), then set the existing row to false, the value production had when the switch was removed.
-- The application code of this change does not read it, so the value only matters to a rolled-back application and to the 0057 down functions.
alter table public.agency_profile add column if not exists tax_enabled boolean not null default true;
update public.agency_profile set tax_enabled = false;
