-- Back to the earlier number formats.

do $mig$
declare f oid; d text;
begin
  for f in select oid from pg_proc where proname = 'line_sale_post' and pronamespace = 'public'::regnamespace loop
    d := pg_get_functiondef(f);
    if position($b$num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMM') || '-'$b$ in d) > 0 then continue; end if;   -- already in this format
    if position($a$num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$ in d) = 0 then raise exception 'line_sale_post: expected number format not found'; end if;
    execute replace(d, $a$num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$, $b$num := 'LS-' || to_char(now() at time zone 'Asia/Kolkata', 'YYMM') || '-'$b$);
  end loop;
end $mig$;

do $mig$
declare f oid; d text;
begin
  for f in select oid from pg_proc where proname = 'next_doc_number' and pronamespace = 'public'::regnamespace loop
    d := pg_get_functiondef(f);
    if position($b$return pfx || '-' || lpad(n::text, 6, '0');$b$ in d) > 0 then continue; end if;   -- already in this format
    if position($a$return pfx || '-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-' || lpad(n::text, 6, '0');$a$ in d) = 0 then raise exception 'next_doc_number: expected number format not found'; end if;
    execute replace(d, $a$return pfx || '-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-' || lpad(n::text, 6, '0');$a$, $b$return pfx || '-' || lpad(n::text, 6, '0');$b$);
  end loop;
end $mig$;

do $mig$
declare f oid; d text;
begin
  for f in select oid from pg_proc where proname = 'closing_review' and pronamespace = 'public'::regnamespace loop
    d := pg_get_functiondef(f);
    if position($b$'ADJ-' || to_char(now(), 'YYMM') || '-'$b$ in d) > 0 then continue; end if;   -- already in this format
    if position($a$'ADJ-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$ in d) = 0 then raise exception 'closing_review: expected number format not found'; end if;
    execute replace(d, $a$'ADJ-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$, $b$'ADJ-' || to_char(now(), 'YYMM') || '-'$b$);
  end loop;
end $mig$;

do $mig$
declare f oid; d text;
begin
  for f in select oid from pg_proc where proname = 'invoice_issue' and pronamespace = 'public'::regnamespace loop
    d := pg_get_functiondef(f);
    if position($b$|| '-' || to_char(now(), 'YYMM') || '-'$b$ in d) > 0 then continue; end if;   -- already in this format
    if position($a$|| '-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$ in d) = 0 then raise exception 'invoice_issue: expected number format not found'; end if;
    execute replace(d, $a$|| '-' || to_char(now() at time zone 'Asia/Kolkata', 'YYYYMMDD') || '-'$a$, $b$|| '-' || to_char(now(), 'YYMM') || '-'$b$);
  end loop;
end $mig$;
