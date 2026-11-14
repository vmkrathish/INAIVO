drop trigger if exists trg_last_admin on users;
drop function if exists guard_last_admin();
alter table product_prices drop column if exists pieces_per_case;
alter table product_prices drop column if exists piece_mrp;
alter table users drop column if exists password_changed_at;
alter table users drop column if exists must_change_password;
drop function if exists revoke_user_sessions(uuid, uuid);
drop function if exists resubmit_product(uuid);
alter table agency_profile drop column if exists owner_name;
