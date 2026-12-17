-- 04: real clock times, cross-day proposals and change requests, 48h auto-release, client notes.
-- Run in SQL Editor after 01, 02 and 03. Safe to run now: the current pages keep working.

-- ============ BOOKINGS: real times + proposals ============
alter table public.bookings add column if not exists times text[] not null default '{}';
update public.bookings b set times = coalesce(
  (select array_agg(s.slot_times[x + 1] order by x) from public.settings s, unnest(b.slots) as x where s.id = 1), '{}')
where cardinality(b.slots) > 0 and cardinality(b.times) = 0;

alter table public.bookings add column if not exists proposed_day date;
alter table public.bookings add column if not exists proposed_times text[];
alter table public.bookings add column if not exists proposed_by text;
alter table public.bookings add column if not exists proposed_at timestamptz;
alter table public.bookings add column if not exists prev_status text;

alter table public.bookings drop constraint if exists bookings_status_check;
alter table public.bookings add constraint bookings_status_check
  check (status in ('Pending','Confirmed','New time proposed','Change requested','Declined','Cancelled'));
alter table public.bookings drop constraint if exists bookings_proposed_by_check;
alter table public.bookings add constraint bookings_proposed_by_check
  check (proposed_by is null or proposed_by in ('hazel','client'));

-- Old-style test proposals (same-day, index based) are reset to Pending.
update public.bookings set status = 'Pending', proposed_slot = null where status = 'New time proposed' and proposed_day is null;

-- ============ SLOT HOLDS: keyed by clock time, not position ============
alter table public.slot_holds add column if not exists slot_time text;
update public.slot_holds h set slot_time = (select s.slot_times[h.slot + 1] from public.settings s where s.id = 1)
where h.slot_time is null and h.slot is not null;
delete from public.slot_holds where slot_time is null;
-- remove holds left over from old test proposals
delete from public.slot_holds h using public.bookings b
where h.booking_id = b.id and not (h.day = b.day and h.slot_time = any (b.times));
alter table public.slot_holds drop constraint if exists slot_holds_pkey;
alter table public.slot_holds alter column slot drop not null;
alter table public.slot_holds alter column slot_time set not null;
alter table public.slot_holds add primary key (day, slot_time);

-- ============ CLIENT NOTES (Hazel only) ============
create table if not exists public.clients (
  phone_key text primary key,            -- last 9 digits of the phone number
  notes text check (notes is null or char_length(notes) <= 1000),
  updated_at timestamptz not null default now()
);
alter table public.clients enable row level security;
revoke all on public.clients from anon;
grant select, insert, update, delete on public.clients to authenticated;
drop policy if exists admin_all_clients on public.clients;
create policy admin_all_clients on public.clients for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- ============ HELPERS (not callable from the site) ============
create or replace function public._idx(p_time text) returns int
language sql stable security definer set search_path = public as $$
  select i - 1 from public.settings s, generate_series(1, array_length(s.slot_times, 1)) i
  where s.id = 1 and s.slot_times[i] = p_time limit 1
$$;

create or replace function public._times(p_slot int, p_n int) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare s public.settings%rowtype; r text[] := '{}'; i int;
begin
  select * into s from public.settings where id = 1;
  for i in 0 .. p_n - 1 loop
    if p_slot is null or p_slot + i < 0 or p_slot + i >= array_length(s.slot_times, 1) then raise exception 'bad_slot'; end if;
    r := r || s.slot_times[p_slot + i + 1];
  end loop;
  return r;
end $$;

create or replace function public._hold(p_id uuid, p_day date, p_times text[]) returns void
language plpgsql security definer set search_path = public as $$
begin
  begin
    insert into public.slot_holds (day, slot, slot_time, booking_id)
    select p_day, public._idx(t), t, p_id from unnest(p_times) as t;
  exception when unique_violation then raise exception 'slot_taken';
  end;
end $$;

create or replace function public._slots_of(p_times text[]) returns int[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(public._idx(t)), '{}') from unnest(p_times) as t
$$;

create or replace function public._appt_at(p_day date, p_time text) returns timestamptz
language sql stable as $$ select ((p_day + p_time::time) at time zone 'Africa/Blantyre') $$;

