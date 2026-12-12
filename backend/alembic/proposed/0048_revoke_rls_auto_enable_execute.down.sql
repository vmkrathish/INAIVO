-- 0048 down: restore the grant production had before (EXECUTE to PUBLIC, which is what anon, authenticated and inaivo_app inherited).
do $acl$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    grant execute on function public.rls_auto_enable() to public;
  end if;
end $acl$;
