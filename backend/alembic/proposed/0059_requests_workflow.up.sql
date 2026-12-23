-- 0059 up (PROPOSED, not applied to production): Customer Requests - more shop details, edit-while-pending and "returned for correction".
-- WHY: the office collects an alternate phone, state and district; the person who raised a request corrects it while it is PENDING or RETURNED; a reviewer can send it back with a note.
-- WHAT (additive only; no existing row is rewritten):
--   customer_requests : + alt_phone, state, district, updated_at, updated_by; status gains RETURNED (a return needs a note).
--   customer_request_events : event gains RETURNED, EDITED, RESUBMITTED.
--   two row-level-security policies: the salesman who raised a request may correct it (only back to PENDING, never touching the review fields) and log that edit.
-- Bill Requests are NOT part of this migration (retired by BR1). Customers are NOT changed. Safe to re-run.
-- DEPLOYMENT: the application works without this migration (the new fields and the edit/return endpoints answer NEEDS_MIGRATION); apply it, then those features switch on.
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

-- A salesman corrects his OWN request while it is PENDING or RETURNED, and it can only go back to (or stay) PENDING with no review fields. He cannot touch a reviewed request,
-- and cannot approve, reject or return anything (the status can never leave PENDING through his policy).
drop policy if exists salesman_update on customer_requests;
create policy salesman_update on customer_requests for update to inaivo_app
  using (app_role() = 'SALESMAN' and requested_by = app_user_id() and status in ('PENDING', 'RETURNED'))
  with check (app_role() = 'SALESMAN' and requested_by = app_user_id() and status = 'PENDING' and reviewed_by is null and reviewed_at is null and review_note is null);
drop policy if exists salesman_event_edit on customer_request_events;
create policy salesman_event_edit on customer_request_events for insert to inaivo_app
  with check (event in ('EDITED', 'RESUBMITTED') and actor_id = app_user_id() and exists (select 1 from customer_requests r where r.id = request_id and r.requested_by = app_user_id()));
