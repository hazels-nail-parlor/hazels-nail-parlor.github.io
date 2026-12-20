-- 10: separate address and Google Maps link in the editable page text. Run after 01-09.
alter table public.site_content drop constraint if exists site_content_key_check;
alter table public.site_content add constraint site_content_key_check
  check (key in ('about_text','find_text','faq','address_text','maps_url'));
