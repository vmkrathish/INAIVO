-- P1b rollback: order_fulfil goes back to the ordered quantity. Refuses while a prepared order is partly delivered (the delivered / remaining maths would change under it).
do $$
declare d text := pg_get_functiondef('public.order_fulfil(uuid, text, text, uuid, jsonb)'::regprocedure); n text;
  a1 constant text := 'if l.pieces > oi.quantity_pieces - oi.fulfilled_pieces then';
  b1 constant text := 'if l.pieces > coalesce(oi.prepared_pieces, oi.quantity_pieces) - oi.fulfilled_pieces then';
  a2 constant text := 'coalesce(sum(quantity_pieces - fulfilled_pieces), 0)';
  b2 constant text := 'coalesce(sum(coalesce(prepared_pieces, quantity_pieces) - fulfilled_pieces), 0)';
  a3 constant text := 'if p_source = ''VEHICLE'' then';
  b3 constant text := 'if o.preparation_status = ''IN_PREPARATION'' then raise exception ''finish the order preparation before delivering'' using errcode = ''55000''; end if;' || chr(10) || '  if p_source = ''VEHICLE'' then';
begin
  if position(b1 in d) = 0 and position(b2 in d) = 0 and position(b3 in d) = 0 then return; end if;
  if coalesce(current_setting('inaivo.p1_down_force', true), '') <> 'on'
     and exists (select 1 from information_schema.columns where table_name = 'order_items' and column_name = 'prepared_pieces') then
    if exists (select 1 from order_items where prepared_pieces is not null and prepared_pieces <> quantity_pieces and fulfilled_pieces > 0) then
      raise exception 'P1b rollback refused: a prepared order is partly delivered';
    end if;
  end if;
  n := replace(replace(replace(d, b3, a3), b1, a1), b2, a2);
  execute n;
end $$;
