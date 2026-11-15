-- 0015_invoices (PROPOSED, not applied anywhere but local scratch databases).
-- Requires 0013 (orders) and 0010 (distributor price). Complete invoice management: drafts, immutable issued snapshots, per-day numbering,
-- case/piece line model, tax readiness (never invents GST/HSN), payments, secure share links, stored PDF reference. Invoices never touch stock.

-- 1. agency / customer fields the SRS invoice prints ---------------------------------------------------------------------------------------
alter table agency_profile add column if not exists upi_id varchar(100), add column if not exists fssai_number varchar(30), add column if not exists invoice_declaration text;   -- idempotent: a column added earlier by hand is kept
alter table customers add column state varchar(100);
create sequence customer_code_seq;
alter table customers add column customer_code varchar(20) not null default ('CUS-' || (100000000000 + nextval('customer_code_seq'))::text);
alter table customers add constraint uq_customers_code unique (customer_code);
grant usage, select on sequence customer_code_seq to inaivo_app;

-- 2. invoice header ----------------------------------------------------------------------------------------------------------------------
alter table invoices alter column invoice_number drop not null;              -- a draft has no number until it is issued
alter table invoices drop constraint invoices_status_check;
alter table invoices add constraint invoices_status_check check (status in ('DRAFT','ISSUED','REVISION_PENDING','ACKNOWLEDGED','CANCELLED'));
alter table invoices
  add column source_type varchar(20) check (source_type in ('ORDER','MANUAL')),
  add column idempotency_key varchar(100),
  add column vehicle_number varchar(30), add column notes text,
  add column issued_at timestamptz, add column issued_by uuid references users(id),
  add column cancelled_at timestamptz, add column cancelled_by uuid references users(id), add column cancel_reason text,
  add column replaces_invoice_id uuid references invoices(id),
  add column updated_at timestamptz not null default now(), add column updated_by uuid references users(id),
  add constraint ck_invoice_number_when_issued check ((issued_at is null or invoice_number is not null) and (status <> 'DRAFT' or issued_at is null));
create unique index uq_invoices_idem on invoices (created_by, idempotency_key) where idempotency_key is not null;
create index ix_invoices_status_date on invoices (status, invoice_date desc);
create index ix_invoices_replaces on invoices (replaces_invoice_id) where replaces_invoice_id is not null;
insert into status_transitions (entity, from_status, to_status) values ('invoice','DRAFT','ISSUED'), ('invoice','DRAFT','CANCELLED') on conflict do nothing;

-- 3. versions and lines ------------------------------------------------------------------------------------------------------------------
alter table invoice_versions
  add column balance_payable numeric(14,2) not null default 0 check (balance_payable >= 0),
  add column credit_available numeric(14,2) not null default 0 check (credit_available >= 0),
  add column amount_payable numeric(14,2) not null default 0 check (amount_payable >= 0),
  add column snapshot jsonb;
alter table invoice_items
  add column line_no integer, add column product_code_snapshot varchar(60), add column packaging_option_id uuid references product_packaging_options(id),
  add column pieces_per_case integer check (pieces_per_case > 0), add column rate_per_case numeric(14,2) check (rate_per_case >= 0),
  add column line_type varchar(20) not null default 'ORDERED' check (line_type in ('ORDERED','COMPLEMENTARY')),
  add column order_item_id uuid references order_items(id),
  add constraint ck_invoice_item_complementary check (line_type <> 'COMPLEMENTARY' or (unit_price = 0 and line_total = 0));
create index ix_invoice_items_order_item on invoice_items (order_item_id) where order_item_id is not null;
create index ix_invoice_items_packaging on invoice_items (packaging_option_id) where packaging_option_id is not null;

