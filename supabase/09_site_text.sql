-- 09: editable page text (About, the "Find me" box, FAQ). Run after 01-08.
create table if not exists public.site_content (
  key text primary key check (key in ('about_text','find_text','faq')),
  value text not null default '' check (char_length(value) <= 6000),
  updated_at timestamptz not null default now()
);
alter table public.site_content enable row level security;
revoke all on public.site_content from anon, authenticated;
grant select on public.site_content to anon, authenticated;
grant insert, update, delete on public.site_content to authenticated;
drop policy if exists site_content_read on public.site_content;
create policy site_content_read on public.site_content for select to anon, authenticated using (true);
drop policy if exists site_content_admin on public.site_content;
create policy site_content_admin on public.site_content for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
