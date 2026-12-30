-- X1 rollback. Bills already made stay as invoices; only the line-sale records and functions go. Refuses while line sales exist, so nothing is lost by mistake.
do $$ declare n bigint := 0; begin
  if to_regclass('public.line_sales') is not null then execute 'select count(*) from line_sales' into n; end if;
  if n > 0 then raise exception 'line sales exist; reset or keep them before rolling back X1'; end if;
end $$;
do $$ begin if to_regclass('public.line_sales') is not null then drop function if exists line_sale_head(line_sales); end if; end $$;
drop function if exists line_sale_setup(uuid), line_sale_price(uuid, uuid, jsonb), line_sale_post(text, uuid, uuid, text, text, jsonb, numeric, text, text, numeric),
  line_sale_cancel(uuid, text), line_sale_day(date, uuid), line_sale_get(uuid), line_sale_location(uuid), line_sale_cash_customer();
drop function if exists delivery_bill_money(uuid);
drop table if exists line_sales;
drop sequence if exists seq_line_sale;