-- 4. numbering, share links ---------------------------------------------------------------------------------------------------------------
create table invoice_day_counters (day date primary key, last_no integer not null check (last_no > 0));
alter table invoice_day_counters enable row level security;                  -- no policy: only the SECURITY DEFINER functions below touch it
create table invoice_share_links (
  id uuid primary key default gen_random_uuid(), invoice_id uuid not null references invoices(id), token_hash char(64) not null unique,
  created_by uuid not null references users(id), created_at timestamptz not null default now(), expires_at timestamptz not null,
  revoked_at timestamptz, revoked_by uuid references users(id), access_count integer not null default 0, last_accessed_at timestamptz,
  check (expires_at > created_at)
);
create index ix_share_links_invoice on invoice_share_links (invoice_id);
alter table invoice_share_links enable row level security;                   -- the raw token is never stored; only its SHA-256

-- 5. who sees what: drafts are internal -------------------------------------------------------------------------------------------------
drop policy own on invoices;
create policy own on invoices for select to inaivo_app
  using (status <> 'DRAFT' and (customer_id = app_customer_id() or app_salesman_has_customer(customer_id)));

-- 6. immutability: an issued invoice is a frozen document -------------------------------------------------------------------------------
create function guard_invoice_header() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if old.issued_at is not null and (to_jsonb(new) - array['status','cancelled_at','cancelled_by','cancel_reason','updated_at','updated_by'])
       is distinct from (to_jsonb(old) - array['status','cancelled_at','cancelled_by','cancel_reason','updated_at','updated_by']) then
    raise exception 'an issued invoice is immutable; cancel it and issue a corrected one' using errcode = '55000';
  end if;
  if old.issued_at is null and new.issued_at is not null and new.status = 'DRAFT' then raise exception 'an issued invoice cannot be a draft' using errcode = '55000'; end if;
  return new;
end $$;
create trigger trg_invoice_header_guard before update on invoices for each row execute function guard_invoice_header();

create function guard_invoice_version_issued() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare issued timestamptz;
begin
  select issued_at into issued from invoices where id = coalesce(new.invoice_id, old.invoice_id);
  if issued is not null then
    if tg_op = 'INSERT' then raise exception 'an issued invoice has no new versions; cancel and re-issue' using errcode = '55000'; end if;
    if (to_jsonb(new) - 'payment_status') is distinct from (to_jsonb(old) - 'payment_status') then
      raise exception 'an issued invoice version is immutable (only payment progress changes)' using errcode = '55000'; end if;
  end if;
  return new;
end $$;
create trigger trg_invoice_version_issued before insert or update on invoice_versions for each row execute function guard_invoice_version_issued();

create function guard_invoice_item_issued() returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
declare issued timestamptz; stat text;
begin
  select i.issued_at, i.status into issued, stat from invoice_versions v join invoices i on i.id = v.invoice_id where v.id = coalesce(new.invoice_version_id, old.invoice_version_id);
  if tg_op = 'DELETE' then
    if stat is distinct from 'DRAFT' or issued is not null then raise exception 'rows in invoice_items are never deleted once the invoice is issued' using errcode = '42501'; end if;
    return old;
  end if;
  if issued is not null then raise exception 'an issued invoice is immutable' using errcode = '55000'; end if;
  return new;
end $$;
drop trigger trg_no_delete on invoice_items;                                 -- replaced: a DRAFT's lines may be rewritten, an issued invoice's never
create trigger trg_invoice_item_issued before insert or delete on invoice_items for each row execute function guard_invoice_item_issued();

-- 7. helpers -------------------------------------------------------------------------------------------------------------------------------
create function invoice_require_staff() returns uuid language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare a uuid := app_user_id();
begin
  if a is null or not app_is_staff() then raise exception 'only agency staff can do this' using errcode = '42501'; end if;
  return a;
end $$;

create function invoice_visible(p_invoice uuid) returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select app_role() is not null and exists (select 1 from invoices i where i.id = p_invoice and
    (app_is_staff() or (i.status <> 'DRAFT' and (i.customer_id = app_customer_id() or app_salesman_has_customer(i.customer_id)))))
$$;

