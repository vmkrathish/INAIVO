do $$ begin
  if to_regclass('public.order_items') is not null and exists (select 1 from pg_proc where proname = 'order_items_delete_guard') then
    drop trigger if exists trg_no_delete on order_items;
    create trigger trg_no_delete before delete on order_items for each row execute function forbid_delete();
  end if;
end $$;
drop trigger if exists trg_orders_autolock on orders;
drop trigger if exists trg_orders_lock_guard on orders;
drop trigger if exists trg_order_items_lock_guard on order_items;
drop function if exists order_items_delete_guard(), orders_lock_guard(), order_items_lock_guard(), order_edit_lines(uuid, jsonb, text, text, integer), order_edit_history(uuid), order_replace(uuid, text, text), order_invoice_approved(uuid), orders_autolock(), order_discount_propose(uuid, text, numeric, text),
  order_discount_proposal_close(uuid, text, text), e1_submitted(uuid, integer);
alter table if exists order_billing_internal drop column if exists staff_note;
alter table if exists orders drop column if exists locked_at, drop column if exists replaces_order_id;
