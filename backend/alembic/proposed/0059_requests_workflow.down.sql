-- 0059 down: refuses while any data depends on the new shape (a RETURNED request or the new events).
do $$
begin
  if exists (select 1 from customer_requests where status = 'RETURNED') or exists (select 1 from customer_request_events where event in ('RETURNED', 'EDITED', 'RESUBMITTED')) then
    raise exception '0059 down refused: returned / edited customer requests exist';
  end if;
end $$;
drop policy if exists salesman_event_edit on customer_request_events;
drop policy if exists salesman_update on customer_requests;
alter table customer_request_events drop constraint if exists creqev_event_chk;
alter table customer_request_events add constraint customer_request_events_event_check check (event in ('SUBMITTED', 'APPROVED', 'REJECTED'));
alter table customer_requests drop constraint if exists creq_status_chk, drop constraint if exists creq_reviewed_chk, drop constraint if exists creq_note_chk;
alter table customer_requests add constraint customer_requests_status_check check (status in ('PENDING', 'APPROVED', 'REJECTED'));
alter table customer_requests add constraint customer_requests_check1 check ((status = 'PENDING') = (reviewed_by is null));
alter table customer_requests add constraint customer_requests_check2 check (status <> 'REJECTED' or review_note is not null);
drop index if exists ix_creq_updated_by;
alter table customer_requests drop column if exists alt_phone, drop column if exists state, drop column if exists district, drop column if exists updated_at, drop column if exists updated_by;
