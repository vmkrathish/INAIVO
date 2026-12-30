-- Return credit and return inspection.
-- 1) Accepting a return (admin only) records the returned value as a RETURN_CREDIT. It reduces what the shop owes through the normal allocation of money to
--    bills; anything left over comes off the next bill. It is not money collected, so it stays out of collection figures.
-- 2) A return can be assigned to a salesman or office user, who sees only the returns assigned to them and replies on the same return.
alter type payment_method add value if not exists 'RETURN_CREDIT';

alter table returns add column if not exists inspector_id uuid references users(id), add column if not exists assigned_at timestamptz, add column if not exists assigned_by uuid references users(id),
  add column if not exists inspection_result varchar(10) check (inspection_result in ('GOOD', 'BAD')), add column if not exists inspection_note text, add column if not exists inspected_at timestamptz;
create index if not exists ix_returns_inspector on returns (inspector_id);

-- collection figures count money only
create or replace view v_confirmed_payments with (security_invoker = true) as select * from payments where status = 'CONFIRMED' and payment_method::text <> 'RETURN_CREDIT';

-- price per piece actually billed for this order (after discounts); null when the order has no bill
create or replace function return_unit_value(p_order uuid, p_product uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select round(sum(ii.line_total * v.grand_total / nullif(t.lines, 0)) / nullif(sum(ii.quantity_pieces), 0), 4)
    from orders o join invoices i on i.order_id = o.id and i.status in ('ISSUED', 'REVISION_PENDING', 'ACKNOWLEDGED')
    join invoice_versions v on v.id = i.current_version_id join invoice_items ii on ii.invoice_version_id = v.id and ii.product_id = p_product
    cross join lateral (select sum(x.line_total) as lines from invoice_items x where x.invoice_version_id = v.id) t
   where o.id = p_order and (app_is_staff() or o.customer_id = app_customer_id() or app_salesman_has_customer(o.customer_id))
$$;

-- return credit used on one bill (shown on the bill and its PDF)
create or replace function invoice_return_credit(p_invoice uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(a.allocated_amount), 0)::numeric(14,2) from payment_allocations a join payments p on p.id = a.payment_id
    join invoices i on i.id = a.invoice_id
   where a.invoice_id = p_invoice and p.status = 'CONFIRMED' and p.payment_method::text = 'RETURN_CREDIT'
     and (app_user_id() is null or app_is_staff() or i.customer_id = app_customer_id() or app_salesman_has_customer(i.customer_id))
$$;

CREATE OR REPLACE FUNCTION public.return_resolve(p_return uuid, p_decisions jsonb, p_location uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); r returns%rowtype; d record; it return_items%rowtype; oc return_item_outcomes%rowtype; loc uuid; ng int; is_first boolean; ap bigint; cap bigint; ndec int; nitems int; npend int; nrej int; has_oc boolean; credit numeric := 0; value numeric; done int;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can review a return' using errcode = '42501'; end if;
  select * into r from returns where id = p_return for update;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
  if r.status not in ('REQUESTED', 'APPROVED') then raise exception 'this return has already been completed or rejected' using errcode = '55000'; end if;
  is_first := r.status = 'REQUESTED';
  if p_location is not null then
    select id into loc from stock_locations where id = p_location and active;
    if loc is null then raise exception 'that stock location does not exist or is inactive' using errcode = '22023'; end if;
  else
    select count(*) into ng from stock_locations where location_type = 'GODOWN' and active;
    if ng <> 1 then raise exception 'choose where the returned stock is received' using errcode = '22023'; end if;
    select id into loc from stock_locations where location_type = 'GODOWN' and active;
  end if;
  for d in select (x ->> 'itemId')::uuid as item_id, x ->> 'outcome' as outcome, (x ->> 'approvedPieces')::bigint as approved from jsonb_array_elements(p_decisions) x order by 1 loop
    if d.outcome not in ('RESTOCK', 'DAMAGED', 'REJECTED', 'PENDING_INSPECTION') then raise exception 'unknown return outcome' using errcode = '22023'; end if;
    select * into it from return_items where id = d.item_id and return_id = p_return for update;
    if not found then raise exception 'that item is not on this return' using errcode = '22023'; end if;
    select * into oc from return_item_outcomes where return_item_id = it.id;
    has_oc := found;
    if has_oc and oc.outcome <> 'PENDING_INSPECTION' then raise exception 'this item has already been decided' using errcode = '55000'; end if;
    if not is_first and not has_oc then raise exception 'this item is not waiting for inspection' using errcode = '55000'; end if;
    if d.outcome = 'REJECTED' then ap := 0;
    else
      ap := coalesce(d.approved, case when is_first then it.quantity_pieces else it.approved_quantity_pieces end);
      cap := case when is_first then it.quantity_pieces else it.approved_quantity_pieces end;
      if ap < 1 or ap > cap then raise exception 'approved quantity is outside what was returned' using errcode = '22023'; end if;
    end if;
    -- accepting goods gives the shop credit, so only an administrator can do it
    if d.outcome in ('RESTOCK', 'DAMAGED') and not app_is_admin() then raise exception 'only an administrator can accept a return' using errcode = '42501'; end if;
    update return_items set unit_value = coalesce(return_unit_value(r.order_id, it.product_id), unit_value) where id = it.id returning unit_value into value;
    update return_items set approved_quantity_pieces = ap, approved_value = round(value * ap, 2) where id = it.id;
    if d.outcome in ('RESTOCK', 'DAMAGED') then credit := credit + round(value * ap, 2); end if;
    if d.outcome in ('RESTOCK', 'DAMAGED') then
      perform inv_post(it.product_id, loc, 'RETURN_IN', ap, 'RETURN_ITEM', it.id, null, actor, null);
      if d.outcome = 'DAMAGED' then perform inv_post(it.product_id, loc, 'DAMAGE_WRITE_OFF', -ap, 'RETURN_ITEM', it.id, null, actor, 'returned damaged'); end if;
    end if;
    if has_oc then
      update return_item_outcomes set outcome = d.outcome, stock_location_id = case when d.outcome in ('RESTOCK', 'DAMAGED') then loc end, decided_by = actor, decided_at = now(),
             posted_at = case when d.outcome in ('RESTOCK', 'DAMAGED') then now() end, note = nullif(btrim(coalesce(p_note, '')), '') where id = oc.id;
    else
      insert into return_item_outcomes (return_item_id, outcome, stock_location_id, decided_by, posted_at, note)
      values (it.id, d.outcome, case when d.outcome in ('RESTOCK', 'DAMAGED') then loc end, actor, case when d.outcome in ('RESTOCK', 'DAMAGED') then now() end, nullif(btrim(coalesce(p_note, '')), ''));
    end if;
  end loop;
  -- the credit is money the shop no longer owes: it pays unpaid bills now, and whatever is left comes off the next bill
  if credit > 0 then
    select count(*) into done from payments where customer_id = r.customer_id and payment_method = 'RETURN_CREDIT' and transaction_reference = r.return_number;
    insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, status, received_by, verified_by, verified_at)
    values (r.customer_id, 'CR-' || r.return_number || case when done > 0 then '-' || (done + 1)::text else '' end, 'RETURN_CREDIT', credit, r.return_number, 'CONFIRMED', actor, actor, now());
    perform credit_apply(r.customer_id);
  end if;
  select count(*) into nitems from return_items where return_id = p_return;
  select count(*), count(*) filter (where o.outcome = 'PENDING_INSPECTION'), count(*) filter (where o.outcome = 'REJECTED') into ndec, npend, nrej
    from return_item_outcomes o join return_items i on i.id = o.return_item_id where i.return_id = p_return;
  if is_first then
    if ndec <> nitems then raise exception 'decide every item on the return' using errcode = '22023'; end if;
    if nrej = nitems then
      if p_note is null or length(btrim(p_note)) = 0 then raise exception 'a reason is required to reject a return' using errcode = '22023'; end if;
      update returns set status = 'REJECTED', reviewed_by = actor, reviewed_at = now(), review_note = btrim(p_note) where id = p_return;
      return;
    end if;
    update returns set status = 'APPROVED', reviewed_by = actor, reviewed_at = now(), review_note = nullif(btrim(coalesce(p_note, '')), '') where id = p_return;
  end if;
  if npend = 0 then update returns set status = 'COMPLETED', completed_at = now() where id = p_return; end if;
