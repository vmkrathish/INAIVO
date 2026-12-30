drop policy if exists complaint_read on file_assets;
drop trigger if exists complaint_message_guard on complaint_updates;
drop function if exists complaint_message_guard();
drop index if exists ix_complaint_updates_complaint;
alter table complaint_updates drop column if exists from_office;
alter table complaint_updates drop column if exists photo_ids;
alter table complaints drop column if exists product_id;
