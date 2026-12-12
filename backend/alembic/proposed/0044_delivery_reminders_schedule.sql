-- OPTIONAL, NOT part of the migration chain and NOT applied anywhere: schedules the reminder engine with pg_cron on the hosted Supabase project.
-- Run it by hand in the Supabase SQL editor only after the owner approves 0044 for production.
-- pg_cron runs inside the database and is UTC-based; delivery_reminders_run() applies the agency timezone, quiet hours and working days itself, so a plain 30-minute tick is enough.
-- LIMITATION (Free plan): a project with too little database activity for a week is paused, and a paused database runs no cron jobs and does not resume them by itself.
-- Real use (staff and salesmen signing in) counts as activity; a quiet agency should keep a weekly keep-alive request or accept that reminders stop while paused.
create extension if not exists pg_cron;
select cron.unschedule('delivery-reminders') where exists (select 1 from cron.job where jobname = 'delivery-reminders');
select cron.schedule('delivery-reminders', '*/30 * * * *', $$select public.delivery_reminders_run()$$);
-- To remove:  select cron.unschedule('delivery-reminders');
