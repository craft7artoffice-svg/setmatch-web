-- Storage: every bucket is private. Files are reached only through these rules.
-- Path convention: <bucket>/<user id>/<file name>

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('verification', 'verification', false, 10485760, array['image/jpeg','image/png','application/pdf']),
  ('media', 'media', false, 104857600, array['image/jpeg','image/png','image/webp','video/mp4','video/quicktime'])
on conflict (id) do update set public = false,
  file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- Identity documents: the user uploads into their own folder, cannot read or list them back;
-- only admin can view and delete (documents are deleted after approval).
create policy "verification upload own folder" on storage.objects for insert to authenticated
  with check (bucket_id = 'verification' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "verification admin read" on storage.objects for select to authenticated
  using (bucket_id = 'verification' and public.is_admin());
create policy "verification admin delete" on storage.objects for delete to authenticated
  using (bucket_id = 'verification' and public.is_admin());

-- Card media: owner uploads to own folder and sees own files (to preview before approval).
-- Other members see a file only if it is listed on an approved card they are allowed to view.
create or replace function public.can_view_media(p_name text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.cards c
    where c.owner::text = (storage.foldername(p_name))[1]
      and (p_name = any(c.media) or p_name = c.avatar_path)
      and c.status = 'approved'
      and public.can_view_card(c.owner, c.status, c.is_minor))
$$;

create policy "media upload own folder" on storage.objects for insert to authenticated
  with check (bucket_id = 'media' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "media read" on storage.objects for select to authenticated
  using (bucket_id = 'media' and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or public.is_admin()
    or public.can_view_media(name)));
create policy "media delete own or admin" on storage.objects for delete to authenticated
  using (bucket_id = 'media' and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_admin()));
