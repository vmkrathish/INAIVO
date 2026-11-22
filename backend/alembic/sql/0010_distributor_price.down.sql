-- Rollback of proposed 0010.
-- Refuses (and changes nothing) while any price row has no retailer price: those rows cannot satisfy NOT NULL and this migration never invents a value.
-- Remove or complete them first (for the catalogue import use the import rollback script, which retires its own rows).
-- Dropping distributor_case_price DISCARDS the distributor prices stored in it; export them first if they matter.
do $$ begin
  if exists (select 1 from product_prices where full_case_price is null) then
    raise exception 'rollback blocked: % price row(s) still have no retailer price', (select count(*) from product_prices where full_case_price is null) using errcode = '55000';
  end if;
end $$;

drop function if exists set_retailer_price(uuid, uuid, numeric);

create or replace function approve_price(p_price uuid, p_user uuid, p_approve boolean, p_reason text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare pr product_prices%rowtype; zero constant uuid := '00000000-0000-0000-0000-000000000000';
begin
  perform require_admin(p_user);
  select * into pr from product_prices where id = p_price for update;
  if not found then raise exception 'price not found' using errcode = 'P0002'; end if;
  if pr.approval_status <> 'PENDING' then raise exception 'price already decided' using errcode = '55000'; end if;
  if p_approve then
    update product_prices set effective_to = pr.effective_from
     where product_id = pr.product_id and coalesce(price_category_id, zero) = coalesce(pr.price_category_id, zero)
       and approval_status = 'APPROVED' and effective_from < pr.effective_from and (effective_to is null or effective_to > pr.effective_from);
    update product_prices set approval_status = 'APPROVED', approved_by = p_user, approved_at = now() where id = p_price;
  else
    update product_prices set approval_status = 'REJECTED', approved_by = p_user, approved_at = now(), rejection_reason = p_reason where id = p_price;
  end if;
end $$;

alter table product_prices drop constraint ck_product_prices_retailer_within_mrp;
alter table product_prices drop constraint ck_product_prices_approved_needs_retailer;
alter table product_prices drop constraint ck_product_prices_piece_follows_retailer;
alter table product_prices drop constraint if exists ck_product_prices_distributor_nonneg;
alter table product_prices alter column piece_price set not null;
alter table product_prices alter column full_case_price set not null;
alter table product_prices drop column if exists distributor_case_price;
comment on column product_prices.full_case_price is null;
