-- Two admins: Hazel and you. Run in SQL Editor after 01_schema.sql.
alter table public.settings add column if not exists admin_emails text[] not null default '{}';

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(
    lower(auth.jwt() ->> 'email') = any (
      select lower(e) from unnest((select s.admin_emails from public.settings s where s.id = 1)) as e
    ), false)
$$;

-- Put both real emails here (they must match the users you create in Authentication > Users):
update public.settings
set admin_emails = array['hazel@example.com', 'you@example.com']
where id = 1;
