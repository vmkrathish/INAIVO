-- INAIVO single-agency schema, part 1: extensions, enums, tables, indexes. No tenant columns anywhere.
create schema if not exists extensions;
create extension if not exists btree_gist with schema extensions;

create type user_role as enum ('ADMIN','OFFICE_STAFF','SALESMAN','CUSTOMER');
create type user_status as enum ('ACTIVE','INACTIVE','SUSPENDED');
create type product_status as enum ('PENDING','APPROVED','REJECTED','INACTIVE');
create type approval_status as enum ('PENDING','APPROVED','REJECTED');
create type change_request_type as enum ('NEW_PRODUCT','PRODUCT_UPDATE','PRICE_UPDATE');
create type location_type as enum ('GODOWN','VEHICLE');
create type inward_status as enum ('PENDING','APPROVED','REJECTED');
create type decision_action as enum ('APPROVED','REJECTED');
create type payment_method as enum ('CASH','UPI','BANK_TRANSFER','OTHER');
create type payout_method as enum ('CASH','UPI');
create type shop_stock_source as enum ('AGENCY_DELIVERY','CUSTOMER_REPORTED','CORRECTION');
create type ack_action as enum ('ACCEPTED','QUERIED');

-- A. agency profile (single row), users, sessions ------------------------------------------------
create table agency_profile (
  id smallint primary key default 1 check (id = 1),
  legal_name varchar(200) not null, display_name varchar(200) not null,
  gstin varchar(15) check (gstin is null or gstin ~ '^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$'),
  address_line1 text not null, address_line2 text, city varchar(100) not null, state varchar(100) not null,
  postal_code varchar(15) not null, country_code char(2) not null default 'IN',
  phone varchar(20) not null, email varchar(255) not null, logo_file_id uuid,
  invoice_prefix varchar(20) not null default 'INV', invoice_footer text,
  timezone varchar(64) not null default 'Asia/Kolkata', currency_code char(3) not null default 'INR',
  tax_enabled boolean not null default true,
  updated_by uuid,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);

create table users (
  id uuid primary key default gen_random_uuid(),
  full_name varchar(150) not null,
  email varchar(255) check (email is null or email = lower(email)),
  phone varchar(20) not null check (phone ~ '^[0-9+]{8,20}$'),
  password_hash text not null,
  role user_role not null, status user_status not null default 'ACTIVE',
  failed_login_count integer not null default 0 check (failed_login_count >= 0),
  locked_until timestamptz, last_login_at timestamptz,
  created_by uuid references users(id), updated_by uuid references users(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  constraint uq_users_phone unique (phone)
);
create unique index uq_users_email on users (email) where email is not null;
create index ix_users_role_status on users (role, status);
alter table agency_profile add constraint fk_agency_profile_updated_by foreign key (updated_by) references users(id);

create table refresh_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  token_hash text not null unique, family_id uuid not null,
  expires_at timestamptz not null, revoked_at timestamptz, replaced_by uuid references refresh_tokens(id),
  created_at timestamptz not null default now(), device_info jsonb
);
create index ix_refresh_tokens_family on refresh_tokens (family_id);
create index ix_refresh_tokens_user on refresh_tokens (user_id);

create table device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  family_id uuid, platform varchar(10) not null check (platform in ('android','ios','web')),
  fcm_token varchar(400) not null unique,
  created_at timestamptz not null default now(), last_seen_at timestamptz not null default now()
);
create index ix_device_tokens_user on device_tokens (user_id);

create table file_assets (
  id uuid primary key default gen_random_uuid(),
  bucket_name varchar(100) not null check (bucket_name in ('agency-assets','product-images','invoice-pdfs','return-evidence','user-avatars','announcement-assets')),
  object_path text not null unique, original_filename varchar(255) not null, mime_type varchar(150) not null,
  file_size_bytes bigint not null check (file_size_bytes > 0),
  owner_user_id uuid references users(id), entity_type varchar(100), entity_id uuid,
  visibility varchar(20) not null default 'PRIVATE' check (visibility = 'PRIVATE'),
  upload_status varchar(20) not null default 'PENDING' check (upload_status in ('PENDING','UPLOADED')),
  uploaded_at timestamptz, created_at timestamptz not null default now()
);
create index ix_file_assets_owner on file_assets (owner_user_id);
create index ix_file_assets_entity on file_assets (entity_type, entity_id);
alter table agency_profile add constraint fk_agency_profile_logo foreign key (logo_file_id) references file_assets(id);

