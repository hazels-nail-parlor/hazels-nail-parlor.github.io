-- 05: phone alerts for Hazel. Run after 01-04. See NOTIFICATIONS.md for the full steps.
create extension if not exists pg_net with schema extensions;

alter table public.settings add column if not exists notify_url text;
alter table public.settings add column if not exists notify_secret text;

create table if not exists public.push_subs (
  endpoint text primary key,
  p256dh text not null,
  auth text not null,
  device text,
  created_at timestamptz not null default now()
);
alter table public.push_subs enable row level security;
revoke all on public.push_subs from anon;
grant select, insert, update, delete on public.push_subs to authenticated;
drop policy if exists admin_all_push on public.push_subs;
create policy admin_all_push on public.push_subs for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create or replace function public.notify_admin() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare s public.settings%rowtype; v_title text; v_body text;
begin
  select * into s from public.settings where id = 1;
  if s.notify_url is null or s.notify_secret is null then return new; end if;
  if tg_op = 'INSERT' then v_title := 'New booking request';
  elsif new.status = 'Change requested' and old.status <> 'Change requested' then v_title := 'Change requested';
  elsif new.status = 'Cancelled' and old.status <> 'Cancelled' then v_title := 'Booking cancelled';
  elsif new.status = 'Confirmed' and old.status = 'New time proposed' then v_title := 'New time accepted';
  else return new;
  end if;
  v_body := new.name || ' · ' || new.service || ' · ' || to_char(new.day, 'Dy DD Mon') || coalesce(' ' || new.times[1], '');
  perform net.http_post(
    url := s.notify_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', s.notify_secret),
    body := jsonb_build_object('title', v_title, 'body', v_body));
  return new;
exception when others then
  return new;   -- a notification problem must never block a booking
end $$;
revoke execute on function public.notify_admin() from public, anon, authenticated;

drop trigger if exists bookings_notify on public.bookings;
create trigger bookings_notify after insert or update on public.bookings
  for each row execute function public.notify_admin();

-- The Edge Function reads this table as Supabase's internal service role.
grant usage on schema public to service_role;
grant select, insert, update, delete on public.push_subs to service_role;