end $function$;

-- the same figure for the public share link, where nobody is signed in
create or replace function invoice_return_credit_by_number(p_number text) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select invoice_return_credit(i.id) from invoices i where i.invoice_number = p_number
$$;
revoke all on function invoice_return_credit_by_number(text) from public;
do $$ begin if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function invoice_return_credit_by_number(text) from anon, authenticated; end if; end $$;
grant execute on function invoice_return_credit_by_number(text) to inaivo_app;

create or replace function return_inspectors() returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if app_user_id() is null or not app_is_staff() then raise exception 'only agency staff can assign a return' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name, 'role', u.role::text) order by u.role::text desc, u.full_name)
                     from users u where u.status::text = 'ACTIVE' and u.role::text in ('SALESMAN', 'OFFICE_STAFF')), '[]'::jsonb);
end $$;

create or replace function return_assign(p_return uuid, p_user uuid, p_note text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); r returns%rowtype;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can assign a return' using errcode = '42501'; end if;
  select * into r from returns where id = p_return for update;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
  if r.status not in ('REQUESTED', 'APPROVED') then raise exception 'this return has already been completed or rejected' using errcode = '55000'; end if;
  if not exists (select 1 from users u where u.id = p_user and u.status::text = 'ACTIVE' and u.role::text in ('SALESMAN', 'OFFICE_STAFF')) then
    raise exception 'choose an active salesman or office user' using errcode = '22023'; end if;
  if r.status = 'REQUESTED' then
    perform return_resolve(p_return, (select jsonb_agg(jsonb_build_object('itemId', i.id, 'outcome', 'PENDING_INSPECTION')) from return_items i where i.return_id = p_return), null, p_note);
  end if;
  update returns set inspector_id = p_user, assigned_at = now(), assigned_by = actor, inspection_result = null, inspection_note = null, inspected_at = null where id = p_return;
