-- Hazel booking site: database setup v1
-- Run once in Supabase: SQL Editor > New query > paste > Run.

create extension if not exists pgcrypto;

-- ============ TABLES ============
create table if not exists public.settings (
  id int primary key default 1 check (id = 1),
  slot_times text[] not null default array['10:00','12:00','14:00','16:00'],
  work_days int[] not null default array[2,3,4,5,6],   -- 0=Sun ... 6=Sat
  cutoff_hours int not null default 24,
  days_ahead int not null default 28,
  auto_confirm boolean not null default false,
  admin_email text
);
insert into public.settings (id) values (1) on conflict do nothing;

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  ref text not null unique,
  token uuid not null unique default gen_random_uuid(),   -- the private link
  name text not null check (char_length(name) between 1 and 80),
  phone text not null check (char_length(phone) between 6 and 30),
  email text check (email is null or char_length(email) <= 120),
  service text not null,
  service2 text,
  notes text check (notes is null or char_length(notes) <= 500),
  day date not null,
  slots int[] not null default '{}',     -- slot numbers, 0 = first slot. Empty = by arrangement
  preferred text check (preferred is null or char_length(preferred) <= 120),
  status text not null default 'Pending'
    check (status in ('Pending','Confirmed','New time proposed','Declined','Cancelled')),
  proposed_slot int,
  created_at timestamptz not null default now()
);

-- One row per taken slot. The primary key makes double booking impossible.
-- booking_id null = slot blocked by Hazel.
create table if not exists public.slot_holds (
  day date not null,
  slot int not null,
  booking_id uuid references public.bookings(id) on delete cascade,
  primary key (day, slot)
);

create table if not exists public.lookup_attempts (
  ip text not null,
  at timestamptz not null default now()
);
create index if not exists lookup_attempts_ip_at on public.lookup_attempts (ip, at);

-- ============ LOCK DOWN TABLES ============
alter table public.settings enable row level security;
alter table public.bookings enable row level security;
alter table public.slot_holds enable row level security;
alter table public.lookup_attempts enable row level security;

revoke all on all tables in schema public from anon;
revoke all on all tables in schema public from authenticated;
grant select on public.bookings, public.slot_holds, public.settings to authenticated;
grant update on public.settings to authenticated;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((auth.jwt() ->> 'email') = (select admin_email from public.settings where id = 1), false)
$$;

drop policy if exists admin_read_bookings on public.bookings;
create policy admin_read_bookings on public.bookings for select to authenticated using (public.is_admin());
drop policy if exists admin_read_holds on public.slot_holds;
create policy admin_read_holds on public.slot_holds for select to authenticated using (public.is_admin());
drop policy if exists admin_read_settings on public.settings;
create policy admin_read_settings on public.settings for select to authenticated using (public.is_admin());
drop policy if exists admin_update_settings on public.settings;
create policy admin_update_settings on public.settings for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ============ HELPERS ============
create or replace function public._appt_time(p_day date, p_slot int) returns timestamptz
language sql stable security definer set search_path = public as $$
  select ((p_day + (s.slot_times[p_slot + 1])::time) at time zone 'Africa/Blantyre')
  from public.settings s where s.id = 1
$$;

-- ============ PUBLIC FUNCTIONS (clients, no account) ============
create or replace function public.get_settings()
returns table (slot_times text[], work_days int[], cutoff_hours int, days_ahead int)
language sql stable security definer set search_path = public as $$
  select s.slot_times, s.work_days, s.cutoff_hours, s.days_ahead from public.settings s where s.id = 1
$$;

-- Taken slots only. No personal details.
create or replace function public.get_taken(p_from date, p_to date)
returns table (day date, slot int)
language sql stable security definer set search_path = public as $$
  select h.day, h.slot from public.slot_holds h where h.day between p_from and p_to
$$;

create or replace function public.create_booking(
  p_name text, p_phone text, p_email text, p_service text, p_service2 text,
  p_notes text, p_day date, p_slot int, p_preferred text
) returns table (out_ref text, out_token uuid)
language plpgsql security definer set search_path = public as $$
declare
  s public.settings%rowtype;
  v_slots int[] := '{}';
  v_ref text; v_id uuid; v_tok uuid;
  v_need int; i int; v_work boolean; v_status text; v_today date;
