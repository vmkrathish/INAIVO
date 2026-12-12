-- 0045 down: remove the settings validation trigger and restore the 0044 delivery notifier. Stored setting values are kept.
drop trigger if exists trg_app_settings_validate on app_settings;
drop function if exists app_settings_validate();
create or replace function delivery_notify_staff(p_delivery uuid, p_type text, p_title text, p_body text, p_dedupe text) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  insert into notifications (recipient_user_id, title, body, notification_type, reference_type, reference_id, dedupe_key)
  select u.id, p_title, p_body, p_type, 'DELIVERY', p_delivery, p_dedupe from users u where u.role in ('ADMIN','OFFICE_STAFF') and u.status = 'ACTIVE'
  on conflict do nothing
$$;
