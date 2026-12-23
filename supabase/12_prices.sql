-- 12: price list. Run after 01-11. Loads Hazel's current list as the starting data.
alter table public.site_content drop constraint if exists site_content_key_check;
alter table public.site_content add constraint site_content_key_check
  check (key in ('about_text','find_text','faq','address_text','maps_url','about_chips','how_steps','reviews','festive',
                 'prices_on','prices_note','prices_updated'));

create table if not exists public.price_items (
  id uuid primary key default gen_random_uuid(),
  category text not null check (char_length(category) between 1 and 40),
  name text not null check (char_length(name) between 1 and 80),
  price integer not null check (price >= 0 and price <= 100000000),
  variant boolean not null default false,      -- shown indented under the line above
  plus boolean not null default false,         -- shown as +MK10,000 (an add-on)
  from_price boolean not null default false,   -- shown as "from MK..."
  hidden boolean not null default false,
  position int not null default 0,
  created_at timestamptz not null default now()
);
alter table public.price_items enable row level security;
revoke all on public.price_items from anon, authenticated;
grant select on public.price_items to anon, authenticated;
grant insert, update, delete on public.price_items to authenticated;
drop policy if exists price_read_public on public.price_items;
create policy price_read_public on public.price_items for select to anon, authenticated using (hidden = false);
drop policy if exists price_admin_all on public.price_items;
create policy price_admin_all on public.price_items for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

insert into public.price_items (category, name, price, variant, plus, from_price, hidden, position)
select * from (values
  ('Manicure','Artificial nails',25000,false,false,false,false,0),
  ('Manicure','Acrylic builder',30000,true,false,false,false,1),
  ('Manicure','Natural nails',20000,false,false,false,false,2),
  ('Manicure','With builder gel',25000,true,false,false,false,3),
  ('Manicure','Lastic hardener',23000,true,false,false,false,4),
  ('Manicure','Acrylic nails',35000,false,false,false,false,5),
  ('Manicure','With art',40000,true,false,false,false,6),
  ('Pedicure','Prof. pedi',35000,false,false,false,false,7),
  ('Pedicure','With artificial',10000,true,true,false,false,8),
  ('Pedicure','Herbal scrub',40000,false,false,false,false,9),
  ('Pedicure','Original scrub',25000,false,false,false,false,10),
  ('Pedicure','Natural nails',15000,false,false,false,false,11),
  ('Pedicure','Artificial nails',20000,false,false,false,false,12),
  ('Others','Special hand care',35000,false,false,false,false,13),
  ('Others','Paraffin wax (feet)',25000,false,false,false,false,14),
  ('Others','Paraffin wax (hands)',20000,false,false,false,false,15),
  ('Others','Soak off',5000,false,false,false,false,16),
  ('Others','Refill',20000,false,false,false,false,17),
  ('Others','Broken nail repair',1000,false,false,false,false,18),
  ('Additional services','Extra length',10000,false,true,false,false,19),
  ('Additional services','Nailcare package',35000,false,false,false,false,20)
) as v(category, name, price, variant, plus, from_price, hidden, position)
where not exists (select 1 from public.price_items);