-- Ignored or forgotten proposals release their held slot after 48 hours.
create or replace function public.release_expired() returns void
language plpgsql security definer set search_path = public as $$
declare b record;
begin
  for b in select * from public.bookings
           where status in ('New time proposed','Change requested') and proposed_at < now() - interval '48 hours' loop
    delete from public.slot_holds where booking_id = b.id and day = b.proposed_day and slot_time = any (b.proposed_times);
    update public.bookings set status = coalesce(prev_status, 'Pending'), proposed_day = null, proposed_times = null,
      proposed_by = null, proposed_at = null, prev_status = null, proposed_slot = null where id = b.id;
  end loop;
end $$;

-- ============ CLIENT FUNCTIONS ============
create or replace function public.get_taken(p_from date, p_to date)
returns table (day date, slot int)
language plpgsql security definer set search_path = public as $$
begin
  perform public.release_expired();
  return query select h.day, public._idx(h.slot_time) from public.slot_holds h
    where h.day between p_from and p_to and public._idx(h.slot_time) is not null;
end $$;

create or replace function public.create_booking(
  p_name text, p_phone text, p_email text, p_service text, p_service2 text,
  p_notes text, p_day date, p_slot int, p_preferred text
) returns table (out_ref text, out_token uuid)
language plpgsql security definer set search_path = public as $$
declare
  s public.settings%rowtype; v_times text[] := '{}'; v_ref text; v_id uuid; v_tok uuid;
  v_work boolean; v_status text; v_today date;
begin
  select * into s from public.settings where id = 1;
  v_today := (now() at time zone 'Africa/Blantyre')::date;
  if p_service not in ('Gel','Acrylic','Pedicure','Lashes')
     or (p_service2 is not null and p_service2 not in ('Gel','Acrylic','Pedicure','Lashes')) then raise exception 'bad_service'; end if;
  if p_day <= v_today or p_day > v_today + s.days_ahead then raise exception 'bad_day'; end if;
  if (select count(*) from public.bookings b
      where regexp_replace(b.phone, '\D', '', 'g') = regexp_replace(p_phone, '\D', '', 'g')
        and b.created_at > now() - interval '1 hour') >= 5 then raise exception 'too_many'; end if;
  v_work := extract(dow from p_day)::int = any (s.work_days);
  if v_work then
    if p_slot is null then raise exception 'slot_required'; end if;
    v_times := public._times(p_slot, case when p_service2 is null then 1 else 2 end);
  end if;
  loop
    v_ref := 'NB-' || upper(substr(md5(random()::text || clock_timestamp()::text), 1, 5));
    exit when not exists (select 1 from public.bookings b where b.ref = v_ref);
  end loop;
  v_status := case when s.auto_confirm and v_work then 'Confirmed' else 'Pending' end;
  insert into public.bookings (ref, name, phone, email, service, service2, notes, day, slots, times, preferred, status)
  values (v_ref, trim(p_name), trim(p_phone), nullif(trim(p_email), ''), p_service, p_service2,
          nullif(trim(p_notes), ''), p_day, public._slots_of(v_times), v_times, nullif(trim(p_preferred), ''), v_status)
  returning bookings.id, bookings.token into v_id, v_tok;
  if cardinality(v_times) > 0 then perform public._hold(v_id, p_day, v_times); end if;
  return query select v_ref, v_tok;
end $$;

drop function if exists public.get_booking(uuid);
create function public.get_booking(p_token uuid)
returns table (ref text, name text, service text, service2 text, day date, slots int[], times text[],
               preferred text, status text, proposed_slot int, proposed_day date, proposed_times text[], proposed_by text)
language plpgsql security definer set search_path = public as $$
begin
  perform public.release_expired();
  return query
    select b.ref, b.name, b.service, b.service2, b.day, public._slots_of(b.times), b.times, b.preferred, b.status,
           public._idx(b.proposed_times[1]), b.proposed_day, b.proposed_times, b.proposed_by
    from public.bookings b where b.token = p_token;
end $$;

create or replace function public.client_cancel(p_token uuid) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; s public.settings%rowtype;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  select * into s from public.settings where id = 1;
  if b.status in ('Cancelled','Declined') then return b.status; end if;
  if cardinality(b.times) > 0 and public._appt_at(b.day, b.times[1]) - make_interval(hours => s.cutoff_hours) < now()
     and b.status in ('Confirmed','New time proposed','Change requested') then raise exception 'inside_cutoff'; end if;
  update public.bookings set status = 'Cancelled', proposed_slot = null, proposed_day = null, proposed_times = null,
    proposed_by = null, proposed_at = null, prev_status = null where id = b.id;
  delete from public.slot_holds where booking_id = b.id;
  return 'Cancelled';
