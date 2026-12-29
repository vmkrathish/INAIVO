-- Live "is this name or phone already used?" check while a shop is being created or edited. Read only. Looks across every shop (and waiting requests),
-- which row-level security would hide from a salesman, so it returns only names, cities and yes/no answers. Staff roles only.
create or replace function customer_name_check(p_shop text, p_phone text, p_user uuid, p_request uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare typed text; base text; shown text; taken boolean := false; nxt int; found jsonb := '[]'::jsonb; used boolean := false;
begin
  if app_user_id() is null or coalesce(app_role(), '') not in ('ADMIN', 'OFFICE_STAFF', 'SALESMAN') then raise exception 'not allowed' using errcode = '42501'; end if;
  typed := lower(btrim(regexp_replace(coalesce(p_shop, ''), '\s+', ' ', 'g')));
  if typed <> '' then
    base := btrim(regexp_replace(typed, '\s*[0-9]+$', ''));
    if base = '' then base := typed; end if;
    with names as (
      select shop_name::text as n, city::text as city, false as pending from customers where p_user is null or user_id <> p_user
      union all
      select shop_name::text, city::text, true from customer_requests where request_type = 'NEW_CUSTOMER' and status = 'PENDING' and (p_request is null or id <> p_request)
    ), k as (select n, city, pending, lower(btrim(regexp_replace(n, '\s+', ' ', 'g'))) as key from names)
    select coalesce(bool_or(key = typed), false),
           max(case when left(key, length(base)) = base and substr(key, length(base) + 1) ~ '^ ?[0-9]{0,6}$' then coalesce(nullif(btrim(substr(key, length(base) + 1)), '')::int, 1) end),
           coalesce((select jsonb_agg(jsonb_build_object('shopName', m.n, 'city', m.city, 'pending', m.pending))
                     from (select n, city, pending from k where key = typed or (length(base) >= 3 and strpos(key, base) > 0) order by (key = typed) desc, key limit 8) m), '[]'::jsonb)
      into taken, nxt, found from k;
    if taken then
      shown := btrim(regexp_replace(btrim(regexp_replace(p_shop, '\s+', ' ', 'g')), '\s*[0-9]+$', ''));
      if shown = '' then shown := btrim(p_shop); end if;
    end if;
  end if;
  if coalesce(p_phone, '') <> '' then
    used := exists (select 1 from users where phone = p_phone and (p_user is null or id <> p_user))
         or exists (select 1 from customer_requests where phone = p_phone and request_type = 'NEW_CUSTOMER' and status = 'PENDING' and (p_request is null or id <> p_request));
  end if;
  return jsonb_build_object('nameTaken', taken, 'suggestion', case when taken then shown || ' ' || (coalesce(nxt, 1) + 1) end, 'matches', found, 'phoneTaken', used);
end $$;
revoke all on function customer_name_check(text, text, uuid, uuid) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function customer_name_check(text, text, uuid, uuid) from anon, authenticated; end if;
end $$;
grant execute on function customer_name_check(text, text, uuid, uuid) to inaivo_app;
