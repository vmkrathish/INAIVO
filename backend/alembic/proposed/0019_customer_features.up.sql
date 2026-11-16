-- 0019_customer_features (PROPOSED until applied by the owner's script; additive and safe for existing rows).
-- 1. A customer may now ask for a product whose retail price the agency has not approved yet. Such an order line keeps NULL price / total until the agency prices it
--    (the app fills it from the approved price when the order is confirmed or invoiced). invoice_items.unit_price stays NOT NULL, so an unpriced line can never be invoiced.
-- 2. users.avatar_file_id: the person's own profile photo (a file_assets row in the private user-avatars bucket). Nothing else about users changes.
alter table order_items alter column unit_price drop not null;
alter table order_items alter column line_total drop not null;
alter table users add column if not exists avatar_file_id uuid references file_assets(id);
create index if not exists ix_users_avatar_file on users (avatar_file_id) where avatar_file_id is not null;
-- A person can remove their own replaced / removed profile photo (and only a photo): the application cleans up the old picture after saving the new one.
drop policy if exists own_avatar_delete on file_assets;
create policy own_avatar_delete on file_assets for delete to inaivo_app using (owner_user_id = app_user_id() and bucket_name = 'user-avatars');
