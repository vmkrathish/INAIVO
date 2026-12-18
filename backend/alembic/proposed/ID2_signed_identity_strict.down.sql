-- ID2 rollback: reopens the compatibility branch (unsigned settings honoured again) - an emergency step, only if signed contexts break something.
-- Re-apply ID1's identity_ctx() body and set the mode back to compat. Owner only.
update identity_config set mode = 'compat', updated_at = now();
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