end $$;

-- Client accepts Hazel's suggested day and time.
create or replace function public.client_accept(p_token uuid) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  if b.status <> 'New time proposed' or b.proposed_day is null then raise exception 'nothing_to_accept'; end if;
  delete from public.slot_holds where booking_id = b.id and not (day = b.proposed_day and slot_time = any (b.proposed_times));
  update public.bookings set day = b.proposed_day, times = b.proposed_times, slots = public._slots_of(b.proposed_times),
    status = 'Confirmed', proposed_slot = null, proposed_day = null, proposed_times = null, proposed_by = null,
    proposed_at = null, prev_status = null where id = b.id;
  return 'Confirmed';
end $$;

-- Client says no to Hazel's suggestion: original booking stays, suggested slot is released.
create or replace function public.client_decline_proposal(p_token uuid) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  if b.status <> 'New time proposed' then raise exception 'nothing_to_decline'; end if;
  delete from public.slot_holds where booking_id = b.id and day = b.proposed_day and slot_time = any (b.proposed_times);
  update public.bookings set status = coalesce(b.prev_status, 'Pending'), proposed_slot = null, proposed_day = null,
    proposed_times = null, proposed_by = null, proposed_at = null, prev_status = null where id = b.id;
  return coalesce(b.prev_status, 'Pending');
end $$;

-- Client asks for a different day or time. The new slot is held until Hazel answers.
create or replace function public.client_request_change(p_token uuid, p_day date, p_slot int) returns text
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; s public.settings%rowtype; v_times text[]; v_today date;
begin
  select * into b from public.bookings where token = p_token;
  if not found then raise exception 'not_found'; end if;
  select * into s from public.settings where id = 1;
  v_today := (now() at time zone 'Africa/Blantyre')::date;
  if b.status not in ('Pending','Confirmed') then raise exception 'not_changeable'; end if;
  if cardinality(b.times) = 0 then raise exception 'by_arrangement'; end if;
  if public._appt_at(b.day, b.times[1]) - make_interval(hours => s.cutoff_hours) < now() then raise exception 'inside_cutoff'; end if;
  if p_day <= v_today or p_day > v_today + s.days_ahead or not (extract(dow from p_day)::int = any (s.work_days)) then raise exception 'bad_day'; end if;
  v_times := public._times(p_slot, cardinality(b.times));
  perform public._hold(b.id, p_day, v_times);
  update public.bookings set prev_status = b.status, status = 'Change requested', proposed_day = p_day, proposed_times = v_times,
    proposed_slot = public._idx(v_times[1]), proposed_by = 'client', proposed_at = now() where id = b.id;
  return 'Change requested';
end $$;

