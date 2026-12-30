-- H1: Help Desk. Builds on the existing (so far unused) complaints / complaint_updates tables. Their row-level security already limits a shop to its own rows.
alter table complaints add column if not exists product_id uuid references products(id);
alter table complaint_updates add column if not exists photo_ids uuid[] not null default '{}';
alter table complaint_updates add column if not exists from_office boolean not null default false;
create index if not exists ix_complaints_product on complaints (product_id);
create index if not exists ix_complaint_updates_complaint on complaint_updates (complaint_id, created_at);

-- who wrote a message is decided by the database, never by the sender; a message may only carry the sender's own unused photos
create or replace function complaint_message_guard() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  new.from_office := coalesce(app_is_staff(), false);
  new.created_at := clock_timestamp();
  if coalesce(array_length(new.photo_ids, 1), 0) > 3 then raise exception 'at most 3 photos' using errcode = '23514'; end if;
  if exists (select 1 from unnest(new.photo_ids) p where not exists (select 1 from file_assets f where f.id = p and f.owner_user_id = new.updated_by
             and f.bucket_name = 'return-evidence' and f.entity_type is null and f.upload_status = 'UPLOADED')) then
    raise exception 'photo not allowed' using errcode = '42501';
  end if;
  if exists (select 1 from complaints c where c.id = new.complaint_id and c.status = 'CLOSED') then raise exception 'query is closed' using errcode = '23514'; end if;
  return new;
end $$;
drop trigger if exists complaint_message_guard on complaint_updates;
create trigger complaint_message_guard before insert on complaint_updates for each row execute function complaint_message_guard();

-- a photo in a message is visible to whoever can see that message (the shop that owns the query, and the office)
drop policy if exists complaint_read on file_assets;
create policy complaint_read on file_assets for select using (bucket_name = 'return-evidence'
  and exists (select 1 from complaint_updates u where u.photo_ids @> array[file_assets.id]));