begin
  select * into s from public.settings where id = 1;
  v_today := (now() at time zone 'Africa/Blantyre')::date;

  if p_service not in ('Gel','Acrylic','Pedicure','Lashes')
     or (p_service2 is not null and p_service2 not in ('Gel','Acrylic','Pedicure','Lashes')) then
    raise exception 'bad_service';
  end if;
  if p_day <= v_today or p_day > v_today + s.days_ahead then raise exception 'bad_day'; end if;

  if (select count(*) from public.bookings b
      where regexp_replace(b.phone, '\D', '', 'g') = regexp_replace(p_phone, '\D', '', 'g')
        and b.created_at > now() - interval '1 hour') >= 5 then
    raise exception 'too_many';
  end if;

  v_work := extract(dow from p_day)::int = any (s.work_days);
  if v_work then
    if p_slot is null then raise exception 'slot_required'; end if;
    v_need := case when p_service2 is null then 1 else 2 end;
    for i in 0 .. v_need - 1 loop
      if p_slot + i < 0 or p_slot + i >= array_length(s.slot_times, 1) then raise exception 'bad_slot'; end if;
      v_slots := v_slots || (p_slot + i);
    end loop;
  end if;

  loop
    v_ref := 'NB-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 5));
    exit when not exists (select 1 from public.bookings b where b.ref = v_ref);
  end loop;

  v_status := case when s.auto_confirm and v_work then 'Confirmed' else 'Pending' end;

  insert into public.bookings (ref, name, phone, email, service, service2, notes, day, slots, preferred, status)
  values (v_ref, trim(p_name), trim(p_phone), nullif(trim(p_email), ''), p_service, p_service2,
          nullif(trim(p_notes), ''), p_day, v_slots, nullif(trim(p_preferred), ''), v_status)
  returning bookings.id, bookings.token into v_id, v_tok;

  if cardinality(v_slots) > 0 then
    begin
      insert into public.slot_holds (day, slot, booking_id)
      select p_day, x, v_id from unnest(v_slots) as x;
    exception when unique_violation then
      raise exception 'slot_taken';
    end;
  end if;

  return query select v_ref, v_tok;
end $$;

create or replace function public.get_booking(p_token uuid)
returns table (ref text, name text, service text, service2 text, day date, slots int[],
               preferred text, status text, proposed_slot int)
language sql stable security definer set search_path = public as $$
  select b.ref, b.name, b.service, b.service2, b.day, b.slots, b.preferred, b.status, b.proposed_slot
  from public.bookings b where b.token = p_token
$$;