-- B. routes, customers, assignments (history kept, never overwritten) ---------------------------------
create table routes (
  id uuid primary key default gen_random_uuid(), route_name varchar(150) not null unique, description text,
  active boolean not null default true, created_at timestamptz not null default now()
);
create table customers (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references users(id),
  shop_name varchar(200) not null, owner_name varchar(150) not null,
  gstin varchar(15) check (gstin is null or gstin ~ '^[0-3][0-9][A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$'),
  address text not null, city varchar(100) not null, postal_code varchar(15) not null, phone varchar(20) not null,
  route_id uuid references routes(id), credit_limit numeric(14,2) not null default 0 check (credit_limit >= 0),
  status varchar(20) not null default 'ACTIVE' check (status in ('ACTIVE','INACTIVE','SUSPENDED')),
  created_by uuid references users(id), updated_by uuid references users(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index ix_customers_route on customers (route_id);
create index ix_customers_shop_name on customers (lower(shop_name));
create table salesman_route_assignments (
  id uuid primary key default gen_random_uuid(),
  salesman_id uuid not null references users(id), route_id uuid not null references routes(id),
  effective_from date not null, effective_to date check (effective_to is null or effective_to >= effective_from),
  created_at timestamptz not null default now(),
  exclude using gist (salesman_id with =, route_id with =, daterange(effective_from, effective_to, '[]') with &&)
);
create index ix_sra_salesman on salesman_route_assignments (salesman_id, effective_from);
create table customer_route_assignments (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references customers(id), route_id uuid not null references routes(id),
  effective_from date not null, effective_to date check (effective_to is null or effective_to >= effective_from),
  exclude using gist (customer_id with =, daterange(effective_from, effective_to, '[]') with &&)
);
create index ix_cra_route on customer_route_assignments (route_id, effective_from);

-- C. catalogue, packaging, pricing ----------------------------------------------------------------------
create table manufacturers (
  id uuid primary key default gen_random_uuid(), name varchar(150) not null unique, contact_details jsonb,
  active boolean not null default true, created_at timestamptz not null default now()
);
create table brands (
  id uuid primary key default gen_random_uuid(), name varchar(120) not null,
  manufacturer_id uuid references manufacturers(id), active boolean not null default true,
  unique (name, manufacturer_id)
);
create table categories (
  id uuid primary key default gen_random_uuid(), name varchar(120) not null,
  parent_id uuid references categories(id), description text, active boolean not null default true,
  check (parent_id is null or parent_id <> id)
);
create unique index uq_categories_name on categories (name, coalesce(parent_id, '00000000-0000-0000-0000-000000000000'::uuid));
create table hsn_tax_codes (
  id uuid primary key default gen_random_uuid(), hsn_code varchar(20) not null unique, description text not null,
  tax_rate numeric(5,2) not null check (tax_rate between 0 and 100),
  cgst_rate numeric(5,2) not null check (cgst_rate >= 0), sgst_rate numeric(5,2) not null check (sgst_rate >= 0),
  igst_rate numeric(5,2) not null check (igst_rate >= 0), active boolean not null default true,
  check (cgst_rate + sgst_rate = tax_rate and igst_rate = tax_rate)
);
create table products (
  id uuid primary key default gen_random_uuid(), product_code varchar(60) not null unique, name varchar(200) not null,
  description text, brand_id uuid references brands(id), category_id uuid not null references categories(id),
  manufacturer_id uuid references manufacturers(id), hsn_code varchar(20) references hsn_tax_codes(hsn_code),
  tax_rate numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  barcode varchar(100), image_file_id uuid references file_assets(id),
  status product_status not null default 'PENDING',
  created_by uuid not null references users(id), updated_by uuid references users(id),
  approved_by uuid references users(id), approved_at timestamptz, rejection_reason text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check ((status = 'APPROVED') = (approved_at is not null and approved_by is not null) or status in ('INACTIVE','REJECTED') or status = 'PENDING')
);
create unique index uq_products_barcode on products (barcode) where barcode is not null;
create index ix_products_status on products (status);
create index ix_products_category on products (category_id);
create index ix_products_brand on products (brand_id);
create index ix_products_name on products (lower(name));
create table product_packaging_options (
  id uuid primary key default gen_random_uuid(), product_id uuid not null references products(id),
  unit_code varchar(30) not null check (unit_code in ('CASE','HALF_CASE','QUARTER_CASE','PIECE')),
  display_name varchar(60) not null, piece_quantity bigint not null check (piece_quantity > 0),
  customer_order_allowed boolean not null default true, office_order_allowed boolean not null default true,
  active boolean not null default true, created_at timestamptz not null default now(),
  unique (product_id, unit_code), unique (id, product_id),
  check (unit_code <> 'PIECE' or piece_quantity = 1)
);
create table price_categories (
  id uuid primary key default gen_random_uuid(), name varchar(120) not null unique, description text,
  active boolean not null default true, created_at timestamptz not null default now()
);
create table price_category_products (
  id uuid primary key default gen_random_uuid(),
  price_category_id uuid not null references price_categories(id), product_id uuid not null references products(id),
  effective_from timestamptz not null default now(), effective_to timestamptz check (effective_to is null or effective_to > effective_from),
  exclude using gist (product_id with =, tstzrange(effective_from, effective_to) with &&)
);
create index ix_pcp_category on price_category_products (price_category_id);
create table product_prices (
  id uuid primary key default gen_random_uuid(), product_id uuid not null references products(id),
  price_category_id uuid references price_categories(id),
  full_case_price numeric(14,2) not null check (full_case_price >= 0), piece_price numeric(14,4) not null check (piece_price >= 0),
  effective_from timestamptz not null, effective_to timestamptz check (effective_to is null or effective_to > effective_from),
  approval_status approval_status not null default 'PENDING', approved_by uuid references users(id), approved_at timestamptz,
  rejection_reason text, created_by uuid not null references users(id), created_at timestamptz not null default now(),
  exclude using gist (product_id with =, (coalesce(price_category_id, '00000000-0000-0000-0000-000000000000'::uuid)) with =,
                      tstzrange(effective_from, effective_to) with &&) where (approval_status = 'APPROVED')
);
create index ix_product_prices_lookup on product_prices (product_id, approval_status, effective_from desc);
create table product_change_requests (
  id uuid primary key default gen_random_uuid(), product_id uuid references products(id),
  request_type change_request_type not null, proposed_data jsonb not null,
  status approval_status not null default 'PENDING', requested_by uuid not null references users(id),
  reviewed_by uuid references users(id), review_note text, reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index ix_pcr_status on product_change_requests (status, created_at);

-- D. suppliers, purchasing, locations, stock ---------------------------------------------------------------
create table suppliers (
  id uuid primary key default gen_random_uuid(), name varchar(200) not null,
  gstin varchar(15), phone varchar(20), address text, active boolean not null default true, created_at timestamptz not null default now()
);
create table purchase_orders (
  id uuid primary key default gen_random_uuid(), purchase_number varchar(50) not null unique,
  supplier_id uuid not null references suppliers(id), order_date date not null, expected_date date,
  status varchar(30) not null default 'DRAFT' check (status in ('DRAFT','ORDERED','RECEIVED','CANCELLED')),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0), tax_total numeric(14,2) not null default 0 check (tax_total >= 0),
  grand_total numeric(14,2) not null default 0, created_by uuid not null references users(id), created_at timestamptz not null default now(),
  check (grand_total = subtotal + tax_total)
);
create index ix_po_supplier on purchase_orders (supplier_id, order_date desc);
create table purchase_order_items (
  id uuid primary key default gen_random_uuid(), purchase_order_id uuid not null references purchase_orders(id),
  product_id uuid not null references products(id), quantity_pieces bigint not null check (quantity_pieces > 0),
  unit_cost numeric(14,4) not null check (unit_cost >= 0), tax_rate numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  line_total numeric(14,2) not null check (line_total >= 0)
);
create index ix_poi_po on purchase_order_items (purchase_order_id);
create table vehicles (
  id uuid primary key default gen_random_uuid(), registration_number varchar(30) not null unique,
  vehicle_name varchar(100) not null, active boolean not null default true
);
create table stock_locations (
  id uuid primary key default gen_random_uuid(), name varchar(150) not null unique, location_type location_type not null,
  vehicle_id uuid unique references vehicles(id), active boolean not null default true, created_at timestamptz not null default now(),
  check ((location_type = 'VEHICLE') = (vehicle_id is not null))
);
create table vehicle_assignments (
  id uuid primary key default gen_random_uuid(), vehicle_id uuid not null references vehicles(id),
  salesman_id uuid not null references users(id), assigned_from timestamptz not null,
  assigned_to timestamptz check (assigned_to is null or assigned_to > assigned_from),
  exclude using gist (vehicle_id with =, tstzrange(assigned_from, assigned_to) with &&)
);
create index ix_va_salesman on vehicle_assignments (salesman_id, assigned_from desc);
create table stock_inwards (
  id uuid primary key default gen_random_uuid(), inward_number varchar(50) not null unique,
  purchase_order_id uuid references purchase_orders(id), supplier_id uuid references suppliers(id),
  inward_date timestamptz not null default now(), destination_location_id uuid not null references stock_locations(id),
  status inward_status not null default 'PENDING', submitted_by uuid not null references users(id),
  approved_by uuid references users(id), approved_at timestamptz, notes text,
  check (status = 'PENDING' or (approved_by is not null and approved_at is not null))
);
create index ix_inward_status on stock_inwards (status, inward_date desc);
create table stock_inward_items (
  id uuid primary key default gen_random_uuid(), stock_inward_id uuid not null references stock_inwards(id),
  product_id uuid not null references products(id), quantity_pieces bigint not null check (quantity_pieces > 0),
  unit_cost numeric(14,4) not null default 0 check (unit_cost >= 0), unique (stock_inward_id, product_id)
);
create table stock_approvals (
  id uuid primary key default gen_random_uuid(), stock_inward_id uuid not null references stock_inwards(id),
  action decision_action not null, action_by uuid not null references users(id), reason text,
  created_at timestamptz not null default now(), unique (stock_inward_id)
);
create table stock_movements (
  id uuid primary key default gen_random_uuid(), product_id uuid not null references products(id),
  stock_location_id uuid not null references stock_locations(id), movement_type varchar(40) not null check (movement_type ~ '^[A-Z_]+$'),
  quantity_delta_pieces bigint not null check (quantity_delta_pieces <> 0), reference_type varchar(40) not null, reference_id uuid,
  unit_cost numeric(14,4), created_by uuid not null references users(id), created_at timestamptz not null default now(), notes text
);
create index ix_sm_product_location on stock_movements (product_id, stock_location_id, created_at);
create index ix_sm_reference on stock_movements (reference_type, reference_id);
create unique index uq_sm_inward_once on stock_movements (reference_type, reference_id, product_id, stock_location_id) where movement_type = 'INWARD_APPROVED';
create table stock_balances (
  id uuid primary key default gen_random_uuid(), product_id uuid not null references products(id),
  stock_location_id uuid not null references stock_locations(id), quantity_pieces bigint not null default 0 check (quantity_pieces >= 0),
  updated_at timestamptz not null default now(), unique (product_id, stock_location_id)
);
create index ix_sb_location on stock_balances (stock_location_id);

-- E. vehicle loading ------------------------------------------------------------------------------------------
create table vehicle_loads (
  id uuid primary key default gen_random_uuid(), vehicle_id uuid not null references vehicles(id),
  salesman_id uuid not null references users(id), direction varchar(10) not null default 'LOAD' check (direction in ('LOAD','UNLOAD')),
  load_date timestamptz not null default now(), status varchar(30) not null default 'PENDING' check (status in ('PENDING','APPROVED','REJECTED')),
  created_by uuid not null references users(id), approved_by uuid references users(id)
);
create index ix_vl_vehicle on vehicle_loads (vehicle_id, load_date desc);
create table vehicle_load_items (
  id uuid primary key default gen_random_uuid(), vehicle_load_id uuid not null references vehicle_loads(id),
  product_id uuid not null references products(id), quantity_pieces bigint not null check (quantity_pieces > 0),
  unique (vehicle_load_id, product_id)
);

-- F. orders and prebooking -------------------------------------------------------------------------------------
create table orders (
  id uuid primary key default gen_random_uuid(), order_number varchar(50) not null unique,
  customer_id uuid not null references customers(id), salesman_id uuid references users(id), order_date timestamptz not null default now(),
  status varchar(30) not null default 'SUBMITTED' check (status in ('SUBMITTED','CONFIRMED','INVOICED','PARTIALLY_DELIVERED','DELIVERED','CANCELLED')),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0), discount_total numeric(14,2) not null default 0 check (discount_total >= 0),
  tax_total numeric(14,2) not null default 0 check (tax_total >= 0), grand_total numeric(14,2) not null default 0,
  notes text, created_by uuid not null references users(id), created_at timestamptz not null default now(),
  check (grand_total = subtotal - discount_total + tax_total)
);
create index ix_orders_customer on orders (customer_id, order_date desc);
create index ix_orders_salesman on orders (salesman_id, order_date desc);
create index ix_orders_status on orders (status, order_date desc);
create table order_items (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references orders(id),
  product_id uuid not null references products(id), packaging_option_id uuid not null,
  ordered_quantity bigint not null check (ordered_quantity > 0), quantity_pieces bigint not null check (quantity_pieces > 0),
  unit_price numeric(14,4) not null check (unit_price >= 0), line_total numeric(14,2) not null check (line_total >= 0),
  product_name_snapshot varchar(200) not null, product_code_snapshot varchar(60) not null,
  foreign key (packaging_option_id, product_id) references product_packaging_options (id, product_id)
);
create index ix_oi_order on order_items (order_id);
create index ix_oi_product on order_items (product_id);
create table prebookings (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null references customers(id),
  product_id uuid not null references products(id), requested_quantity_pieces bigint not null check (requested_quantity_pieces > 0),
  status varchar(30) not null default 'REQUESTED' check (status in ('REQUESTED','NOTIFIED','CONFIRMED','EXPIRED','CANCELLED')),
  notified_at timestamptz, confirmed_at timestamptz, created_at timestamptz not null default now()
);
create index ix_prebook_product on prebookings (product_id, status);
create index ix_prebook_customer on prebookings (customer_id, created_at desc);

-- G. invoices (immutable versions) -------------------------------------------------------------------------
create table invoices (
  id uuid primary key default gen_random_uuid(), invoice_number varchar(50) not null unique,
  customer_id uuid not null references customers(id), order_id uuid references orders(id), current_version_id uuid,
  invoice_date timestamptz not null default now(),
  status varchar(30) not null default 'ISSUED' check (status in ('ISSUED','REVISION_PENDING','ACKNOWLEDGED','CANCELLED')),
  created_by uuid not null references users(id), created_at timestamptz not null default now()
);
create index ix_invoices_customer on invoices (customer_id, invoice_date desc);
create index ix_invoices_order on invoices (order_id);
create table invoice_versions (
  id uuid primary key default gen_random_uuid(), invoice_id uuid not null references invoices(id), version_number integer not null check (version_number >= 1),
  subtotal numeric(14,2) not null check (subtotal >= 0), discount_total numeric(14,2) not null default 0 check (discount_total >= 0),
  cgst_total numeric(14,2) not null default 0 check (cgst_total >= 0), sgst_total numeric(14,2) not null default 0 check (sgst_total >= 0),
  igst_total numeric(14,2) not null default 0 check (igst_total >= 0), wallet_adjustment numeric(14,2) not null default 0 check (wallet_adjustment >= 0),
  round_off numeric(14,2) not null default 0, grand_total numeric(14,2) not null,
  payment_status varchar(30) not null default 'UNPAID' check (payment_status in ('UNPAID','PARTIALLY_PAID','PAID')),
  revision_reason text, created_by uuid not null references users(id), created_at timestamptz not null default now(),
  unique (invoice_id, version_number), unique (invoice_id, id),
  check (grand_total = subtotal - discount_total + cgst_total + sgst_total + igst_total - wallet_adjustment + round_off)
);
alter table invoices add constraint fk_invoices_current_version foreign key (id, current_version_id)
  references invoice_versions (invoice_id, id) deferrable initially deferred;
create table invoice_items (
  id uuid primary key default gen_random_uuid(), invoice_version_id uuid not null references invoice_versions(id),
  product_id uuid not null references products(id), product_name_snapshot varchar(200) not null, hsn_code_snapshot varchar(20),
  quantity_pieces bigint not null check (quantity_pieces > 0), unit_price numeric(14,4) not null check (unit_price >= 0),
  discount numeric(14,2) not null default 0 check (discount >= 0), tax_rate numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  cgst_amount numeric(14,2) not null default 0 check (cgst_amount >= 0), sgst_amount numeric(14,2) not null default 0 check (sgst_amount >= 0),
  igst_amount numeric(14,2) not null default 0 check (igst_amount >= 0), line_total numeric(14,2) not null check (line_total >= 0),
  check (igst_amount = 0 or (cgst_amount = 0 and sgst_amount = 0))
);
create index ix_ii_version on invoice_items (invoice_version_id);
create table invoice_acknowledgements (
  id uuid primary key default gen_random_uuid(), invoice_version_id uuid not null references invoice_versions(id),
  customer_id uuid not null references customers(id), action ack_action not null, note text,
  acknowledged_at timestamptz not null default now()
);
create unique index uq_ack_accepted_once on invoice_acknowledgements (invoice_version_id) where action = 'ACCEPTED';
create index ix_ack_customer on invoice_acknowledgements (customer_id, acknowledged_at desc);

-- H. delivery ------------------------------------------------------------------------------------------------------
create table deliveries (
  id uuid primary key default gen_random_uuid(), order_id uuid not null references orders(id), delivery_number varchar(50) not null unique,
  assigned_salesman_id uuid references users(id),
  status varchar(30) not null default 'PENDING' check (status in ('PENDING','SCHEDULED','OUT_FOR_DELIVERY','DELIVERED','PARTIALLY_DELIVERED','FAILED','CANCELLED')),
  scheduled_at timestamptz, delivered_at timestamptz, created_at timestamptz not null default now()
);
create index ix_deliveries_order on deliveries (order_id);
create index ix_deliveries_salesman on deliveries (assigned_salesman_id, status);
create table delivery_items (
  id uuid primary key default gen_random_uuid(), delivery_id uuid not null references deliveries(id),
  product_id uuid not null references products(id), quantity_pieces bigint not null check (quantity_pieces > 0),
  delivered_quantity_pieces bigint not null default 0 check (delivered_quantity_pieces >= 0),
  returned_quantity_pieces bigint not null default 0 check (returned_quantity_pieces >= 0),
  check (delivered_quantity_pieces + returned_quantity_pieces <= quantity_pieces)
);
create index ix_di_delivery on delivery_items (delivery_id);
create table delivery_reminders (
  id uuid primary key default gen_random_uuid(), delivery_id uuid not null references deliveries(id),
  reminder_type varchar(30) not null check (reminder_type in ('FIRST_DAY','REPEAT_3H')), scheduled_at timestamptz not null, sent_at timestamptz,
  acknowledged_by uuid references users(id), acknowledged_at timestamptz,
  status varchar(30) not null default 'SCHEDULED' check (status in ('SCHEDULED','SENT','ACKNOWLEDGED','STOPPED'))
);
create index ix_dr_due on delivery_reminders (status, scheduled_at);

-- I. payments, collections, settlements -----------------------------------------------------------------------------
create table payments (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null references customers(id),
  payment_reference varchar(60) not null unique, payment_method payment_method not null, amount numeric(14,2) not null check (amount > 0),
  transaction_reference varchar(150), status varchar(30) not null default 'CONFIRMED' check (status in ('PENDING','CONFIRMED','FAILED','REVERSED')),
  received_by uuid not null references users(id), received_at timestamptz not null default now()
);
create index ix_payments_customer on payments (customer_id, received_at desc);
create table payment_allocations (
  id uuid primary key default gen_random_uuid(), payment_id uuid not null references payments(id), invoice_id uuid not null references invoices(id),
  allocated_amount numeric(14,2) not null check (allocated_amount > 0), created_at timestamptz not null default now(), unique (payment_id, invoice_id)
);
create index ix_pa_invoice on payment_allocations (invoice_id);
create table collections (
  id uuid primary key default gen_random_uuid(), salesman_id uuid not null references users(id), customer_id uuid not null references customers(id),
  payment_id uuid not null unique references payments(id), collection_date timestamptz not null default now(),
  amount numeric(14,2) not null check (amount > 0), settlement_status varchar(30) not null default 'UNSETTLED' check (settlement_status in ('UNSETTLED','SETTLED'))
);
create index ix_collections_salesman on collections (salesman_id, settlement_status);
create table salesman_settlements (
  id uuid primary key default gen_random_uuid(), salesman_id uuid not null references users(id), settlement_date date not null,
  expected_cash numeric(14,2) not null default 0 check (expected_cash >= 0), actual_cash numeric(14,2) not null default 0 check (actual_cash >= 0),
  expected_upi numeric(14,2) not null default 0 check (expected_upi >= 0), actual_upi numeric(14,2) not null default 0 check (actual_upi >= 0),
  shortage_amount numeric(14,2) not null default 0 check (shortage_amount >= 0), excess_amount numeric(14,2) not null default 0 check (excess_amount >= 0),
  status varchar(30) not null default 'SUBMITTED' check (status in ('SUBMITTED','REVIEWED','CLOSED')), reviewed_by uuid references users(id), notes text,
  unique (salesman_id, settlement_date)
);

-- J. returns and wallet --------------------------------------------------------------------------------------------------
create table returns (
  id uuid primary key default gen_random_uuid(), return_number varchar(50) not null unique, customer_id uuid not null references customers(id),
  invoice_id uuid references invoices(id), status varchar(30) not null default 'REQUESTED' check (status in ('REQUESTED','APPROVED','REJECTED','COMPLETED')),
  requested_at timestamptz not null default now(), reviewed_by uuid references users(id), reviewed_at timestamptz, reason text
);
create index ix_returns_customer on returns (customer_id, requested_at desc);
create table return_items (
  id uuid primary key default gen_random_uuid(), return_id uuid not null references returns(id), product_id uuid not null references products(id),
  quantity_pieces bigint not null check (quantity_pieces > 0), approved_quantity_pieces bigint not null default 0 check (approved_quantity_pieces >= 0),
  unit_value numeric(14,4) not null check (unit_value >= 0), approved_value numeric(14,2) not null default 0 check (approved_value >= 0),
  check (approved_quantity_pieces <= quantity_pieces)
);
create index ix_ri_return on return_items (return_id);
create table wallet_accounts (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null unique references customers(id),
  currency_code char(3) not null default 'INR', balance numeric(14,2) not null default 0 check (balance >= 0), created_at timestamptz not null default now()
);
create table wallet_transactions (
  id uuid primary key default gen_random_uuid(), wallet_account_id uuid not null references wallet_accounts(id),
  transaction_type varchar(30) not null check (transaction_type in ('RETURN_CREDIT','INVOICE_ADJUSTMENT','PAYOUT','PAYOUT_REVERSAL','MANUAL_CREDIT','MANUAL_DEBIT')),
  amount numeric(14,2) not null check (amount <> 0), reference_type varchar(40) not null, reference_id uuid,
  idempotency_key varchar(100) not null unique, created_by uuid references users(id), created_at timestamptz not null default now(), notes text
);
create index ix_wt_account on wallet_transactions (wallet_account_id, created_at);
create table wallet_payout_requests (
  id uuid primary key default gen_random_uuid(), wallet_account_id uuid not null references wallet_accounts(id),
  amount numeric(14,2) not null check (amount > 0), payout_method payout_method not null, payout_reference varchar(150),
  status varchar(30) not null default 'REQUESTED' check (status in ('REQUESTED','APPROVED','PAID','REJECTED')),
  requested_at timestamptz not null default now(), processed_by uuid references users(id), processed_at timestamptz
);
create index ix_wpr_account on wallet_payout_requests (wallet_account_id, status);

-- K. retail shop stock ----------------------------------------------------------------------------------------------------
create table shop_stock_movements (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null references customers(id), product_id uuid not null references products(id),
  quantity_delta_pieces bigint not null check (quantity_delta_pieces <> 0), movement_type varchar(30) not null check (movement_type ~ '^[A-Z_]+$'),
  source shop_stock_source not null, reference_id uuid, recorded_by uuid not null references users(id),
  recorded_at timestamptz not null default now(), notes text
);
create index ix_ssm_customer_product on shop_stock_movements (customer_id, product_id, recorded_at);

-- L. notifications, announcements, complaints, audit ---------------------------------------------------------------------
create table notifications (
  id uuid primary key default gen_random_uuid(), recipient_user_id uuid not null references users(id) on delete cascade,
  title varchar(200) not null, body text not null, notification_type varchar(50) not null,
  reference_type varchar(50), reference_id uuid, dedupe_key varchar(150), read_at timestamptz, created_at timestamptz not null default now()
);
create index ix_notifications_user on notifications (recipient_user_id, read_at, created_at desc);
create unique index uq_notifications_dedupe on notifications (recipient_user_id, dedupe_key) where dedupe_key is not null;
create table notification_deliveries (
  id uuid primary key default gen_random_uuid(), notification_id uuid not null references notifications(id) on delete cascade,
  device_token_id uuid references device_tokens(id) on delete set null, channel varchar(10) not null default 'push',
  status varchar(12) not null check (status in ('SENT','FAILED','NO_DEVICE')), error text, attempted_at timestamptz not null default now()
);
create index ix_nd_notification on notification_deliveries (notification_id);
create table announcements (
  id uuid primary key default gen_random_uuid(), title varchar(200) not null, body text not null, published_by uuid not null references users(id),
  published_at timestamptz, expires_at timestamptz, status varchar(30) not null default 'DRAFT' check (status in ('DRAFT','PUBLISHED','EXPIRED'))
);
create table complaints (
  id uuid primary key default gen_random_uuid(), complaint_number varchar(50) not null unique, customer_id uuid not null references customers(id),
  category varchar(100) not null, subject varchar(200) not null, description text not null,
  status varchar(30) not null default 'OPEN' check (status in ('OPEN','IN_PROGRESS','RESOLVED','CLOSED')),
  assigned_to uuid references users(id), created_at timestamptz not null default now(), resolved_at timestamptz
);
create index ix_complaints_customer on complaints (customer_id, created_at desc);
create index ix_complaints_status on complaints (status, assigned_to);
create table complaint_updates (
  id uuid primary key default gen_random_uuid(), complaint_id uuid not null references complaints(id), updated_by uuid not null references users(id),
  status varchar(30) not null check (status in ('OPEN','IN_PROGRESS','RESOLVED','CLOSED')), comment text not null, created_at timestamptz not null default now()
);
create index ix_cu_complaint on complaint_updates (complaint_id, created_at);
create table audit_logs (
  id uuid primary key default gen_random_uuid(), actor_user_id uuid references users(id), action varchar(100) not null, entity_type varchar(100) not null,
  entity_id uuid, before_data jsonb, after_data jsonb, request_id varchar(100), ip_address inet, created_at timestamptz not null default now()
);
create index ix_audit_entity on audit_logs (entity_type, entity_id, created_at desc);
create index ix_audit_actor on audit_logs (actor_user_id, created_at desc);

-- M. reliability and configuration -----------------------------------------------------------------------------------------
create table idempotency_keys (
  id uuid primary key default gen_random_uuid(), key varchar(150) not null unique, user_id uuid references users(id), operation varchar(100) not null,
  request_hash text not null, response_status integer, response_body jsonb, expires_at timestamptz not null, created_at timestamptz not null default now()
);
create index ix_idem_expiry on idempotency_keys (expires_at);
create table outbox_events (
  id uuid primary key default gen_random_uuid(), event_type varchar(120) not null, aggregate_type varchar(100) not null, aggregate_id uuid not null,
  payload jsonb not null, dedupe_key varchar(150) unique, status varchar(30) not null default 'PENDING' check (status in ('PENDING','PROCESSED','FAILED')),
  attempts integer not null default 0 check (attempts >= 0), last_error text, next_attempt_at timestamptz default now(), processed_at timestamptz,
  created_at timestamptz not null default now()
);
create index ix_outbox_due on outbox_events (status, next_attempt_at);
create table app_settings (
  id uuid primary key default gen_random_uuid(), setting_key varchar(120) not null unique, setting_value jsonb not null,
  updated_by uuid references users(id), updated_at timestamptz not null default now()
);
create table free_supply_entries (
  id uuid primary key default gen_random_uuid(), customer_id uuid not null references customers(id), product_id uuid not null references products(id),
  order_id uuid references orders(id), quantity_pieces bigint not null check (quantity_pieces > 0), reason text,
  issued_by uuid not null references users(id), created_at timestamptz not null default now()
);
create index ix_fse_customer on free_supply_entries (customer_id, created_at desc);

-- supplementary indexes on foreign keys that are joined or searched (accountability columns such as created_by are deliberately not indexed)
create index ix_order_items_packaging on order_items (packaging_option_id, product_id);
create index ix_delivery_items_product on delivery_items (product_id);
create index ix_invoice_items_product on invoice_items (product_id);
create index ix_poi_product on purchase_order_items (product_id);
create index ix_return_items_product on return_items (product_id);
create index ix_ssm_product on shop_stock_movements (product_id);
create index ix_sii_product on stock_inward_items (product_id);
create index ix_vli_product on vehicle_load_items (product_id);
create index ix_fse_product on free_supply_entries (product_id);
create index ix_fse_order on free_supply_entries (order_id);
create index ix_pcr_product on product_change_requests (product_id);
create index ix_product_prices_category on product_prices (price_category_id);
create index ix_products_manufacturer on products (manufacturer_id);
create index ix_products_hsn on products (hsn_code);
create index ix_brands_manufacturer on brands (manufacturer_id);
create index ix_categories_parent on categories (parent_id);
create index ix_collections_customer on collections (customer_id);
create index ix_dr_delivery on delivery_reminders (delivery_id);
create index ix_sm_location on stock_movements (stock_location_id);
create index ix_inwards_destination on stock_inwards (destination_location_id);
create index ix_inwards_supplier on stock_inwards (supplier_id);
create index ix_inwards_po on stock_inwards (purchase_order_id);
create index ix_sra_route on salesman_route_assignments (route_id);
create index ix_returns_invoice on returns (invoice_id);
create index ix_nd_device on notification_deliveries (device_token_id);
create index ix_idem_user on idempotency_keys (user_id);
create index ix_vl_salesman on vehicle_loads (salesman_id);
