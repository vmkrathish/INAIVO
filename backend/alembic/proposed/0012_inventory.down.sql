-- Rollback of 0012_inventory. Refuses while any data written by the new objects exists, so nothing is silently lost.
do $$ begin
  if exists (select 1 from stock_adjustments) then raise exception '0012 rollback refused: stock_adjustments holds rows'; end if;
  if exists (select 1 from stock_movements where movement_type in ('VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN','DAMAGE_WRITE_OFF','SHORTAGE_WRITE_OFF','CORRECTION_ADD','CORRECTION_REMOVE')) then
    raise exception '0012 rollback refused: the ledger holds movements posted by 0012 functions'; end if;
  if exists (select 1 from vehicle_loads where load_number is not null) or exists (select 1 from stock_inwards where supplier_invoice_number is not null or document_file_id is not null) then
    raise exception '0012 rollback refused: loads or inwards carry 0012 fields'; end if;
end $$;
drop function if exists inventory_sellable(uuid[]);
drop function if exists inventory_decide_adjustment(uuid, boolean, text);
drop function if exists inventory_decide_load(uuid, boolean, text);
drop function if exists inventory_decide_inward(uuid, boolean, text);
drop function if exists inv_post(uuid, uuid, text, bigint, text, uuid, numeric, uuid, text);
drop policy if exists salesman_read on stock_movements;
drop policy staff_insert on stock_movements;
create policy staff_insert on stock_movements for insert to inaivo_app with check (app_is_staff() and movement_type not in
  ('INWARD_APPROVED','VEHICLE_LOAD_OUT','VEHICLE_LOAD_IN','VEHICLE_UNLOAD_OUT','VEHICLE_UNLOAD_IN'));
drop index if exists uq_sm_ref_once;
drop sequence if exists seq_adjustment; drop sequence if exists seq_vehicle_load; drop sequence if exists seq_inward;
drop table if exists stock_adjustments;
alter table vehicle_loads drop constraint if exists vehicle_loads_decided_check;
alter table vehicle_loads drop column if exists rejection_reason, drop column if exists approved_at, drop column if exists notes, drop column if exists godown_location_id, drop column if exists load_number;
alter table products drop column if exists low_stock_pieces;
alter table stock_inward_items drop column if exists pieces_per_case_snapshot;
alter table stock_inwards drop column if exists document_file_id, drop column if exists supplier_invoice_number;
