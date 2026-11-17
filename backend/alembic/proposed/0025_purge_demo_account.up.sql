-- 0025: permanent removal of ONE leftover demonstration login (0000000101) and the ~20 audit rows that identify it.
-- 0023 could not delete this login: audit_logs.actor_user_id references it and audit_logs is append-only, so it was anonymised instead.
-- The owner has explicitly authorised deleting the account AND those audit rows (Option 2). purge_demo_account() is ADMIN-only, SECURITY DEFINER and
-- restricted to ONE hard-coded user id. It refuses unless ALL hold:
--   * the row is exactly: id 0df9731e-..., phone 0000000101, name '[REMOVED] demo account', role CUSTOMER, status INACTIVE
--   * no customer, and no row in any table other than audit_logs (and the account's own sessions / tokens / identities / notifications) references it
--   * the audit rows selected (actor = the user, entity = the user, or text containing the phone / user id / '[REMOVED] demo account') number exactly p_expected_audit
-- It then deletes the account's own sessions, device tokens, notifications and identities, switches off audit_logs.trg_append_only for the delete of
-- those exact rows only, switches it back on, and deletes the user. Foreign keys stay enforced. The caller's own audit entry is written by the CLI afterwards.
create function purge_demo_account(p_user uuid, p_admin uuid, p_expected_audit int) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c_user constant uuid := '0df9731e-1d7f-47cb-bce4-348a4f5e77c1';
  u users%rowtype; r record; n bigint; k bigint; ids uuid[]; rep jsonb := '{}'::jsonb;
begin
  perform require_admin(p_admin);
  if p_user <> c_user then raise exception 'user % is not the authorised demo account; nothing removed', p_user using errcode = '23514'; end if;
  select * into u from users where id = p_user for update;
  if not found then raise exception 'user % not found', p_user using errcode = 'P0002'; end if;
  if u.phone <> '0000000101' or u.full_name <> '[REMOVED] demo account' or u.role::text <> 'CUSTOMER' or u.status::text <> 'INACTIVE' then
    raise exception 'user % does not match the authorised demo account (phone %, name %, role %, status %); nothing removed', p_user, u.phone, u.full_name, u.role, u.status using errcode = '23514';
  end if;
  for r in
    select c.conrelid::regclass::text as tbl, a.attname::text as col
      from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'users'::regclass
       and c.conrelid::regclass::text not in ('audit_logs', 'refresh_tokens', 'device_tokens', 'notifications', 'user_identities')
  loop
    execute format('select count(*) from %s where %I = $1', r.tbl, r.col) into n using p_user;
    if n > 0 then raise exception 'user % is referenced by % row(s) in %; nothing removed', p_user, n, r.tbl using errcode = '23503'; end if;
  end loop;
  select coalesce(array_agg(id), '{}') into ids from audit_logs a
   where a.actor_user_id = p_user or a.entity_id = p_user
      or to_jsonb(a)::text ilike '%0000000101%' or to_jsonb(a)::text ilike '%' || p_user::text || '%' or to_jsonb(a)::text ilike '%[REMOVED] demo account%'
      or to_jsonb(a)::text ilike '%demo account%';
  if coalesce(array_length(ids, 1), 0) <> p_expected_audit then
    raise exception 'expected % audit rows for this account, found %; nothing removed', p_expected_audit, coalesce(array_length(ids, 1), 0) using errcode = '23514';
  end if;
  set constraints all immediate;
  delete from refresh_tokens where user_id = p_user;       get diagnostics k = row_count; rep := rep || jsonb_build_object('refresh_tokens', k);
  delete from device_tokens where user_id = p_user;        get diagnostics k = row_count; rep := rep || jsonb_build_object('device_tokens', k);
  delete from notifications where recipient_user_id = p_user; get diagnostics k = row_count; rep := rep || jsonb_build_object('notifications', k);
  delete from user_identities where user_id = p_user;      get diagnostics k = row_count; rep := rep || jsonb_build_object('user_identities', k);
  alter table audit_logs disable trigger trg_append_only;
  delete from audit_logs where id = any(ids);              get diagnostics k = row_count; rep := rep || jsonb_build_object('audit_logs', k);
  alter table audit_logs enable trigger trg_append_only;
  -- the users audit trigger would write a NEW row naming the phone and id on delete: it is switched off for this one delete so no new footprint is created
  alter table users disable trigger trg_audit_ins;
  delete from users where id = p_user;                     get diagnostics k = row_count; rep := rep || jsonb_build_object('users', k);
  alter table users enable trigger trg_audit_ins;
  set constraints all immediate;
  return rep;
end $$;
revoke all on function purge_demo_account(uuid, uuid, int) from public;
grant execute on function purge_demo_account(uuid, uuid, int) to inaivo_app;