-- What the customer still owes on other issued invoices (grand total less allocated payments). Informational input to "Balance Payable".
create function invoice_customer_outstanding(p_customer uuid, p_exclude uuid) returns numeric language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(sum(greatest(v.grand_total - coalesce((select sum(a.allocated_amount) from payment_allocations a where a.invoice_id = i.id), 0), 0)), 0)::numeric(14,2)
  from invoices i join invoice_versions v on v.id = i.current_version_id
  where i.customer_id = p_customer and i.status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') and i.id is distinct from p_exclude
$$;

-- Replaces a draft's lines from JSON [{product_id, quantity_pieces, rate_per_case, line_type?, order_item_id?}] and recomputes the version totals.
-- amount = rate per case x pieces / pieces per case, rounded half up once per line (never a rounded per-piece price). Complementary = rate 0.
create function invoice_write_lines(p_invoice uuid, p_lines jsonb) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; v uuid; e jsonb; n int := 0; pid uuid; pr products%rowtype; oi order_items%rowtype; oid uuid;
  pcs bigint; rate numeric; ltype text; ppc int; amt numeric; r hsn_tax_codes%rowtype; intra boolean; cg numeric; sg numeric; ig numeric; trate numeric; seen uuid[] := '{}'; taken bigint;
  sub numeric; tc numeric; ts numeric; ti numeric; pre numeric; grand numeric; bal numeric;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' or inv.issued_at is not null then raise exception 'only a draft invoice can be edited' using errcode = '55000'; end if;
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then raise exception 'an invoice needs at least one line' using errcode = '22023'; end if;
  if jsonb_array_length(p_lines) > 200 then raise exception 'an invoice can have at most 200 lines' using errcode = '22023'; end if;
  select * into ap from agency_profile limit 1; select * into cu from customers where id = inv.customer_id; v := inv.current_version_id;
  intra := btrim(coalesce(cu.state, '')) <> '' and lower(btrim(cu.state)) = lower(btrim(coalesce(ap.state, '')));
  delete from invoice_items where invoice_version_id = v;
  for e in select * from jsonb_array_elements(p_lines) loop
    n := n + 1;
    pid := nullif(e->>'product_id', '')::uuid; oid := nullif(e->>'order_item_id', '')::uuid;
    pcs := (e->>'quantity_pieces')::bigint; ltype := coalesce(e->>'line_type', 'ORDERED');
    if pid is null or pcs is null or pcs < 1 then raise exception 'line %: product and a positive quantity are required', n using errcode = '22023'; end if;
    if ltype not in ('ORDERED','COMPLEMENTARY') then raise exception 'line %: unknown line type', n using errcode = '22023'; end if;
    rate := case when ltype = 'COMPLEMENTARY' then 0 else (e->>'rate_per_case')::numeric end;
    if rate is null or rate < 0 or rate <> round(rate, 2) then raise exception 'line %: the rate per case must be a non-negative amount with at most 2 decimals', n using errcode = '22023'; end if;
    select * into pr from products where id = pid;
    if not found then raise exception 'line %: product not found', n using errcode = 'P0002'; end if;
    select piece_quantity into ppc from product_packaging_options where product_id = pid and unit_code = 'CASE' and active;
    if ppc is null then raise exception 'line %: % has no case size, so it cannot be invoiced per case', n, pr.name using errcode = '55000'; end if;
    if inv.order_id is not null and ltype = 'ORDERED' then
      if oid is null then raise exception 'line %: lines of an order invoice must come from the order (add complementary lines separately)', n using errcode = '55000'; end if;
      select * into oi from order_items where id = oid and order_id = inv.order_id and product_id = pid;
      if not found then raise exception 'line %: not an item of this order', n using errcode = '55000'; end if;
      if oid = any (seen) then raise exception 'line %: an order item can appear once', n using errcode = '55000'; end if;
      seen := seen || oid;
      if pcs > oi.quantity_pieces then raise exception 'line %: more than the % pieces ordered', n, oi.quantity_pieces using errcode = '55000'; end if;
    elsif oid is not null and ltype = 'COMPLEMENTARY' then oid := null;
    elsif inv.order_id is null and oid is not null then raise exception 'line %: this invoice is not linked to an order', n using errcode = '55000'; end if;
    amt := round(rate * pcs / ppc, 2);
    trate := 0; cg := 0; sg := 0; ig := 0;
    if ap.tax_enabled and amt > 0 then
      select * into r from hsn_tax_codes where hsn_code = pr.hsn_code and active;
      if found then
        trate := r.tax_rate;
        if intra then cg := round(amt * r.cgst_rate / 100, 2); sg := round(amt * r.sgst_rate / 100, 2); else ig := round(amt * r.igst_rate / 100, 2); end if;
      end if;
    end if;
    insert into invoice_items (invoice_version_id, product_id, product_name_snapshot, hsn_code_snapshot, quantity_pieces, unit_price, discount, tax_rate, cgst_amount, sgst_amount, igst_amount,
                               line_total, line_no, product_code_snapshot, packaging_option_id, pieces_per_case, rate_per_case, line_type, order_item_id)
    values (v, pid, pr.name, pr.hsn_code, pcs, round(rate / ppc, 4), 0, trate, cg, sg, ig, amt, n, pr.product_code, nullif(e->>'packaging_option_id', '')::uuid, ppc, rate, ltype, oid);
  end loop;
  select sum(line_total), sum(cgst_amount), sum(sgst_amount), sum(igst_amount) into sub, tc, ts, ti from invoice_items where invoice_version_id = v;
  pre := sub + tc + ts + ti; grand := round(pre, 0);
  bal := invoice_customer_outstanding(inv.customer_id, p_invoice);
  update invoice_versions set subtotal = sub, discount_total = 0, cgst_total = tc, sgst_total = ts, igst_total = ti, wallet_adjustment = 0, round_off = grand - pre, grand_total = grand,
         balance_payable = bal, amount_payable = grand + bal, credit_available = greatest(coalesce(cu.credit_limit, 0) - (grand + bal), 0) where id = v;
