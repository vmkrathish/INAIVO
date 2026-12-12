-- 0058 up (PROPOSED, not applied to production): drop the obsolete column agency_profile.tax_enabled.
-- ORDER: apply only AFTER 0057 and AFTER the application code that no longer reads or writes the column is deployed. Old code selects this column; dropping it first would make the Agency Profile
-- and every invoice screen fail.
-- SAFETY: refuses to run while any function in schema public still mentions tax_enabled (so the order cannot be got wrong). Verified on 2026-12-10: no view, trigger, index, constraint, policy or
-- dependency references the column; production value is false (single row). invoice_items.tax_rate / cgst / sgst / igst, hsn_tax_codes and products.tax_rate are NOT touched: HSN information and
-- every stored invoice amount stay as they are.
do $chk$
declare f text;
begin
  select string_agg(p.proname, ', ') into f from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prokind in ('f', 'p') and pg_get_functiondef(p.oid) ilike '%tax_enabled%';
  if f is not null then raise exception 'cannot drop agency_profile.tax_enabled: still used by %. Apply 0057 first.', f using errcode = '55000'; end if;
end $chk$;
alter table public.agency_profile drop column if exists tax_enabled;