-- ============ ADMIN FUNCTIONS ============
create or replace function public.admin_set_status(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  if p_status not in ('Confirmed','Declined','Cancelled') then raise exception 'bad_status'; end if;
  update public.bookings set status = p_status, proposed_slot = null, proposed_day = null, proposed_times = null,
    proposed_by = null, proposed_at = null, prev_status = null where id = p_id;
  if p_status in ('Declined','Cancelled') then delete from public.slot_holds where booking_id = p_id; end if;
  if p_status = 'Confirmed' then
    delete from public.slot_holds h using public.bookings b where b.id = p_id and h.booking_id = b.id
      and not (h.day = b.day and h.slot_time = any (b.times));
  end if;
end $$;

-- Suggest any day and time. The client accepts or declines from their link.
create or replace function public.admin_propose(p_id uuid, p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; v_times text[];
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = p_id;
  if not found then raise exception 'not_found'; end if;
  if cardinality(b.times) = 0 then raise exception 'unsupported'; end if;
  if b.status not in ('Pending','Confirmed','New time proposed') then raise exception 'not_changeable'; end if;
  v_times := public._times(p_slot, cardinality(b.times));
  if b.status = 'New time proposed' then
    delete from public.slot_holds where booking_id = b.id and day = b.proposed_day and slot_time = any (b.proposed_times);
  end if;
  perform public._hold(b.id, p_day, v_times);
  update public.bookings set prev_status = case when b.status = 'New time proposed' then b.prev_status else b.status end,
    status = 'New time proposed', proposed_day = p_day, proposed_times = v_times, proposed_slot = public._idx(v_times[1]),
    proposed_by = 'hazel', proposed_at = now() where id = b.id;
end $$;

create or replace function public.admin_propose(p_id uuid, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_propose(p_id, (select day from public.bookings where id = p_id), p_slot);
end $$;

-- Move a booking straight to another day and time, no client step.
create or replace function public.admin_move(p_id uuid, p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; v_times text[];
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = p_id;
  if not found then raise exception 'not_found'; end if;
  if cardinality(b.times) = 0 then raise exception 'unsupported'; end if;
  if b.status not in ('Pending','Confirmed') then raise exception 'not_changeable'; end if;
  v_times := public._times(p_slot, cardinality(b.times));
  delete from public.slot_holds where booking_id = b.id;
  perform public._hold(b.id, p_day, v_times);
  update public.bookings set day = p_day, times = v_times, slots = public._slots_of(v_times) where id = b.id;
end $$;

create or replace function public.admin_move(p_id uuid, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.admin_move(p_id, (select day from public.bookings where id = p_id), p_slot);
end $$;

-- Hazel answers a client's change request.
create or replace function public.admin_resolve_change(p_id uuid, p_accept boolean) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype;
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  select * into b from public.bookings where id = p_id;
  if not found or b.status <> 'Change requested' then raise exception 'nothing_to_resolve'; end if;
  if p_accept then
    delete from public.slot_holds where booking_id = b.id and not (day = b.proposed_day and slot_time = any (b.proposed_times));
    update public.bookings set day = b.proposed_day, times = b.proposed_times, slots = public._slots_of(b.proposed_times),
      status = coalesce(b.prev_status, 'Confirmed'), proposed_slot = null, proposed_day = null, proposed_times = null,
      proposed_by = null, proposed_at = null, prev_status = null where id = b.id;
  else
    delete from public.slot_holds where booking_id = b.id and day = b.proposed_day and slot_time = any (b.proposed_times);
    update public.bookings set status = coalesce(b.prev_status, 'Confirmed'), proposed_slot = null, proposed_day = null,
      proposed_times = null, proposed_by = null, proposed_at = null, prev_status = null where id = b.id;
  end if;
end $$;

create or replace function public.admin_block(p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare v_t text[];
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  v_t := public._times(p_slot, 1);
  insert into public.slot_holds (day, slot, slot_time, booking_id) values (p_day, p_slot, v_t[1], null) on conflict do nothing;
end $$;

create or replace function public.admin_unblock(p_day date, p_slot int) returns void
language plpgsql security definer set search_path = public as $$
declare v_t text[];
begin
  if not public.is_admin() then raise exception 'not_allowed'; end if;
  v_t := public._times(p_slot, 1);
  delete from public.slot_holds where day = p_day and slot_time = v_t[1] and booking_id is null;
end $$;

-- ============ WHO CAN CALL WHAT (re-set from scratch) ============
revoke execute on all functions in schema public from public, anon, authenticated;

grant execute on function public.get_settings() to anon, authenticated;
grant execute on function public.get_taken(date, date) to anon, authenticated;
grant execute on function public.create_booking(text,text,text,text,text,text,date,int,text) to anon, authenticated;
grant execute on function public.get_booking(uuid) to anon, authenticated;
grant execute on function public.find_booking(text,text) to anon, authenticated;
grant execute on function public.client_cancel(uuid) to anon, authenticated;
grant execute on function public.client_accept(uuid) to anon, authenticated;
grant execute on function public.client_decline_proposal(uuid) to anon, authenticated;
grant execute on function public.client_request_change(uuid, date, int) to anon, authenticated;
grant execute on function public.release_expired() to anon, authenticated;
grant execute on function public.can_upload(text) to anon, authenticated;

grant execute on function public.is_admin() to authenticated;
grant execute on function public.admin_set_status(uuid, text) to authenticated;
grant execute on function public.admin_propose(uuid, date, int) to authenticated;
grant execute on function public.admin_propose(uuid, int) to authenticated;
grant execute on function public.admin_move(uuid, date, int) to authenticated;
grant execute on function public.admin_move(uuid, int) to authenticated;
grant execute on function public.admin_resolve_change(uuid, boolean) to authenticated;
grant execute on function public.admin_block(date, int) to authenticated;
grant execute on function public.admin_unblock(date, int) to authenticated;