end $$;

-- Reasons an invoice cannot be issued yet. Tax is switched on in the agency profile; until each product has an HSN code with an ACTIVE rule, nothing is invented.
create function invoice_blockers(p_invoice uuid) returns text[] language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; b text[] := '{}'; x record;
begin
  select * into inv from invoices where id = p_invoice;
  select * into ap from agency_profile limit 1;
  if not found or ap.invoice_prefix is null or btrim(ap.invoice_prefix) = '' then return array['Set the invoice prefix in the Agency Profile first']; end if;
  if ap.tax_enabled then
    select * into cu from customers where id = inv.customer_id;
    if btrim(coalesce(cu.state, '')) = '' or btrim(coalesce(ap.state, '')) = '' then
      b := array_append(b, 'Tax invoicing is on but the place of supply is unknown: set the state in the Agency Profile and on the customer'); end if;
    for x in select distinct i.hsn_code_snapshot as hsn, i.product_name_snapshot as pname from invoice_items i where i.invoice_version_id = inv.current_version_id and i.line_total > 0 loop
      if x.hsn is null or btrim(x.hsn) = '' then b := array_append(b, 'Product "' || x.pname || '" has no HSN code');
      elsif not exists (select 1 from hsn_tax_codes h where h.hsn_code = x.hsn and h.active) then b := array_append(b, 'HSN code ' || x.hsn || ' has no active GST rule'); end if;
    end loop;
  end if;
  return b;
end $$;

