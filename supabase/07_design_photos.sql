-- 07: small design previews on the client's booking page, plus notes. Run after 01-06.
alter table public.bookings add column if not exists inspo_thumbs text[] not null default '{}';

-- The client's browser saves tiny previews right after booking (within 15 minutes).
create or replace function public.attach_thumbs(p_token uuid, p_thumbs text[]) returns void
language plpgsql security definer set search_path = public as $$
declare b public.bookings%rowtype; t text;
begin
  select * into b from public.bookings where token = p_token;
  if not found or b.created_at < now() - interval '15 minutes' then raise exception 'not_allowed'; end if;
  if cardinality(p_thumbs) > 3 then raise exception 'too_many'; end if;
  foreach t in array p_thumbs loop
    if t not like 'data:image/jpeg;base64,%' or char_length(t) > 60000 then raise exception 'bad_thumb'; end if;
  end loop;
  update public.bookings set inspo_thumbs = p_thumbs where id = b.id;
end $$;

-- The booking page now also gets the client's notes and previews.
drop function if exists public.get_booking(uuid);
create function public.get_booking(p_token uuid)
returns table (ref text, name text, service text, service2 text, day date, slots int[], times text[],
               preferred text, notes text, status text, proposed_slot int, proposed_day date,
               proposed_times text[], proposed_by text, inspo_thumbs text[])
language plpgsql security definer set search_path = public as $$
begin
  perform public.release_expired();
  return query
    select b.ref, b.name, b.service, b.service2, b.day, public._slots_of(b.times), b.times, b.preferred, b.notes,
           b.status, public._idx(b.proposed_times[1]), b.proposed_day, b.proposed_times, b.proposed_by, b.inspo_thumbs
    from public.bookings b where b.token = p_token;
end $$;

revoke execute on function public.get_booking(uuid) from public;
revoke execute on function public.attach_thumbs(uuid, text[]) from public;
grant execute on function public.get_booking(uuid) to anon, authenticated;
grant execute on function public.attach_thumbs(uuid, text[]) to anon, authenticated;
