drop function if exists dispatch_stock_return(uuid);
alter table order_fulfilments drop column if exists reversed_at;
create or replace function validate_status_transition() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare o text := to_jsonb(old) ->> tg_argv[1]; n text := to_jsonb(new) ->> tg_argv[1];
begin
  if o is distinct from n and not exists (select 1 from status_transitions where entity = tg_argv[0] and from_status = o and to_status = n) then
    raise exception 'illegal % status change % -> %', tg_argv[0], o, n using errcode = '55000';
  end if;
  return new;
end $$;