end $$;

create or replace function return_inspect(p_return uuid, p_result text, p_note text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r returns%rowtype;
begin
  select * into r from returns where id = p_return and inspector_id = app_user_id() for update;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
  if r.status <> 'APPROVED' then raise exception 'this return is already decided' using errcode = '55000'; end if;
  if p_result is null or p_result not in ('GOOD', 'BAD') then raise exception 'say whether the goods are good or bad' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_note, ''))) < 3 then raise exception 'write what you found' using errcode = '22023'; end if;
  update returns set inspection_result = p_result, inspection_note = btrim(p_note), inspected_at = now() where id = p_return;
end $$;

-- only the returns assigned to the signed-in person; no prices
create or replace function return_inspection_list(p_return uuid) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(x.j order by x.done, x.assigned_at desc), '[]'::jsonb) from (
    select (r.status <> 'APPROVED' or r.inspected_at is not null) as done, r.assigned_at,
           jsonb_build_object('id', r.id, 'return_number', r.return_number, 'status', r.status, 'reason', r.reason, 'requested_at', r.requested_at, 'assigned_at', r.assigned_at,
             'review_note', r.review_note, 'shop_name', c.shop_name, 'city', c.city, 'phone', c.phone, 'order_number', o.order_number,
             'inspection_result', r.inspection_result, 'inspection_note', r.inspection_note, 'inspected_at', r.inspected_at,
             'items', (select jsonb_agg(jsonb_build_object('id', i.id, 'product_id', i.product_id, 'product_name', p.name, 'product_code', p.product_code,
                        'quantity_pieces', coalesce(i.approved_quantity_pieces, i.quantity_pieces)) order by p.name)
                       from return_items i join products p on p.id = i.product_id where i.return_id = r.id)) as j
      from returns r join customers c on c.id = r.customer_id left join orders o on o.id = r.order_id
     where r.inspector_id = app_user_id() and (p_return is null or r.id = p_return)
     order by r.assigned_at desc limit 100) x
$$;

revoke all on function return_unit_value(uuid, uuid), invoice_return_credit(uuid), return_inspectors(), return_assign(uuid, uuid, text), return_inspect(uuid, text, text), return_inspection_list(uuid) from public;
do $$ begin if exists (select 1 from pg_roles where rolname = 'anon') then revoke all on function return_unit_value(uuid, uuid), invoice_return_credit(uuid), return_inspectors(), return_assign(uuid, uuid, text), return_inspect(uuid, text, text), return_inspection_list(uuid) from anon, authenticated; end if; end $$;
grant execute on function return_unit_value(uuid, uuid), invoice_return_credit(uuid), return_inspectors(), return_assign(uuid, uuid, text), return_inspect(uuid, text, text), return_inspection_list(uuid) to inaivo_app;
