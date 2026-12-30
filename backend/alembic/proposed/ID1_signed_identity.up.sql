-- ID1 (phase A) - signed database identity. PROPOSED, unnumbered: not applied anywhere but local test databases.
--
-- Problem: the runtime role inaivo_app could write app.role / app.user_id / app.auth / app.worker itself, so any session able to run SQL as that role could
-- become ADMIN. Row-level security and every staff/worker check trusted those settings.
--
-- Fix: the backend signs the request identity with HMAC-SHA256 and sends it as ONE setting, app.ctx:
--     v1.<kid>.<user id|->.<role|->.<auth 0|1>.<worker 0|1>.<expiry epoch>.<nonce>.<hex signature>
-- identity_ctx() (SECURITY DEFINER) recomputes the signature with a key stored in a table that inaivo_app cannot read, and returns the identity only if the
-- signature, the key id, the expiry window and the transaction's own nonce claim all check out. Anything else is anonymous: no error text, no detail.
-- app_role(), app_user_id(), app_flag('auth'|'worker') and so app_is_staff() and every policy and P1 function now go through it.
--
-- Phase A keeps a compatibility branch: with NO app.ctx at all, the old settings are honoured while identity_config.mode = 'compat'. A PRESENT but invalid ctx is
-- never downgraded to the old settings. ID2 (phase B) removes the compatibility branch altogether.
--
-- The key itself is never in this file: identity_key_install(kid, hex) is run once by the owner (backend/scripts/identity_key_install.py).
-- Also closes the payment-status guard that trusted a forgeable flag (app.payment_fn): it now also requires that the statement runs inside a definer function.

create table if not exists identity_keys (
  kid        smallint primary key check (kid > 0 and kid < 10000),
  ipad       bytea not null check (length(ipad) = 64),
  opad       bytea not null check (length(opad) = 64),
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);
create table if not exists identity_config (
  singleton  boolean primary key default true check (singleton),
  mode       text not null check (mode in ('compat', 'strict')),
  updated_at timestamptz not null default now()
);
insert into identity_config (mode) values ('compat') on conflict do nothing;

do $$
declare t text;
begin
  foreach t in array array['identity_keys', 'identity_config'] loop
    execute format('alter table %I enable row level security', t);
    execute format('revoke all on %I from public', t);
    if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute format('revoke all on %I from inaivo_app', t); end if;
    if exists (select 1 from pg_roles where rolname = 'anon') then execute format('revoke all on %I from anon', t); end if;
    if exists (select 1 from pg_roles where rolname = 'authenticated') then execute format('revoke all on %I from authenticated', t); end if;
  end loop;
end $$;

create or replace function identity_verify(p_ctx text, out uid uuid, out role text, out auth boolean, out worker boolean, out nonce text, out exp bigint)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  p      text[];
  ip     bytea;
  op     bytea;
  now_s  numeric;
begin
  uid := null; role := null; auth := false; worker := false; nonce := null; exp := null;
  if p_ctx is null or p_ctx = '' then return; end if;
  p := string_to_array(p_ctx, '.');
  if array_length(p, 1) is distinct from 9 or p[1] <> 'v1' or p[2] !~ '^[0-9]{1,4}$' then return; end if;     -- shape first: nothing else is cast before the signature is proven
  select k.ipad, k.opad into ip, op from identity_keys k where k.kid = p[2]::smallint and k.revoked_at is null;
  if ip is null then return; end if;
  -- compared as hashes of the two hex strings: no early exit on the first differing character
  if sha256(convert_to(encode(sha256(op || sha256(ip || convert_to(left(p_ctx, length(p_ctx) - 65), 'UTF8'))), 'hex'), 'UTF8')) is distinct from sha256(convert_to(p[9], 'UTF8')) then return; end if;
  -- from here the fields were written by the backend, so they can be read as they are
  now_s := extract(epoch from transaction_timestamp());
  if p[7]::numeric < now_s or p[7]::numeric - now_s > 300 then return; end if;                                -- expired, or a lifetime nobody should issue
  uid := nullif(p[3], '-')::uuid; role := nullif(p[4], '-'); auth := p[5] = '1'; worker := p[6] = '1'; exp := p[7]::bigint; nonce := p[8];
end $$;
revoke all on function identity_verify(text) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then
    execute 'revoke all on function identity_verify(text) from inaivo_app';
  end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on function identity_verify(text) from anon';
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'revoke all on function identity_verify(text) from authenticated';
  end if;
end $$;

