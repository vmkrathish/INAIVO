-- 0062 up (PROPOSED, NOT APPLIED): the global low-stock warning threshold is 5 to 20 cases.
-- The application already enforces 5-20 when the setting is saved; this makes the database refuse anything else too. Replaces ONLY the body of app_settings_validate()
-- (the 0045 trigger keeps its name and wiring); the single changed rule is the range of 'inventory.low_stock_cases' (was 1-100000). No stored value is rewritten:
-- a value saved earlier outside 5-20 stays as it is, is ignored by the application (the built-in default of 10 cases applies) and is rejected the next time it is saved.
-- Products' own thresholds (products.low_stock_pieces) are unaffected.

create or replace function app_settings_validate() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare v jsonb := new.setting_value; k text := new.setting_key; t text; n numeric; d jsonb;
begin
  if jsonb_typeof(v) = 'null' then return new; end if;   -- JSON null means 'not set': the default applies (app_setting() reads it that way)
  if k in ('delivery.stock_posting', 'payments.upi_reference_required', 'payments.office_verification_required', 'notifications.delivery_failed', 'notifications.delivery_review', 'notifications.delivery_reminder') then
    if jsonb_typeof(v) <> 'boolean' then raise exception 'Setting % must be true or false', k using errcode = '22023'; end if;
  elsif k in ('delivery.max_attempts', 'delivery.review_extra_attempts', 'reminders.interval_hours', 'reminders.max_repeats', 'inventory.low_stock_cases') then
    if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric <> trunc((v #>> '{}')::numeric) then raise exception 'Setting % must be a whole number', k using errcode = '22023'; end if;
    n := (v #>> '{}')::numeric;
    if (k = 'delivery.max_attempts' and (n < 1 or n > 10)) or (k = 'delivery.review_extra_attempts' and (n < 1 or n > 5)) or (k = 'reminders.interval_hours' and (n < 1 or n > 24))
       or (k = 'reminders.max_repeats' and (n < 1 or n > 200)) or (k = 'inventory.low_stock_cases' and (n < 5 or n > 20)) then
      raise exception 'Setting % is outside its allowed range', k using errcode = '22023';
    end if;
  elsif k = 'payments.settlement_shortage_threshold' then
    if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric < 0 or (v #>> '{}')::numeric > 100000 then raise exception 'Setting % must be a rupee amount from 0 to 100000', k using errcode = '22023'; end if;
  elsif k in ('reminders.quiet_start', 'reminders.quiet_end') then
    if jsonb_typeof(v) <> 'string' or (v #>> '{}') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Setting % must be a time as HH:MM', k using errcode = '22023'; end if;
  elsif k = 'reminders.working_days' then
    if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) < 1 or jsonb_array_length(v) > 7 or exists (select 1 from jsonb_array_elements(v) e where jsonb_typeof(e) <> 'number' or (e #>> '{}') !~ '^[1-7]$') then
      raise exception 'Setting % must list working days as numbers 1 (Monday) to 7 (Sunday)', k using errcode = '22023';
    end if;
  elsif k = 'agency.timezone' then
    if jsonb_typeof(v) <> 'string' or not exists (select 1 from pg_timezone_names z where z.name = (v #>> '{}')) then raise exception 'Setting % must be a valid time zone name', k using errcode = '22023'; end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_app_settings_validate on app_settings;
create trigger trg_app_settings_validate before insert or update on app_settings for each row execute function app_settings_validate();
