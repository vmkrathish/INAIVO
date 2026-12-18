-- D1 rollback. Refuses while any draft is still a working DRAFT (that work would be lost) unless  set local inaivo.p1_down_force = 'on'  (test data only).
do $$ begin
  if coalesce(current_setting('inaivo.p1_down_force', true), '') <> 'on' and to_regclass('public.order_drafts') is not null then
    if exists (select 1 from order_drafts where status = 'DRAFT') then
      raise exception 'D1 rollback refused: open order drafts exist';
    end if;
  end if;
end $$;
drop table if exists order_draft_lines;
drop table if exists order_drafts;