-- Lost link: reference code + phone number gives the private token back. Rate limited.
create or replace function public.find_booking(p_ref text, p_phone text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_ip text := coalesce(current_setting('request.headers', true)::json ->> 'x-forwarded-for', 'unknown');
  v_tok uuid;
begin
  delete from public.lookup_attempts where at < now() - interval '1 day';
  if (select count(*) from public.lookup_attempts l where l.ip = v_ip and l.at > now() - interval '15 minutes') >= 10 then
    raise exception 'too_many';
  end if;
  insert into public.lookup_attempts (ip) values (v_ip);
  select b.token into v_tok from public.bookings b
  where upper(b.ref) = upper(trim(p_ref))
    and right(regexp_replace(b.phone, '\D', '', 'g'), 9) = right(regexp_replace(p_phone, '\D', '', 'g'), 9);
  return v_tok;
end $$;

create or replace function public.client_cancel(p_token uuid) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; s public.settings%rowtype;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  select * into s from public.settings where id = 1;
  if b.status in ('Cancelled','Declined') then return b.status; end if;
  if b.status = 'Confirmed' and cardinality(b.slots) > 0
     and public._appt_time(b.day, b.slots[1]) - make_interval(hours => s.cutoff_hours) < now() then
    raise exception 'inside_cutoff';
  end if;
  update public.bookings set status = 'Cancelled', proposed_slot = null where id = b.id;
  delete from public.slot_holds where booking_id = b.id;
  return 'Cancelled';
end $$;

create or replace function public.client_accept(p_token uuid) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  if b.status <> 'New time proposed' or b.proposed_slot is null then raise exception 'nothing_to_accept'; end if;
  delete from public.slot_holds where booking_id = b.id and slot = any (b.slots);
  update public.bookings set slots = array[b.proposed_slot], proposed_slot = null, status = 'Confirmed' where id = b.id;
  return 'Confirmed';
end $$;

-- ============ ADMIN FUNCTIONS (Hazel only) ============
create or replace function public.admin_set_status(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  if p_status not in ('Confirmed','Declined','Cancelled') then raise exception 'bad_status'; end if;
  update public.bookings set status = p_status, proposed_slot = null where id = p_id;
  if p_status in ('Declined','Cancelled') then delete from public.slot_holds where booking_id = p_id; end if;
end $$;

-- Offer a new time on the same day (single-slot bookings). Client accepts from their link.
create or replace function public.admin_propose(p_id uuid, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; s public.settings%rowtype;
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = p_id; if not found then raise exception 'not_found'; end if;
  select * into s from public.settings where id = 1;
  if cardinality(b.slots) <> 1 then raise exception 'unsupported'; end if;
  if p_slot < 0 or p_slot >= array_length(s.slot_times, 1) then raise exception 'bad_slot'; end if;
  if b.proposed_slot is not null then
    delete from public.slot_holds where booking_id = b.id and slot = b.proposed_slot;
  end if;
  begin
    insert into public.slot_holds (day, slot, booking_id) values (b.day, p_slot, b.id);
  exception when unique_violation then raise exception 'slot_taken';
  end;
  update public.bookings set proposed_slot = p_slot, status = 'New time proposed' where id = b.id;
end $$;

-- Move a booking straight to another slot on the same day (no client step).
create or replace function public.admin_move(p_id uuid, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; s public.settings%rowtype;
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = p_id; if not found then raise exception 'not_found'; end if;
  select * into s from public.settings where id = 1;
  if cardinality(b.slots) <> 1 then raise exception 'unsupported'; end if;
  if p_slot < 0 or p_slot >= array_length(s.slot_times, 1) then raise exception 'bad_slot'; end if;
  begin
    insert into public.slot_holds (day, slot, booking_id) values (b.day, p_slot, b.id);
  exception when unique_violation then raise exception 'slot_taken';
  end;
  delete from public.slot_holds where booking_id = b.id and slot = b.slots[1];
  update public.bookings set slots = array[p_slot] where id = b.id;
end $$;

create or replace function public.admin_block(p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  insert into public.slot_holds (day, slot, booking_id) values (p_day, p_slot, null) on conflict do nothing;
end $$;

create or replace function public.admin_unblock(p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  delete from public.slot_holds where day = p_day and slot = p_slot and booking_id is null;
end $$;

-- ============ WHO CAN CALL WHAT ============
revoke execute on all functions in schema public from public;
grant execute on function public.get_settings() to anon, authenticated;
grant execute on function public.get_taken(date, date) to anon, authenticated;
grant execute on function public.create_booking(text,text,text,text,text,text,date,int,text) to anon, authenticated;
grant execute on function public.get_booking(uuid) to anon, authenticated;
grant execute on function public.find_booking(text,text) to anon, authenticated;
grant execute on function public.client_cancel(uuid) to anon, authenticated;
grant execute on function public.client_accept(uuid) to anon, authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.admin_set_status(uuid,text) to authenticated;
grant execute on function public.admin_propose(uuid,int) to authenticated;
grant execute on function public.admin_move(uuid,int) to authenticated;
grant execute on function public.admin_block(date,int) to authenticated;
grant execute on function public.admin_unblock(date,int) to authenticated;

-- ============ LATER: set Hazel as the admin ============
-- 1. Supabase > Authentication > Users > Add user (her email + a password).
-- 2. Run this with her real email:
-- update public.settings set admin_email = 'hazel@example.com' where id = 1;
