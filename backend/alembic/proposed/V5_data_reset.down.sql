-- removes the reset button's database side. This also drops the reset history: copy data_reset_log somewhere first if it has rows.
drop function if exists data_reset(text, boolean);
drop table if exists data_reset_log;
