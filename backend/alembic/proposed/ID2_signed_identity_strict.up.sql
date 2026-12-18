-- ID2 (phase B) - signed identity ONLY. Apply after every connection path sends a signed context (see the rollout notes) and ID1 has soaked.
-- identity_ctx() loses its compatibility branch: no app.ctx, or an invalid one, means anonymous. app.role / app.user_id / app.auth / app.worker are ignored for good.
do $$ begin
  if to_regclass('public.identity_config') is null or to_regprocedure('public.identity_ctx()') is null then raise exception 'ID1 must be applied first'; end if;
  if not exists (select 1 from identity_keys where revoked_at is null) then raise exception 'no active identity key is installed: refusing to go strict'; end if;
end $$;
update identity_config set mode = 'strict', updated_at = now();

create or replace function identity_ctx(out uid uuid, out role text, out auth boolean, out worker boolean)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  raw    text := current_setting('app.ctx', true);
  v      record;
begin
  uid := null; role := null; auth := false; worker := false;
  if raw is null or raw = '' then return; end if;
    select * into v from identity_verify(raw);
    if v.nonce is null then return; end if;
    if not exists (select 1 from identity_nonce n where n.nonce = v.nonce and n.xid = pg_current_xact_id_if_assigned()) then return; end if;   -- not claimed by THIS transaction
    uid := v.uid; role := v.role; auth := v.auth; worker := v.worker;
end $$;
