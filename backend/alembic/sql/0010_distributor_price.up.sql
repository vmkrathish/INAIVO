-- Proposed 0010: a separate distributor case price, and a retailer case price that may stay empty until an administrator enters it.
--
--   * product_prices.distributor_case_price  numeric(14,2), nullable, >= 0.  What the agency pays; staff-only, never a selling price,
--                                            never copied into full_case_price.
--   * product_prices.full_case_price         (retailer selling price per case) becomes NULLable. NULL = "Pending retailer price".
--   * product_prices.piece_price             (internal reference rate = retailer / pieces per case) becomes NULLable together with it.
--   * A price can only be APPROVED with a retailer price (check constraint + approve_price()).
--   * The retailer price can never exceed the case MRP (piece_mrp x pieces_per_case): check constraint.
--   * set_retailer_price(): the one way an administrator fills in the retailer price of a PENDING row (history preserved, nothing replaced).
--
-- Existing rows are untouched; every existing price has a retailer price, so every new constraint holds for them (the ALTERs fail otherwise).
-- Deploy order: apply this migration BEFORE the application code that reads/writes the new column. Code that predates it (retailer price
-- always present) must not be serving traffic once rows with a NULL retailer price exist.

alter table product_prices add column distributor_case_price numeric(14,2);
alter table product_prices alter column full_case_price drop not null;
alter table product_prices alter column piece_price drop not null;

alter table product_prices add constraint ck_product_prices_distributor_nonneg
  check (distributor_case_price is null or distributor_case_price >= 0);
alter table product_prices add constraint ck_product_prices_piece_follows_retailer
  check ((full_case_price is null) = (piece_price is null));
alter table product_prices add constraint ck_product_prices_approved_needs_retailer
  check (approval_status <> 'APPROVED' or full_case_price is not null);
alter table product_prices add constraint ck_product_prices_retailer_within_mrp
  check (full_case_price is null or piece_mrp is null or pieces_per_case is null or full_case_price <= piece_mrp * pieces_per_case);

comment on column product_prices.distributor_case_price is 'Distributor price per case (what the agency pays). Internal, staff only. Never a selling price.';
comment on column product_prices.full_case_price is 'Retailer selling price per case. NULL until an administrator enters it (Pending retailer price).';

-- approve_price: unchanged except that it refuses a price that has no retailer price yet.
create or replace function approve_price(p_price uuid, p_user uuid, p_approve boolean, p_reason text default null) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare pr product_prices%rowtype; zero constant uuid := '00000000-0000-0000-0000-000000000000';
begin
  perform require_admin(p_user);
  select * into pr from product_prices where id = p_price for update;
  if not found then raise exception 'price not found' using errcode = 'P0002'; end if;
  if pr.approval_status <> 'PENDING' then raise exception 'price already decided' using errcode = '55000'; end if;
  if p_approve then
    if pr.full_case_price is null then raise exception 'a price cannot be approved before the retailer price is entered' using errcode = '23514'; end if;
    update product_prices set effective_to = pr.effective_from    -- the old approved price stays active until the new one starts
     where product_id = pr.product_id and coalesce(price_category_id, zero) = coalesce(pr.price_category_id, zero)
       and approval_status = 'APPROVED' and effective_from < pr.effective_from and (effective_to is null or effective_to > pr.effective_from);
    update product_prices set approval_status = 'APPROVED', approved_by = p_user, approved_at = now() where id = p_price;
  else
    update product_prices set approval_status = 'REJECTED', approved_by = p_user, approved_at = now(), rejection_reason = p_reason where id = p_price;
  end if;
end $$;

-- set_retailer_price: administrator only; only on a PENDING price; amount within 0 .. case MRP, two decimals.
create function set_retailer_price(p_price uuid, p_user uuid, p_retailer numeric) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare pr product_prices%rowtype;
begin
  perform require_admin(p_user);
  select * into pr from product_prices where id = p_price for update;
  if not found then raise exception 'price not found' using errcode = 'P0002'; end if;
  if pr.approval_status <> 'PENDING' then raise exception 'only a price waiting for approval can be edited' using errcode = '55000'; end if;
  if p_retailer is null or p_retailer < 0 then raise exception 'the retailer price must be zero or more' using errcode = '23514'; end if;
  if p_retailer <> round(p_retailer, 2) then raise exception 'the retailer price has at most two decimal places' using errcode = '23514'; end if;
  if pr.piece_mrp is not null and pr.pieces_per_case is not null and p_retailer > pr.piece_mrp * pr.pieces_per_case then
    raise exception 'the retailer price cannot exceed the case MRP (%)', pr.piece_mrp * pr.pieces_per_case using errcode = '23514';
  end if;
  update product_prices set full_case_price = p_retailer, piece_price = round(p_retailer / nullif(pieces_per_case, 0), 4) where id = p_price;
end $$;
revoke all on function set_retailer_price(uuid, uuid, numeric) from public;
grant execute on function set_retailer_price(uuid, uuid, numeric) to inaivo_app;
