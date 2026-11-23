-- 0035: admin-managed password reset requests.
-- Additive: two new tables; nothing existing is altered and no row is rewritten.
--
-- password_reset_requests : one row per request a person submits ("I cannot sign in"). An administrator approves or rejects it.
-- password_reset_codes    : the one-time reset code an administrator issues on approval. Only a keyed hash is stored, never the code, never a password.
--
-- Rules the schema enforces:
--   * a person has at most ONE active (PENDING or APPROVED) request at a time        (partial unique index)
--   * a request is COMPLETED only with a completion time; reviewed ones carry reviewer and time (check constraints)
--   * deleting a user removes their requests and codes                                (on delete cascade)
-- Row-level security: the public request / redeem flow runs in the server-side "auth" context; a signed-in person may read only their own requests;
-- only an administrator may list and decide requests. The code table is writable by the auth context and an administrator; the API never returns a hash.

create table password_reset_requests (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references users(id) on delete cascade,
  requested_phone text check (requested_phone is null or requested_phone ~ '^[0-9]{10}$'),
  requested_email text check (requested_email is null or requested_email = lower(requested_email)),
  status          text not null default 'PENDING' check (status in ('PENDING', 'APPROVED', 'REJECTED', 'COMPLETED')),
  requested_at    timestamptz not null default now(),
  reviewed_at     timestamptz,
  reviewed_by     uuid references users(id),
  admin_notes     text check (admin_notes is null or length(admin_notes) <= 500),
  completed_at    timestamptz,
  constraint ck_prr_contact   check (requested_phone is not null or requested_email is not null),
  constraint ck_prr_reviewed  check (status = 'PENDING' or (reviewed_at is not null and reviewed_by is not null)),
  constraint ck_prr_completed check ((status = 'COMPLETED') = (completed_at is not null))
);
create unique index uq_prr_one_active on password_reset_requests (user_id) where status in ('PENDING', 'APPROVED');
create index ix_prr_status on password_reset_requests (status, requested_at desc);
create index ix_prr_user on password_reset_requests (user_id, requested_at desc);

create table password_reset_codes (
  id          uuid primary key default gen_random_uuid(),
  request_id  uuid not null references password_reset_requests(id) on delete cascade,
  code_hash   text not null,
  expires_at  timestamptz not null,
  attempts    integer not null default 0 check (attempts >= 0),
  used_at     timestamptz,
  created_at  timestamptz not null default now(),
  created_by  uuid references users(id)
);
create index ix_prc_request on password_reset_codes (request_id, created_at desc);

alter table password_reset_requests enable row level security;
alter table password_reset_codes enable row level security;

create policy auth_all     on password_reset_requests for all    to inaivo_app using (app_flag('auth')) with check (app_flag('auth'));
create policy own_read     on password_reset_requests for select to inaivo_app using (user_id = app_user_id());
create policy admin_read   on password_reset_requests for select to inaivo_app using (app_is_admin());
create policy admin_update on password_reset_requests for update to inaivo_app using (app_is_admin()) with check (app_is_admin());

create policy auth_all     on password_reset_codes for all    to inaivo_app using (app_flag('auth')) with check (app_flag('auth'));
create policy admin_insert on password_reset_codes for insert to inaivo_app with check (app_is_admin());
create policy admin_read   on password_reset_codes for select to inaivo_app using (app_is_admin());   -- only so the list can show whether a code is still valid; the API never returns the hash
create policy admin_retire on password_reset_codes for update to inaivo_app using (app_is_admin()) with check (app_is_admin());   -- an admin issuing a new code, or rejecting, retires the old one

grant select, insert, update on password_reset_requests to inaivo_app;
grant select, insert, update on password_reset_codes to inaivo_app;

comment on table password_reset_requests is 'Password reset requests submitted from the sign-in page; an administrator verifies the person and approves or rejects. No password is ever stored here.';
comment on table password_reset_codes is 'One-time, short-lived reset codes issued by an administrator on approval. Keyed hash only.';
