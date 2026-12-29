-- restores the return_resolve and v_confirmed_payments that X4 replaces. The RETURN_CREDIT enum value cannot be removed and stays (unused).
drop function if exists return_assign(uuid, uuid, text); drop function if exists return_inspect(uuid, text, text); drop function if exists return_inspection_list(uuid); drop function if exists return_inspectors();
drop function if exists invoice_return_credit_by_number(text); drop function if exists return_unit_value(uuid, uuid); drop function if exists invoice_return_credit(uuid);
CREATE OR REPLACE FUNCTION public.return_resolve(p_return uuid, p_decisions jsonb, p_location uuid, p_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid := app_user_id(); r returns%rowtype; d record; it return_items%rowtype; oc return_item_outcomes%rowtype; loc uuid; ng int; is_first boolean; ap bigint; cap bigint; ndec int; nitems int; npend int; nrej int; has_oc boolean;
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
    if d.outcome = 'DAMAGED' and not app_is_admin() then raise exception 'only an administrator can approve a damaged return' using errcode = '42501'; end if;
    update return_items set approved_quantity_pieces = ap, approved_value = round(unit_value * ap, 2) where id = it.id;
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
end $function$
;
create or replace view v_confirmed_payments with (security_invoker = true) as select * from payments where status = 'CONFIRMED';
alter table returns drop column if exists inspector_id, drop column if exists assigned_at, drop column if exists assigned_by, drop column if exists inspection_result, drop column if exists inspection_note, drop column if exists inspected_at;
