-- ID1 rollback: back to the settings-based identity. Run ID2.down first if ID2 was applied. Owner only.
-- Returns the original function bodies exactly; the backend keeps working because it sends the old settings whenever no signing key is configured.
create or replace function app_user_id() returns uuid language sql stable set search_path to 'public', 'pg_temp' as $$ select nullif(current_setting('app.user_id', true), '')::uuid $$;
create or replace function app_role()    returns text language sql stable set search_path to 'public', 'pg_temp' as $$ select nullif(current_setting('app.role', true), '') $$;
create or replace function app_flag(f text) returns boolean language sql stable set search_path to 'public', 'pg_temp' as $$ select coalesce(current_setting('app.' || f, true), '') = 'on' $$;
drop function if exists identity_key_install(int, text);
drop function if exists identity_key_revoke(int);
drop function if exists identity_ctx();
drop function if exists identity_claim(text);
drop function if exists identity_verify(text);
drop table if exists identity_nonce;
drop table if exists identity_keys;
drop table if exists identity_config;
