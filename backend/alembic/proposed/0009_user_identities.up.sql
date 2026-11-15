-- Proposed 0009: links an INAIVO user to an external sign-in identity (Google, through Firebase Authentication).
-- Additive: one new table, nothing existing is altered, no row is rewritten. Password login does not read it, so deploying the backend before this
-- migration only disables Google sign-in (the endpoint answers 503); it breaks nothing else.
--
-- Rules the table enforces:
--   * one Google account can be linked to at most one INAIVO user           (unique provider + subject)
--   * one INAIVO user can have at most one Google account                   (unique user + provider)
--   * deleting a user removes their links                                   (on delete cascade)
-- No account is ever created from a link: a row can only point at an existing user.

create table user_identities (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references users(id) on delete cascade,
  provider      text not null check (provider in ('google')),
  subject       text not null check (length(subject) between 1 and 255),   -- Google's stable account id, never the email
  email         text check (email is null or email = lower(email)),        -- the verified email at link time, informational only
  linked_at     timestamptz not null default now(),
  last_login_at timestamptz,
  constraint uq_user_identities_subject unique (provider, subject),
  constraint uq_user_identities_user_provider unique (user_id, provider)
);
create index ix_user_identities_user on user_identities (user_id);

alter table user_identities enable row level security;
-- The sign-in flow (the server-side "auth" context) reads and writes links; a signed-in user may read their own; an administrator may read all.
create policy auth_all   on user_identities for all    to inaivo_app using (app_flag('auth')) with check (app_flag('auth'));
create policy own_read   on user_identities for select to inaivo_app using (user_id = app_user_id());
create policy admin_read on user_identities for select to inaivo_app using (app_is_admin());
grant select, insert, update, delete on user_identities to inaivo_app;

comment on table user_identities is 'External sign-in identities (Google via Firebase) linked to existing INAIVO users. INAIVO still issues its own sessions.';
