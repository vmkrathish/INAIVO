-- 0049 down: remove the function setting again (the helpers return to the unpinned, inlinable state they had).
do $pin$
declare f text;
begin
  foreach f in array array['app_role()', 'app_is_admin()', 'app_is_staff()', 'app_user_id()', 'app_flag(text)'] loop
    if to_regprocedure('public.' || f) is not null then
      execute format('alter function public.%s reset search_path', f);
    end if;
  end loop;
end $pin$;
