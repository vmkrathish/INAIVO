-- P1b (PROPOSED, separate and gated; apply only together with / after P1): R1. order_fulfil must treat the PREPARED quantity as the quantity to deliver, so an order prepared short can reach DELIVERED,
-- and must not deliver while the preparation is still being edited (the reservation is only adjusted when the preparation is confirmed).
-- A guarded in-place patch of the LIVE definition (the same technique 0040 used): three exact replacements, and the migration aborts if the live text is not what was verified in production
-- on 2026-12-16 (so it can never silently patch a different function). Where prepared_pieces is NULL (every existing order, FIELD_SALE orders) behaviour is exactly as before.
do $$
declare d text := pg_get_functiondef('public.order_fulfil(uuid, text, text, uuid, jsonb)'::regprocedure); n text;
  a1 constant text := 'if l.pieces > oi.quantity_pieces - oi.fulfilled_pieces then';
  b1 constant text := 'if l.pieces > coalesce(oi.prepared_pieces, oi.quantity_pieces) - oi.fulfilled_pieces then';
  a2 constant text := 'coalesce(sum(quantity_pieces - fulfilled_pieces), 0)';
  b2 constant text := 'coalesce(sum(coalesce(prepared_pieces, quantity_pieces) - fulfilled_pieces), 0)';
  a3 constant text := 'if p_source = ''VEHICLE'' then';
  b3 constant text := 'if o.preparation_status = ''IN_PREPARATION'' then raise exception ''finish the order preparation before delivering'' using errcode = ''55000''; end if;' || chr(10) || '  if p_source = ''VEHICLE'' then';
begin
  if position(b1 in d) > 0 and position(b2 in d) > 0 and position(b3 in d) > 0 then raise notice 'P1b: order_fulfil is already patched'; return; end if;
  if position(a1 in d) = 0 or position(a2 in d) = 0 or (length(d) - length(replace(d, a3, ''))) / length(a3) <> 1 then
    raise exception 'P1b: the live order_fulfil is not the verified text; refusing to patch'; end if;
  n := replace(replace(replace(d, a1, b1), a2, b2), a3, b3);
  if n = d then raise exception 'P1b: nothing was replaced'; end if;
  execute n;
end $$;
