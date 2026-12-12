-- 0045_settings_validation: database-level validation of the operational settings kept in app_settings, and notification preferences for the delivery notifier.  NOT applied to production.
--   * app_settings already exists (admin write / staff read RLS, audit trigger). Nothing is rewritten: no historical record is touched; settings only steer FUTURE behaviour.
--   * app_settings_validate(): a trigger that rejects out-of-range or wrongly typed values for the KNOWN keys (unknown keys such as 'demo_data.v1' are left alone).
--   * delivery_notify_staff() now honours notifications.delivery_failed / delivery_review / delivery_reminder (default true) - the in-app notification is skipped when the admin turned it off.
--     The delivery history and events are written regardless; only the notification row is optional.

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
       or (k = 'reminders.max_repeats' and (n < 1 or n > 200)) or (k = 'inventory.low_stock_cases' and (n < 1 or n > 100000)) then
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

create or replace function delivery_notify_staff(p_delivery uuid, p_type text, p_title text, p_body text, p_dedupe text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
  select u.id, p_title, p_body, p_type, 'DELIVERY', p_delivery, p_dedupe from users u
  where u.role in ('ADMIN','OFFICE_STAFF') and u.status = 'ACTIVE'
    and app_setting(case p_type when 'DELIVERY_FAILED' then 'notifications.delivery_failed' when 'DELIVERY_REVIEW' then 'notifications.delivery_review' when 'DELIVERY_REMINDER' then 'notifications.delivery_reminder' else 'notifications.none' end, 'true'::jsonb) <> 'false'::jsonb
  on conflict do nothing
$$;

-- function privileges (hardening): every function this migration creates or replaces is closed to PUBLIC, anon and authenticated explicitly, so the result does not depend on the
-- project's default privileges or on which role runs the migration. inaivo_app (the FastAPI runtime role) keeps exactly the EXECUTE grants made above; nothing is granted here.
do $acl$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = any (array['app_settings_validate', 'delivery_notify_staff']) loop
    execute format('revoke all on function %s from public', f);
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on function %s from anon', f); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on function %s from authenticated', f); end if;
  end loop;
end $acl$;
