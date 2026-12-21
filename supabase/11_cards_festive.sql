-- 11: editable cards (About tags, How it works, reviews) and the festive theme setting. Run after 01-10.
alter table public.site_content drop constraint if exists site_content_key_check;
alter table public.site_content add constraint site_content_key_check
  check (key in ('about_text','find_text','faq','address_text','maps_url','about_chips','how_steps','reviews','festive'));
