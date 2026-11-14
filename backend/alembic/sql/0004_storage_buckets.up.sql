-- Part 4: six private Supabase Storage buckets. Skipped (with a notice) on databases that have no storage schema.
do $$ begin
  if to_regclass('storage.buckets') is null then raise notice 'storage schema not present: buckets skipped'; return; end if;
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
    ('agency-assets',       'agency-assets',       false, 2097152, array['image/png','image/jpeg','image/webp']),
    ('product-images',      'product-images',      false, 3145728, array['image/png','image/jpeg','image/webp']),
    ('invoice-pdfs',        'invoice-pdfs',        false, 5242880, array['application/pdf']),
    ('return-evidence',     'return-evidence',     false, 5242880, array['image/png','image/jpeg','image/webp']),
    ('user-avatars',        'user-avatars',        false, 1048576, array['image/png','image/jpeg','image/webp']),
    ('announcement-assets', 'announcement-assets', false, 5242880, array['image/png','image/jpeg','image/webp','application/pdf'])
  on conflict (id) do nothing;
end $$;
-- No storage.objects policies are created: with row-level security on and no policy, the public anon and authenticated
-- roles cannot read or write any object. All access goes through signed URLs issued by FastAPI.