-- 8. lifecycle -----------------------------------------------------------------------------------------------------------------------------
-- Create a draft: from an order (lines come from the order, idempotent per order) or manually. Never touches stock.
create function invoice_create_draft(p_customer uuid, p_order uuid, p_key text, p_lines jsonb, p_vehicle text, p_notes text, p_replaces uuid default null) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); o orders%rowtype; inv uuid; v uuid; existing uuid; lines jsonb := p_lines; cust uuid := p_customer;
begin
  if p_key is not null then
    select id into existing from invoices where created_by = actor and idempotency_key = p_key;
    if found then return existing; end if;
  end if;
  if p_order is not null then
    select * into o from orders where id = p_order for update;
    if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
    if o.status in ('SUBMITTED', 'CANCELLED') then raise exception 'an invoice can only be made for a confirmed order' using errcode = '55000'; end if;
    select id into existing from invoices where order_id = p_order and status <> 'CANCELLED';
    if found then return existing; end if;                                    -- one live invoice per order: repeating the request returns it
    cust := o.customer_id;
    if lines is null then
      select jsonb_agg(jsonb_build_object('product_id', oi.product_id, 'packaging_option_id', oi.packaging_option_id, 'quantity_pieces', oi.quantity_pieces,
               'rate_per_case', round(oi.unit_price * (select pk.piece_quantity from product_packaging_options pk where pk.product_id = oi.product_id and pk.unit_code = 'CASE' and pk.active), 2),
               'line_type', 'ORDERED', 'order_item_id', oi.id) order by oi.id)
        into lines from order_items oi where oi.order_id = p_order;
    end if;
  elsif cust is null or not exists (select 1 from customers where id = cust) then raise exception 'customer not found' using errcode = 'P0002'; end if;
  if lines is null or jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'an invoice needs at least one line' using errcode = '22023'; end if;
  insert into invoices (customer_id, order_id, status, source_type, idempotency_key, vehicle_number, notes, created_by, updated_by, replaces_invoice_id)
  values (cust, p_order, 'DRAFT', case when p_order is null then 'MANUAL' else 'ORDER' end, p_key, nullif(btrim(coalesce(p_vehicle, '')), ''), nullif(btrim(coalesce(p_notes, '')), ''), actor, actor, p_replaces)
  returning id into inv;
  insert into invoice_versions (invoice_id, version_number, subtotal, grand_total, created_by) values (inv, 1, 0, 0, actor) returning id into v;
  update invoices set current_version_id = v where id = inv;
  perform invoice_write_lines(inv, lines);
  return inv;
end $$;

create function invoice_save_draft(p_invoice uuid, p_lines jsonb, p_vehicle text, p_notes text, p_expected timestamptz) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' then raise exception 'only a draft invoice can be edited' using errcode = '55000'; end if;
  if p_expected is not null and inv.updated_at <> p_expected then raise exception 'this draft was changed by someone else; reload it' using errcode = '40001'; end if;
  if p_lines is not null then perform invoice_write_lines(p_invoice, p_lines); end if;
  update invoices set vehicle_number = nullif(btrim(coalesce(p_vehicle, '')), ''), notes = nullif(btrim(coalesce(p_notes, '')), ''), updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
end $$;

create function invoice_next_number() returns text language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date; n int; pfx text;
begin
  select btrim(invoice_prefix) into pfx from agency_profile limit 1;
  insert into invoice_day_counters (day, last_no) values (d, 1) on conflict (day) do update set last_no = invoice_day_counters.last_no + 1 returning last_no into n;
  return coalesce(nullif(pfx, ''), 'INV') || '-' || to_char(d, 'DD-MM-YYYY') || '-' || lpad(n::text, 3, '0');   -- gap-free: a rolled-back issue gives the number back
end $$;

