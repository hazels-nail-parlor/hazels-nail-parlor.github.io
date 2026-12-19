-- 06: editable site photos + back-to-back rule that respects lunch gaps.
-- Run in SQL Editor after 01-05.

-- Two-session bookings need slots exactly 2 hours apart (so a lunch gap can't be spanned).
create or replace function public._times(p_slot int, p_n int) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare s public.settings%rowtype; r text[] := '{}'; i int;
begin
  select * into s from public.settings where id = 1;
  for i in 0 .. p_n - 1 loop
    if p_slot is null or p_slot + i < 0 or p_slot + i >= array_length(s.slot_times, 1) then raise exception 'bad_slot'; end if;
    if i > 0 and (s.slot_times[p_slot + i + 1]::time - s.slot_times[p_slot + i]::time) <> interval '2 hours' then
      raise exception 'bad_slot';
    end if;
    r := r || s.slot_times[p_slot + i + 1];
  end loop;
  return r;
end $$;

-- Public bucket for the landing-page photos. Only admins can write.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('site', 'site', true, 2500000, array['image/jpeg'])
on conflict (id) do update set public = true, file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists site_admin_write on storage.objects;
create policy site_admin_write on storage.objects for all to authenticated
  using (bucket_id = 'site' and public.is_admin())
  with check (bucket_id = 'site' and public.is_admin());

create table if not exists public.site_photos (
  id uuid primary key default gen_random_uuid(),
  slot text not null check (slot in ('hero','gel','acrylic','pedicure','lashes','gallery')),
  path text not null,
  position int not null default 0,
  created_at timestamptz not null default now()
);
alter table public.site_photos enable row level security;
revoke all on public.site_photos from anon, authenticated;
grant select on public.site_photos to anon, authenticated;
grant insert, update, delete on public.site_photos to authenticated;
drop policy if exists site_photos_read on public.site_photos;
create policy site_photos_read on public.site_photos for select to anon, authenticated using (true);
drop policy if exists site_photos_admin on public.site_photos;
create policy site_photos_admin on public.site_photos for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
