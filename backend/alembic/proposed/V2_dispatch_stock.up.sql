-- V2 (PROPOSED): a dispatch takes its order goods out of the godown (through order_fulfil); cancelling the dispatch puts them back.
alter table order_fulfilments add column reversed_at timestamptz;

-- One extra way back, open only to dispatch_stock_return (owner context + transaction flag): DELIVERED / PARTIALLY_DELIVERED return to their earlier status.
create or replace function validate_status_transition() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare o text := to_jsonb(old) ->> tg_argv[1]; n text := to_jsonb(new) ->> tg_argv[1];
begin
  if o is distinct from n and not exists (select 1 from status_transitions where entity = tg_argv[0] and from_status = o and to_status = n)
     and not (tg_argv[0] = 'order' and current_user <> 'inaivo_app' and coalesce(current_setting('inaivo.stock_return', true), '') = 'on'
              and o in ('DELIVERED', 'PARTIALLY_DELIVERED') and n in ('PARTIALLY_DELIVERED', 'INVOICED', 'CONFIRMED')) then
    raise exception 'illegal % status change % -> %', tg_argv[0], o, n using errcode = '55000';
  end if;
  return new;
end $$;

create function dispatch_stock_return(p_dispatch uuid) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare actor uuid := app_user_id(); f record; l record; rs stock_reservations%rowtype; m record; done integer := 0; given bigint;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can cancel a dispatch' using errcode = '42501'; end if;
  if not exists (select 1 from route_dispatches where id = p_dispatch and status = 'CANCELLED') then
    raise exception 'stock returns only for a cancelled dispatch' using errcode = '55000'; end if;
  for f in select * from order_fulfilments where client_key like 'dispatch:' || p_dispatch || ':%' and reversed_at is null order by order_id for update loop
    perform 1 from orders where id = f.order_id for update;
    -- goods of this order that already reached a shop are not returned by a cancellation
    select coalesce(sum(x.delivered_quantity_pieces), 0) into given from delivery_items x join deliveries d on d.id = x.delivery_id where d.order_id = f.order_id;
    if given > 0 then continue; end if;
    for l in select order_item_id, pieces from order_fulfilment_items where fulfilment_id = f.id order by order_item_id loop
      select * into rs from stock_reservations where order_item_id = l.order_item_id for update;
      update stock_reservations set consumed_pieces = consumed_pieces - l.pieces, status = 'ACTIVE', updated_at = now() where id = rs.id;
      insert into stock_reservation_events (reservation_id, order_id, event, pieces, note, created_by) values (rs.id, f.order_id, 'RESERVED', l.pieces, 'dispatch cancelled', actor);
      update order_items set fulfilled_pieces = fulfilled_pieces - l.pieces where id = l.order_item_id;
    end loop;
    for m in select product_id, sum(pieces)::bigint as q from order_fulfilment_items where fulfilment_id = f.id group by product_id order by product_id loop
      perform inv_post(m.product_id, f.source_location_id, 'SALE_ORDER_REVERSAL', m.q, 'ORDER_FULFILMENT', f.id, null, actor, null);
    end loop;
    update order_fulfilments set reversed_at = now() where id = f.id;
    perform set_config('inaivo.stock_return', 'on', true);
    update orders set status = case
        when exists (select 1 from order_items where order_id = f.order_id and fulfilled_pieces > 0) then 'PARTIALLY_DELIVERED'
        when exists (select 1 from invoices where order_id = f.order_id and status not in ('DRAFT', 'CANCELLED')) then 'INVOICED'
        else 'CONFIRMED' end
     where id = f.order_id and status in ('DELIVERED', 'PARTIALLY_DELIVERED');
    perform set_config('inaivo.stock_return', 'off', true);
    done := done + 1;
  end loop;
  return done;
end $$;
revoke all on function dispatch_stock_return(uuid) from public;
grant execute on function dispatch_stock_return(uuid) to inaivo_app;
