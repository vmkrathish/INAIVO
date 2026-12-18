-- D3 (proposed, not applied to production): tells a salesman WHY his own draft cannot be submitted, without widening any customer read.
-- Background: a salesman can only read customers on a route he works (0008 policy, unchanged and deliberately NOT widened). When a customer leaves his route, a plain
-- "select status from customers" returns no row, so the draft blocker could not tell "inactive" from "no longer on your route".
-- This function returns ONE of the words OK / INACTIVE / NOT_ON_ROUTE, and nothing else (no name, phone, address, route, balance or any customer column).
-- Guards: a signed-in SALESMAN only (any other role, or no identity, gets NULL); and only for a customer named on one of the caller's OWN open drafts
-- (creator-only), so an arbitrary customer id, another salesman's customer or a customer he never drafted for always gets NULL, the same as a missing customer.
create or replace function order_draft_customer_state(p_customer uuid) returns text language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare st text;
begin
  if app_user_id() is null or app_role() is distinct from 'SALESMAN' or p_customer is null then return null; end if;
  if not exists (select 1 from order_drafts d where d.created_by = app_user_id() and d.status = 'DRAFT' and d.customer_id = p_customer) then return null; end if;
  select c.status::text into st from customers c where c.id = p_customer;
  if st is null then return null; end if;
  if st <> 'ACTIVE' then return 'INACTIVE'; end if;
  if not app_salesman_has_customer(p_customer) then return 'NOT_ON_ROUTE'; end if;
  return 'OK';
end $$;
revoke all on function order_draft_customer_state(uuid) from public;
grant execute on function order_draft_customer_state(uuid) to inaivo_app;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then execute 'revoke all on function order_draft_customer_state(uuid) from anon'; end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'revoke all on function order_draft_customer_state(uuid) from authenticated'; end if;
end $$;
