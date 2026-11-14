-- Read-only schema verification. Run in the Supabase SQL editor; every row should read PASS.
select 'tables (expect 63 + alembic_version)' as check, count(*)::text as value,
       case when count(*) filter (where tablename <> 'alembic_version') = 63 then 'PASS' else 'FAIL' end as result from pg_tables where schemaname = 'public'
union all select 'tables without row-level security', count(*)::text, case when count(*) = 0 then 'PASS' else 'FAIL' end
  from pg_tables where schemaname = 'public' and not rowsecurity
union all select 'tenant / agency_id columns', count(*)::text, case when count(*) = 0 then 'PASS' else 'FAIL' end
  from information_schema.columns where table_schema = 'public' and (column_name ilike '%tenant%' or column_name = 'agency_id')
union all select 'user roles', string_agg(e::text, ',' order by e), case when string_agg(e::text, ',' order by e) = 'ADMIN,OFFICE_STAFF,SALESMAN,CUSTOMER' then 'PASS' else 'FAIL' end
  from unnest(enum_range(null::user_role)) e
union all select 'anon/authenticated table privileges', count(*)::text, case when count(*) = 0 then 'PASS' else 'FAIL' end
  from pg_class c join pg_namespace n on n.oid = c.relnamespace, (values ('anon'), ('authenticated')) r(role)
  where n.nspname = 'public' and c.relkind in ('r','v') and has_table_privilege(r.role, c.oid, 'select,insert,update,delete')
union all select 'functions callable by anon/authenticated', count(*)::text, case when count(*) = 0 then 'PASS' else 'FAIL' end
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace, (values ('anon'), ('authenticated')) r(role)
  where n.nspname = 'public' and p.proname <> 'rls_auto_enable' and has_function_privilege(r.role, p.oid, 'execute')
union all select 'policies (expect 159)', count(*)::text, case when count(*) = 159 then 'PASS' else 'FAIL' end from pg_policies where schemaname = 'public'
union all select 'runtime role is not superuser / bypassrls', rolsuper::text || '/' || rolbypassrls::text, case when not rolsuper and not rolbypassrls then 'PASS' else 'FAIL' end
  from pg_roles where rolname = 'inaivo_app'
union all select 'storage buckets (6, all private)', count(*)::text, case when count(*) = 6 and count(*) filter (where public) = 0 then 'PASS' else 'FAIL' end
  from storage.buckets where id in ('agency-assets','product-images','invoice-pdfs','return-evidence','user-avatars','announcement-assets')
union all select 'storage.objects policies for anon/authenticated', count(*)::text, case when count(*) = 0 then 'PASS' else 'FAIL' end
  from pg_policies where schemaname = 'storage' and tablename = 'objects'
union all select 'migration version', version_num, case when version_num = '0005' then 'PASS' else 'FAIL' end from alembic_version;