create function invoice_issue_draft(p_invoice uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; ap agency_profile%rowtype; cu customers%rowtype; b text[]; num text; snap jsonb; lines jsonb; route_name text;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'DRAFT' then raise exception 'only a draft can be issued' using errcode = '55000'; end if;
  select jsonb_agg(jsonb_build_object('product_id', product_id, 'packaging_option_id', packaging_option_id, 'quantity_pieces', quantity_pieces, 'rate_per_case', rate_per_case,
           'line_type', line_type, 'order_item_id', order_item_id) order by line_no)
    into lines from invoice_items where invoice_version_id = inv.current_version_id;
  perform invoice_write_lines(p_invoice, lines);                              -- re-snapshot names, HSN and tax from today's rules
  b := invoice_blockers(p_invoice);
  if coalesce(array_length(b, 1), 0) > 0 then raise exception 'This invoice cannot be issued yet: %', array_to_string(b, '; ') using errcode = '55000'; end if;
  select * into ap from agency_profile limit 1; select * into cu from customers where id = inv.customer_id;
  select r.route_name into route_name from routes r where r.id = cu.route_id;
  snap := jsonb_build_object(
    'agency', jsonb_build_object('legal_name', ap.legal_name, 'display_name', ap.display_name, 'address_line1', ap.address_line1, 'address_line2', ap.address_line2, 'locality', ap.locality,
       'city', ap.city, 'district', ap.district, 'state', ap.state, 'postal_code', ap.postal_code, 'phone', ap.phone, 'email', ap.email, 'gstin', ap.gstin, 'fssai_number', ap.fssai_number,
       'upi_id', ap.upi_id, 'upi_payee_name', to_jsonb(ap) -> 'upi_payee_name', 'owner_name', ap.owner_name, 'invoice_footer', ap.invoice_footer, 'invoice_declaration', ap.invoice_declaration, 'logo_file_id', ap.logo_file_id),
    'buyer', jsonb_build_object('shop_name', cu.shop_name, 'owner_name', cu.owner_name, 'customer_code', cu.customer_code, 'phone', cu.phone, 'address', cu.address, 'city', cu.city,
       'postal_code', cu.postal_code, 'gstin', cu.gstin, 'state', cu.state, 'route', route_name),
    'tax_enabled', ap.tax_enabled, 'vehicle_number', inv.vehicle_number, 'notes', inv.notes);
  update invoice_versions set snapshot = snap where id = inv.current_version_id;
  num := invoice_next_number();
  update invoices set invoice_number = num, status = 'ISSUED', invoice_date = now(), issued_at = now(), issued_by = actor, updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  if inv.order_id is not null then update orders set status = 'INVOICED' where id = inv.order_id and status = 'CONFIRMED'; end if;   -- delivered orders keep their status
  return p_invoice;
end $$;

create function invoice_cancel(p_invoice uuid, p_reason text) returns void language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status = 'CANCELLED' then return; end if;                            -- idempotent
  if inv.status = 'DRAFT' then
    update invoices set status = 'CANCELLED', cancelled_at = now(), cancelled_by = actor, cancel_reason = nullif(btrim(coalesce(p_reason, '')), ''), updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
    return;
  end if;
  if not app_is_admin() then raise exception 'only the administrator can cancel an issued invoice' using errcode = '42501'; end if;
  if p_reason is null or btrim(p_reason) = '' then raise exception 'a reason is required to cancel an issued invoice' using errcode = '22023'; end if;
  if exists (select 1 from payment_allocations where invoice_id = p_invoice) then raise exception 'this invoice has payments recorded and cannot be cancelled' using errcode = '55000'; end if;
  update invoices set status = 'CANCELLED', cancelled_at = now(), cancelled_by = actor, cancel_reason = btrim(p_reason), updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  update invoice_share_links set revoked_at = now(), revoked_by = actor where invoice_id = p_invoice and revoked_at is null;
end $$;

-- Correct an issued invoice: cancel it (administrator), then open a new draft copy that remembers what it replaces.
create function invoice_reissue_draft(p_invoice uuid, p_key text) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; lines jsonb; existing uuid;
begin
  select * into inv from invoices where id = p_invoice;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status <> 'CANCELLED' or inv.issued_at is null then raise exception 'only a cancelled, issued invoice can be re-issued' using errcode = '55000'; end if;
  select id into existing from invoices where replaces_invoice_id = p_invoice and status <> 'CANCELLED';
  if found then return existing; end if;
  select jsonb_agg(jsonb_build_object('product_id', product_id, 'packaging_option_id', packaging_option_id, 'quantity_pieces', quantity_pieces, 'rate_per_case', rate_per_case,
           'line_type', line_type, 'order_item_id', order_item_id) order by line_no) into lines from invoice_items where invoice_version_id = inv.current_version_id;
  return invoice_create_draft(inv.customer_id, inv.order_id, p_key, lines, inv.vehicle_number, inv.notes, p_invoice);
end $$;

create function invoice_record_payment(p_invoice uuid, p_amount numeric, p_method text, p_reference text) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); inv invoices%rowtype; v invoice_versions%rowtype; paid numeric; pay uuid;
begin
  select * into inv from invoices where id = p_invoice for update;
  if not found then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  if inv.status not in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED') or inv.issued_at is null then raise exception 'payments can only be recorded against an issued invoice' using errcode = '55000'; end if;
  select * into v from invoice_versions where id = inv.current_version_id;
  select coalesce(sum(allocated_amount), 0) into paid from payment_allocations where invoice_id = p_invoice;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then raise exception 'enter a positive amount with at most 2 decimals' using errcode = '22023'; end if;
  if p_amount > v.grand_total - paid then raise exception 'the payment is more than the % still due', (v.grand_total - paid) using errcode = '55000'; end if;
  insert into payments (customer_id, payment_reference, payment_method, amount, transaction_reference, received_by)
  values (inv.customer_id, next_doc_number('PAYMENT'), p_method::payment_method, p_amount, nullif(btrim(coalesce(p_reference, '')), ''), actor) returning id into pay;
  insert into payment_allocations (payment_id, invoice_id, allocated_amount) values (pay, p_invoice, p_amount);
  update invoice_versions set payment_status = case when paid + p_amount >= grand_total then 'PAID' else 'PARTIALLY_PAID' end where id = v.id;
  update invoices set updated_at = clock_timestamp(), updated_by = actor where id = p_invoice;
  return pay;
