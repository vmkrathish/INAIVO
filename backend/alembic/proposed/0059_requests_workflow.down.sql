-- 0059 down: refuses while any data depends on the new shape (a RETURNED request, the new events, or a bill request made on behalf of a salesman or using the new fields).
do $$
begin
  if exists (select 1 from customer_requests where status = 'RETURNED') or exists (select 1 from customer_request_events where event in ('RETURNED', 'EDITED', 'RESUBMITTED')) then
    raise exception '0059 down refused: returned / edited customer requests exist';
  end if;
  if exists (select 1 from bill_requests where created_by is not null and created_by is distinct from salesman_id or delivery_notes is not null or requested_for is not null) then
    raise exception '0059 down refused: bill requests made on behalf of a salesman or with delivery notes / a requested date exist';
  end if;
end $$;
drop policy if exists salesman_event_edit on customer_request_events;
drop policy if exists salesman_update on customer_requests;
drop policy if exists staff_write on bill_request_items;
drop policy if exists staff_insert on bill_requests;
alter table customer_request_events drop constraint if exists creqev_event_chk;
alter table customer_request_events add constraint customer_request_events_event_check check (event in ('SUBMITTED', 'APPROVED', 'REJECTED'));
alter table customer_requests drop constraint if exists creq_status_chk, drop constraint if exists creq_reviewed_chk, drop constraint if exists creq_note_chk;
alter table customer_requests add constraint customer_requests_status_check check (status in ('PENDING', 'APPROVED', 'REJECTED'));
alter table customer_requests add constraint customer_requests_check1 check ((status = 'PENDING') = (reviewed_by is null));
alter table customer_requests add constraint customer_requests_check2 check (status <> 'REJECTED' or review_note is not null);
drop index if exists ix_creq_updated_by;
alter table customer_requests drop column if exists alt_phone, drop column if exists state, drop column if exists district, drop column if exists updated_at, drop column if exists updated_by;
drop index if exists ix_brq_created_by;
alter table bill_requests drop column if exists created_by, drop column if exists delivery_notes, drop column if exists requested_for;