-- The backend sends, in the SAME statement as set_config('app.ctx', ...): identity_claim(ctx). The claim records the nonce against THIS transaction. identity_ctx() accepts a
-- context only when its nonce was claimed by the transaction that is asking, so a captured context is useless in any other transaction or connection, and a context that was
-- never claimed is useless too. No extra round trip. Only a context with a valid signature can claim, so nobody can fill the table with junk.
create unlogged table if not exists identity_nonce (nonce text primary key, xid xid8 not null, exp bigint not null);
create index if not exists identity_nonce_exp on identity_nonce (exp);
alter table identity_nonce enable row level security;
revoke all on identity_nonce from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute 'revoke all on identity_nonce from inaivo_app'; end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on identity_nonce from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on identity_nonce from authenticated'; end if;
end $$;
create or replace function identity_claim(p_ctx text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v record; n int;
begin
  select * into v from identity_verify(p_ctx);
  if v.nonce is null then raise exception 'identity context rejected' using errcode = '42501'; end if;
  insert into identity_nonce (nonce, xid, exp) values (v.nonce, pg_current_xact_id(), v.exp) on conflict do nothing;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'identity context rejected' using errcode = '42501'; end if;                    -- already claimed: a replay
  if random() < 0.02 then   -- housekeeping: expired rows only; rows another transaction is already removing are skipped, so no request ever waits here
    delete from identity_nonce where nonce in (select nonce from identity_nonce where exp < extract(epoch from now())::bigint - 120 for update skip locked);
  end if;
end $$;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then
    execute 'grant execute on function identity_claim(text) to inaivo_app';
  end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on function identity_claim(text) from anon';
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'revoke all on function identity_claim(text) from authenticated';
  end if;
end $$;

-- The verified identity of this transaction. uid / role are null for anonymous.
create or replace function identity_ctx(out uid uuid, out role text, out auth boolean, out worker boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  raw    text := current_setting('app.ctx', true);
  v      record;
  mode_  text;
begin
  uid := null; role := null; auth := false; worker := false;
  if raw is not null and raw <> '' then
    select * into v from identity_verify(raw);
    if v.nonce is null then return; end if;
    if not exists (select 1 from identity_nonce n where n.nonce = v.nonce and n.xid = pg_current_xact_id_if_assigned()) then return; end if;   -- not claimed by THIS transaction
    uid := v.uid; role := v.role; auth := v.auth; worker := v.worker;
    return;
  end if;
  select mode into mode_ from identity_config;
  if mode_ = 'compat' then                                                  -- phase A only: sessions that do not send a signed context yet
    uid := nullif(current_setting('app.user_id', true), '')::uuid; role := nullif(current_setting('app.role', true), '');
    auth := coalesce(current_setting('app.auth', true), '') = 'on'; worker := coalesce(current_setting('app.worker', true), '') = 'on';
  end if;
end $$;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then
    execute 'grant execute on function identity_ctx() to inaivo_app';
  end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on function identity_ctx() from anon';
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'revoke all on function identity_ctx() from authenticated';
  end if;
end $$;

create or replace function app_user_id() returns uuid language sql stable set search_path to 'public', 'pg_temp' as $$ select uid from identity_ctx() $$;
create or replace function app_role()    returns text language sql stable set search_path to 'public', 'pg_temp' as $$ select role from identity_ctx() $$;
create or replace function app_flag(f text) returns boolean language plpgsql stable set search_path to 'public', 'pg_temp' as $$
begin
  if f = 'auth' then return (select auth from identity_ctx()); end if;
  if f = 'worker' then return (select worker from identity_ctx()); end if;
  -- the payment workflow functions set app.payment_fn inside SECURITY DEFINER code: there current_user is the function owner, never the session user
  if f = 'payment_fn' then return coalesce(current_setting('app.payment_fn', true), '') = 'on' and current_user <> session_user; end if;
  return false;
end $$;

revoke all on function identity_ctx() from public;
revoke all on function identity_claim(text) from public;

-- Owner-only key management. The key (32 bytes, 64 hex) is turned into the two HMAC pads; it is never returned and never logged by these functions.
create or replace function identity_key_install(p_kid int, p_key_hex text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare k bytea; ip bytea := ''::bytea; op bytea := ''::bytea; i int; b int;
begin
  if p_key_hex !~ '^[0-9a-fA-F]{64}$' then raise exception 'the key must be 32 bytes written as 64 hex characters'; end if;
  if exists (select 1 from identity_keys where kid = p_kid) then raise exception 'key id % already exists: install a new id, never replace one', p_kid; end if;
  k := decode(p_key_hex, 'hex');
  for i in 0..63 loop
    b := case when i < 32 then get_byte(k, i) else 0 end;
    ip := ip || set_byte('\x00'::bytea, 0, b # 54);
    op := op || set_byte('\x00'::bytea, 0, b # 92);
  end loop;
  insert into identity_keys (kid, ipad, opad) values (p_kid, ip, op);
end $$;
create or replace function identity_key_revoke(p_kid int) returns void language sql security definer set search_path to 'public', 'pg_temp' as $$
  update identity_keys set revoked_at = now() where kid = p_kid and revoked_at is null $$;
revoke all on function identity_key_install(int, text) from public;
revoke all on function identity_key_revoke(int) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'inaivo_app') then execute 'revoke all on function identity_key_install(int, text) from inaivo_app; revoke all on function identity_key_revoke(int) from inaivo_app'; end if;
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on function identity_key_install(int, text) from anon; revoke all on function identity_key_revoke(int) from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on function identity_key_install(int, text) from authenticated; revoke all on function identity_key_revoke(int) from authenticated'; end if;
end $$;
