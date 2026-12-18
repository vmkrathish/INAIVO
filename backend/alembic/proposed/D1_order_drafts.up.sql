-- D1: order drafts (PROPOSED, not numbered, NOT applied to production). A DEDICATED draft model: nothing here touches the orders table, its status constraint, its policies,
-- its triggers or any order listing, so existing production data and the migration history are unaffected. A draft is the creator's private working copy of
-- "customer + product lines (case / loose-piece quantities) + note". It stores NO prices, creates NO invoice / payment / reservation / stock movement, and becomes a real
-- order only through the existing order endpoints (place_order / place_for_customer) when its creator submits it explicitly.
-- Sits on: users, customers, products, product_packaging_options, orders; app_user_id() / app_role() from 0003.

create table if not exists order_drafts (
  id uuid primary key default gen_random_uuid(),
  created_by uuid not null references users(id),
  created_by_role text not null,
  customer_id uuid references customers(id),                     -- null for a customer's own draft (their account) and for a staff draft whose shop is not chosen yet
  notes text check (notes is null or char_length(notes) <= 500),
  status text not null default 'DRAFT' check (status in ('DRAFT', 'SUBMITTED', 'DISCARDED')),
  rev integer not null default 1,                                -- optimistic concurrency: every edit must present the revision it read
  client_key varchar(100),                                       -- makes "create draft" safe to retry: one draft per (creator, key)
  order_id uuid references orders(id),                           -- set when the draft was submitted
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  submitted_at timestamptz,
  check ((status = 'SUBMITTED') = (order_id is not null))
);
create unique index if not exists uq_order_drafts_key on order_drafts (created_by, client_key) where client_key is not null;
create unique index if not exists uq_order_drafts_order on order_drafts (order_id) where order_id is not null;     -- one order per draft: a draft can never produce two orders
create index if not exists ix_order_drafts_owner on order_drafts (created_by, status, updated_at desc);
create index if not exists ix_order_drafts_customer on order_drafts (customer_id) where customer_id is not null;

create table if not exists order_draft_lines (
  draft_id uuid not null references order_drafts(id) on delete cascade,
  product_id uuid not null references products(id),
  packaging_option_id uuid not null references product_packaging_options(id),
  quantity integer not null check (quantity >= 1 and quantity <= 1000000),
  primary key (draft_id, product_id, packaging_option_id)         -- a product + unit can appear only once: no duplicate lines
);
create index if not exists ix_order_draft_lines_product on order_draft_lines (product_id);
create index if not exists ix_order_draft_lines_packaging on order_draft_lines (packaging_option_id);

alter table order_drafts enable row level security;
alter table order_draft_lines enable row level security;
drop policy if exists owner_only on order_drafts;
drop policy if exists owner_only on order_draft_lines;
-- Only the creator ever sees or changes a draft, whatever the role: not other staff, not an administrator, not the customer the draft is for.
create policy owner_only on order_drafts for all to inaivo_app using (created_by = app_user_id()) with check (created_by = app_user_id());
create policy owner_only on order_draft_lines for all to inaivo_app
  using (exists (select 1 from order_drafts d where d.id = draft_id and d.created_by = app_user_id()))
  with check (exists (select 1 from order_drafts d where d.id = draft_id and d.created_by = app_user_id()));
revoke all on order_drafts, order_draft_lines from public;
grant select, insert, update on order_drafts to inaivo_app;           -- no DELETE: "discard" is a status, the row stays for audit
grant select, insert, update, delete on order_draft_lines to inaivo_app;
