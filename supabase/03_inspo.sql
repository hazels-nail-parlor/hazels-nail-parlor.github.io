-- Client inspo photos. Run in SQL Editor after 01 and 02.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('inspo', 'inspo', false, 1500000, array['image/jpeg'])
on conflict (id) do update set file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- A client may upload only into a folder named after their own fresh booking token, max 3 files.
create or replace function public.can_upload(p_path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.bookings b
                 where b.token::text = split_part(p_path, '/', 1) and b.created_at > now() - interval '15 minutes')
     and (select count(*) from storage.objects o
          where o.bucket_id = 'inspo' and o.name like split_part(p_path, '/', 1) || '/%') < 3
$$;
grant execute on function public.can_upload(text) to anon, authenticated;

drop policy if exists inspo_client_upload on storage.objects;
create policy inspo_client_upload on storage.objects for insert to anon
  with check (bucket_id = 'inspo' and public.can_upload(name));
drop policy if exists inspo_admin_read on storage.objects;
create policy inspo_admin_read on storage.objects for select to authenticated
  using (bucket_id = 'inspo' and public.is_admin());
drop policy if exists inspo_admin_delete on storage.objects;
create policy inspo_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'inspo' and public.is_admin());