end $$;

-- 9. share links (no PDF is ever stored: the document is rendered on demand from the saved invoice) ------------------------------------------

create function invoice_share_create(p_invoice uuid, p_token_hash text, p_hours integer) returns timestamptz language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); inv invoices%rowtype; exp timestamptz;
begin
  if actor is null or not invoice_visible(p_invoice) then raise exception 'invoice not found' using errcode = 'P0002'; end if;
  select * into inv from invoices where id = p_invoice;
  if inv.issued_at is null or inv.status = 'CANCELLED' then raise exception 'only an issued, active invoice can be shared' using errcode = '55000'; end if;
  if p_hours is null or p_hours < 1 or p_hours > 720 then raise exception 'a share link lasts between 1 hour and 30 days' using errcode = '22023'; end if;
  if p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'invalid token' using errcode = '22023'; end if;
  exp := now() + make_interval(hours => p_hours);
  insert into invoice_share_links (invoice_id, token_hash, created_by, expires_at) values (p_invoice, p_token_hash, actor, exp);
  return exp;
end $$;

create function invoice_share_revoke(p_invoice uuid) returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := invoice_require_staff(); n int;
begin
  update invoice_share_links set revoked_at = now(), revoked_by = actor where invoice_id = p_invoice and revoked_at is null;
  get diagnostics n = row_count; return n;
end $$;

