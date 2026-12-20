-- 08: allow an "About" photo in the dashboard's Photos editor.
alter table public.site_photos drop constraint if exists site_photos_slot_check;
alter table public.site_photos add constraint site_photos_slot_check
  check (slot in ('hero','gel','acrylic','pedicure','lashes','gallery','about'));
