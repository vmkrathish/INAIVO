-- 0059 up (PROPOSED, not applied to production): Customer Requests and Bill Requests workflow.
-- WHY: Customer Requests gain the shop details the office collects (alternate phone, state, district), edit-while-pending and "returned for correction".
--      Bill Requests can be raised by office staff on behalf of a salesman, so who created a request is recorded separately from whose vehicle supplies the stock,
--      and they carry delivery notes and a requested date.
-- WHAT (additive only; no existing row is rewritten: a NULL created_by means "the salesman himself"):
--   customer_requests : + alt_phone, state, district, updated_at, updated_by; status gains RETURNED (a return needs a note).
--   customer_request_events : event gains RETURNED, EDITED, RESUBMITTED.
--   bill_requests : + created_by, delivery_notes, requested_for; two row-level-security policies let office staff insert a request (and its items) they create on behalf of a salesman.
-- Customers are NOT changed. Safe to re-run.
alter table customer_requests
  add column if not exists alt_phone varchar(20),
  add column if not exists state varchar(100),
  add column if not exists district varchar(100),
  add column if not exists updated_at timestamptz,
  add column if not exists updated_by uuid references users (id);
create index if not exists ix_creq_updated_by on customer_requests (updated_by) where updated_by is not null;

do $$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'public.customer_requests'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%status%' loop
    execute format('alter table public.customer_requests drop constraint %I', c);
  end loop;
  for c in select conname from pg_constraint where conrelid = 'public.customer_request_events'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%event%' loop
    execute format('alter table public.customer_request_events drop constraint %I', c);
  end loop;
end $$;
alter table customer_requests add constraint creq_status_chk check (status in ('PENDING', 'APPROVED', 'REJECTED', 'RETURNED'));
alter table customer_requests add constraint creq_reviewed_chk check ((status = 'PENDING') = (reviewed_by is null));
alter table customer_requests add constraint creq_note_chk check (status not in ('REJECTED', 'RETURNED') or review_note is not null);
alter table customer_request_events add constraint creqev_event_chk check (event in ('SUBMITTED', 'APPROVED', 'REJECTED', 'RETURNED', 'EDITED', 'RESUBMITTED'));

alter table bill_requests
  add column if not exists created_by uuid references users (id),
  add column if not exists delivery_notes text,
  add column if not exists requested_for date;
create index if not exists ix_brq_created_by on bill_requests (created_by) where created_by is not null;

-- Office staff may raise a bill request on behalf of a salesman: they insert it as their own DRAFT (created_by = themselves) and its items, then submit it in the same
-- transaction. The existing guards still apply (only a draft takes items; a draft can only be submitted or cancelled; the salesman cannot change afterwards).
drop policy if exists staff_insert on bill_requests;
create policy staff_insert on bill_requests for insert to inaivo_app with check (app_is_staff() and created_by = app_user_id() and status = 'DRAFT');
drop policy if exists staff_write on bill_request_items;
create policy staff_write on bill_request_items for all to inaivo_app
  using (app_is_staff() and exists (select 1 from bill_requests r where r.id = request_id and r.created_by = app_user_id() and r.status = 'DRAFT'))
  with check (app_is_staff() and exists (select 1 from bill_requests r where r.id = request_id and r.created_by = app_user_id() and r.status = 'DRAFT'));

-- A salesman corrects his OWN request while it is PENDING or RETURNED, and it can only go back to (or stay) PENDING with no review fields. He cannot touch a reviewed request,
-- and cannot approve, reject or return anything (the status can never leave PENDING through his policy).
drop policy if exists salesman_update on customer_requests;
create policy salesman_update on customer_requests for update to inaivo_app
  using (app_role() = 'SALESMAN' and requested_by = app_user_id() and status in ('PENDING', 'RETURNED'))
  with check (app_role() = 'SALESMAN' and requested_by = app_user_id() and status = 'PENDING' and reviewed_by is null and reviewed_at is null and review_note is null);
drop policy if exists salesman_event_edit on customer_request_events;
create policy salesman_event_edit on customer_request_events for insert to inaivo_app
  with check (event in ('EDITED', 'RESUBMITTED') and actor_id = app_user_id() and exists (select 1 from customer_requests r where r.id = request_id and r.requested_by = app_user_id()));