-- Public (no sign-in) lookup by the SHA-256 of the link token. Returns the saved document data of an issued, active invoice (the frozen snapshot, totals and lines),
-- from which the server renders the PDF on demand. Nothing for unknown, expired or revoked links or cancelled invoices.
create function invoice_share_document(p_token_hash text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare l invoice_share_links%rowtype; i invoices%rowtype; v invoice_versions%rowtype; lines jsonb; logo jsonb;
begin
  select * into l from invoice_share_links s where s.token_hash = p_token_hash and s.revoked_at is null and s.expires_at > now() for update;
  if not found then return null; end if;
  select * into i from invoices where id = l.invoice_id and issued_at is not null and status <> 'CANCELLED';
  if not found then return null; end if;
  select * into v from invoice_versions where id = i.current_version_id;
  select coalesce(jsonb_agg(jsonb_build_object('line_no', x.line_no, 'product_name', x.product_name_snapshot, 'hsn_code', x.hsn_code_snapshot, 'quantity_pieces', x.quantity_pieces,
         'pieces_per_case', x.pieces_per_case, 'rate_per_case', x.rate_per_case, 'unit_price', x.unit_price, 'line_total', x.line_total, 'line_type', x.line_type) order by x.line_no nulls last, x.id), '[]'::jsonb)
    into lines from invoice_items x where x.invoice_version_id = v.id;
  select jsonb_build_object('bucket', f.bucket_name, 'path', f.object_path) into logo from file_assets f
   where f.id::text = v.snapshot -> 'agency' ->> 'logo_file_id' and f.upload_status = 'UPLOADED';
  update invoice_share_links s set access_count = s.access_count + 1, last_accessed_at = now() where s.id = l.id;
  return jsonb_build_object('invoice_id', i.id, 'invoice_number', i.invoice_number, 'status', i.status, 'issued_at', i.issued_at, 'vehicle_number', i.vehicle_number,
    'snapshot', v.snapshot, 'subtotal', v.subtotal, 'cgst_total', v.cgst_total, 'sgst_total', v.sgst_total, 'igst_total', v.igst_total, 'round_off', v.round_off,
    'grand_total', v.grand_total, 'balance_payable', v.balance_payable, 'credit_available', v.credit_available, 'amount_payable', v.amount_payable, 'lines', lines, 'logo', logo);
end $$;

-- 10. the order-level entry point used by Phase 2 keeps its behaviour: staff only, one live invoice per order, issued in one step -----------
create or replace function order_invoice(p_order uuid) returns uuid language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare actor uuid := app_user_id(); o orders%rowtype; inv uuid; st text;
begin
  if actor is null or not app_is_staff() then raise exception 'only agency staff can issue an invoice' using errcode = '42501'; end if;
  select * into o from orders where id = p_order for update;
  if not found then raise exception 'order not found' using errcode = 'P0002'; end if;
  if o.status in ('SUBMITTED', 'CANCELLED') then raise exception 'an invoice can only be issued for a confirmed order' using errcode = '55000'; end if;
  if exists (select 1 from invoices where order_id = p_order and status <> 'CANCELLED') then raise exception 'this order already has an invoice' using errcode = '55000'; end if;
  inv := invoice_create_draft(null, p_order, null, null, null, null);
  return invoice_issue_draft(inv);
end $$;

-- 11. privileges ---------------------------------------------------------------------------------------------------------------------------
revoke all on function invoice_require_staff(), invoice_visible(uuid), invoice_customer_outstanding(uuid, uuid), invoice_write_lines(uuid, jsonb), invoice_blockers(uuid),
  invoice_create_draft(uuid, uuid, text, jsonb, text, text, uuid), invoice_save_draft(uuid, jsonb, text, text, timestamptz), invoice_next_number(), invoice_issue_draft(uuid),
  invoice_cancel(uuid, text), invoice_reissue_draft(uuid, text), invoice_record_payment(uuid, numeric, text, text),
  invoice_share_create(uuid, text, integer), invoice_share_revoke(uuid), invoice_share_document(text) from public;
grant execute on function invoice_visible(uuid), invoice_blockers(uuid), invoice_create_draft(uuid, uuid, text, jsonb, text, text, uuid), invoice_save_draft(uuid, jsonb, text, text, timestamptz),
  invoice_issue_draft(uuid), invoice_cancel(uuid, text), invoice_reissue_draft(uuid, text), invoice_record_payment(uuid, numeric, text, text),
  invoice_share_create(uuid, text, integer), invoice_share_revoke(uuid), invoice_share_document(text), invoice_customer_outstanding(uuid, uuid) to inaivo_app;

-- Keep every INAIVO function pinned (0007 pins once; `create or replace` without a SET clause drops the pin). Idempotent.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig from pg_proc p
           where p.pronamespace = 'public'::regnamespace and p.proname <> 'rls_auto_enable'
             and p.proname not in ('app_user_id', 'app_role', 'app_flag', 'app_is_staff', 'app_is_admin')
             and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
             and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%') loop
    execute format('alter function %s set search_path = public, pg_temp', f.sig);
  end loop;
end $$;
