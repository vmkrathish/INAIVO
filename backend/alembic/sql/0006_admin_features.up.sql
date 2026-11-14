-- Part 6: administrator features (additive; nothing is dropped or loosened).
--  * users.must_change_password / password_changed_at: temporary and administrator-set passwords must be replaced at first sign-in
--  * product_prices.piece_mrp / pieces_per_case: the MRP and the pieces per case in force when a price was proposed, so history stays a true snapshot
--  * a database-level guard: the last active administrator can never be deactivated, demoted or deleted, whatever the application does
alter table users add column must_change_password boolean not null default false;
alter table users add column password_changed_at timestamptz;

alter table product_prices add column piece_mrp numeric(14,2) check (piece_mrp is null or piece_mrp >= 0);
alter table product_prices add column pieces_per_case integer check (pieces_per_case is null or pieces_per_case >= 1);

create function guard_last_admin() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if old.role = 'ADMIN' and old.status = 'ACTIVE' and (tg_op = 'DELETE' or new.role <> 'ADMIN' or new.status <> 'ACTIVE') then
    if not exists (select 1 from users where role = 'ADMIN' and status = 'ACTIVE' and id <> old.id) then
      raise exception 'at least one active administrator is required' using errcode = '55000';
    end if;
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end $$;
revoke all on function guard_last_admin() from public;   -- a trigger function never needs EXECUTE to fire
-- 0005's schema-scoped ALTER DEFAULT PRIVILEGES could not remove PostgreSQL's global default (EXECUTE for PUBLIC on new functions); this one can.
alter default privileges revoke execute on functions from public;
create trigger trg_last_admin before update or delete on users for each row execute function guard_last_admin();

-- Ending sessions: row-level security lets a user touch only their own session rows. An administrator ending someone else's sessions (deactivation,
-- password reset) and a user ending their other sessions after a password change go through this one narrow function instead of loosening any policy.
create function revoke_user_sessions(p_user uuid, p_except_family uuid default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app_role() is distinct from 'ADMIN' and app_user_id() is distinct from p_user then
    raise exception 'not allowed to end these sessions' using errcode = '42501';
  end if;
  update refresh_tokens set revoked_at = now() where user_id = p_user and revoked_at is null and (p_except_family is null or family_id <> p_except_family);
end $$;
revoke all on function revoke_user_sessions(uuid, uuid) from public;
grant execute on function revoke_user_sessions(uuid, uuid) to inaivo_app;

-- The agency's owner is public agency information (shops and salesmen see it), so it belongs on the agency row, not in administrator-only settings.
alter table agency_profile add column owner_name varchar(150);
update agency_profile set owner_name = (select setting_value #>> '{}' from app_settings where setting_key = 'agency.owner_name') where owner_name is null;

-- Office staff may correct and resubmit a product an administrator rejected. The status guard stops the runtime role from changing `status` itself (correct),
-- so this one narrow transition goes through a function instead of loosening the guard.
create function resubmit_product(p_product uuid) returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app_is_staff() then raise exception 'staff only' using errcode = '42501'; end if;
  update products set status = 'PENDING', rejection_reason = null, updated_by = app_user_id() where id = p_product and status = 'REJECTED';
end $$;
revoke all on function resubmit_product(uuid) from public;
grant execute on function resubmit_product(uuid) to inaivo_app;
