-- Store Tarmanini public profile, locations, and social/contact links.
-- Apply after 202612040001_store_collections.sql on an existing database.
-- No real merchant contact data is seeded; the singleton profile starts as an unpublished draft.
begin;

create table if not exists public.store_profile (
  id boolean primary key default true check (id),
  store_name_ar text,
  store_name_en text,
  owner_name_ar text,
  owner_name_en text,
  description_ar text,
  description_en text,
  phone text,
  whatsapp_phone text,
  email text,
  opening_hours_ar text,
  opening_hours_en text,
  is_published boolean not null default false,
  updated_at timestamptz not null default now(),
  constraint store_profile_name_ar_length check (store_name_ar is null or pg_catalog.char_length(store_name_ar)<=120),
  constraint store_profile_name_en_length check (store_name_en is null or pg_catalog.char_length(store_name_en)<=120),
  constraint store_profile_owner_ar_length check (owner_name_ar is null or pg_catalog.char_length(owner_name_ar)<=100),
  constraint store_profile_owner_en_length check (owner_name_en is null or pg_catalog.char_length(owner_name_en)<=100),
  constraint store_profile_description_ar_length check (description_ar is null or pg_catalog.char_length(description_ar)<=1500),
  constraint store_profile_description_en_length check (description_en is null or pg_catalog.char_length(description_en)<=1500),
  constraint store_profile_hours_ar_length check (opening_hours_ar is null or pg_catalog.char_length(opening_hours_ar)<=500),
  constraint store_profile_hours_en_length check (opening_hours_en is null or pg_catalog.char_length(opening_hours_en)<=500),
  constraint store_profile_email_format check (email is null or (pg_catalog.char_length(email)<=254 and email ~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$')),
  constraint store_profile_phone_format check (
    (phone is null or (phone ~ '^\+?[0-9 ()-]+$' and pg_catalog.char_length(pg_catalog.regexp_replace(phone,'[^0-9]','','g')) between 7 and 15))
    and (whatsapp_phone is null or (whatsapp_phone ~ '^\+?[0-9 ()-]+$' and pg_catalog.char_length(pg_catalog.regexp_replace(whatsapp_phone,'[^0-9]','','g')) between 7 and 15))
  ),
  constraint store_profile_publish_required check (
    not is_published or (
      nullif(pg_catalog.btrim(store_name_ar),'') is not null
      and nullif(pg_catalog.btrim(owner_name_ar),'') is not null
      and (nullif(pg_catalog.btrim(phone),'') is not null
        or nullif(pg_catalog.btrim(whatsapp_phone),'') is not null)
    )
  )
);

-- One stable parent row lets address/link records be added before publication.
-- It contains no owner, address, phone, or social-link values.
insert into public.store_profile (id,is_published) values (true,false)
on conflict (id) do nothing;

create table if not exists public.store_locations (
  id uuid primary key default gen_random_uuid(),
  profile_id boolean not null default true references public.store_profile(id) on update cascade on delete cascade,
  label_ar text not null,
  label_en text,
  address_ar text not null,
  address_en text,
  phone text,
  map_url text,
  latitude numeric(9,6),
  longitude numeric(9,6),
  sort_order integer not null default 0,
  is_published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint store_locations_label_ar_length check (pg_catalog.char_length(pg_catalog.btrim(label_ar)) between 1 and 100),
  constraint store_locations_label_en_length check (label_en is null or pg_catalog.char_length(label_en)<=100),
  constraint store_locations_address_ar_length check (pg_catalog.char_length(pg_catalog.btrim(address_ar)) between 1 and 1000),
  constraint store_locations_address_en_length check (address_en is null or pg_catalog.char_length(address_en)<=1000),
  constraint store_locations_phone_format check (phone is null or (phone ~ '^\+?[0-9 ()-]+$' and pg_catalog.char_length(pg_catalog.regexp_replace(phone,'[^0-9]','','g')) between 7 and 15)),
  constraint store_locations_map_url_https check (map_url is null or (pg_catalog.char_length(map_url)<=2000 and map_url ~* '^https://[^[:space:]]+$')),
  constraint store_locations_coordinates_pair check ((latitude is null)=(longitude is null)),
  constraint store_locations_latitude_range check (latitude is null or latitude between -90 and 90),
  constraint store_locations_longitude_range check (longitude is null or longitude between -180 and 180),
  constraint store_locations_sort_nonnegative check (sort_order>=0)
);
create index if not exists store_locations_public_order_idx
  on public.store_locations(profile_id,sort_order,id) where is_published;

create table if not exists public.store_contact_links (
  id uuid primary key default gen_random_uuid(),
  profile_id boolean not null default true references public.store_profile(id) on update cascade on delete cascade,
  platform text not null check (platform in ('facebook','instagram','tiktok','telegram','youtube','x','snapchat','whatsapp','website','other')),
  label_ar text,
  label_en text,
  url text not null,
  sort_order integer not null default 0,
  is_published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint store_contact_links_url_https check (pg_catalog.char_length(url)<=2000 and url ~* '^https://[^[:space:]]+$'),
  constraint store_contact_links_label_ar_length check (label_ar is null or pg_catalog.char_length(label_ar)<=100),
  constraint store_contact_links_label_en_length check (label_en is null or pg_catalog.char_length(label_en)<=100),
  constraint store_contact_links_sort_nonnegative check (sort_order>=0),
  constraint store_contact_links_unique_url unique(profile_id,platform,url)
);
create index if not exists store_contact_links_public_order_idx
  on public.store_contact_links(profile_id,sort_order,id) where is_published;

alter table public.store_profile owner to postgres;
alter table public.store_locations owner to postgres;
alter table public.store_contact_links owner to postgres;
alter table public.store_profile enable row level security;
alter table public.store_locations enable row level security;
alter table public.store_contact_links enable row level security;
revoke all privileges on table public.store_profile,public.store_locations,public.store_contact_links from public,anon,authenticated;
grant select on public.store_profile,public.store_locations,public.store_contact_links to anon,authenticated;
grant update on public.store_profile to authenticated;
grant insert,update,delete on public.store_locations,public.store_contact_links to authenticated;

drop policy if exists lvc_store_profile_public_read on public.store_profile;
drop policy if exists lvc_store_profile_admin_read on public.store_profile;
drop policy if exists lvc_store_profile_admin_update on public.store_profile;
create policy lvc_store_profile_public_read on public.store_profile for select to anon,authenticated
  using (is_published);
create policy lvc_store_profile_admin_read on public.store_profile for select to authenticated
  using ((select public.is_admin()));
create policy lvc_store_profile_admin_update on public.store_profile for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

drop policy if exists lvc_store_locations_public_read on public.store_locations;
drop policy if exists lvc_store_locations_admin_all on public.store_locations;
create policy lvc_store_locations_public_read on public.store_locations for select to anon,authenticated
  using (is_published and exists (
    select 1 from public.store_profile p where p.id=profile_id and p.is_published
  ));
create policy lvc_store_locations_admin_all on public.store_locations for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

drop policy if exists lvc_store_contact_links_public_read on public.store_contact_links;
drop policy if exists lvc_store_contact_links_admin_all on public.store_contact_links;
create policy lvc_store_contact_links_public_read on public.store_contact_links for select to anon,authenticated
  using (is_published and exists (
    select 1 from public.store_profile p where p.id=profile_id and p.is_published
  ));
create policy lvc_store_contact_links_admin_all on public.store_contact_links for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

create or replace function public._lvc_store_contact_touch_updated_at()
returns trigger language plpgsql set search_path=''
as $$ begin new.updated_at:=pg_catalog.now(); return new; end $$;
alter function public._lvc_store_contact_touch_updated_at() owner to postgres;
revoke all privileges on function public._lvc_store_contact_touch_updated_at() from public,anon,authenticated;
drop trigger if exists lvc_store_profile_touch_updated_at on public.store_profile;
create trigger lvc_store_profile_touch_updated_at before update on public.store_profile
  for each row execute function public._lvc_store_contact_touch_updated_at();
drop trigger if exists lvc_store_locations_touch_updated_at on public.store_locations;
create trigger lvc_store_locations_touch_updated_at before update on public.store_locations
  for each row execute function public._lvc_store_contact_touch_updated_at();
drop trigger if exists lvc_store_contact_links_touch_updated_at on public.store_contact_links;
create trigger lvc_store_contact_links_touch_updated_at before update on public.store_contact_links
  for each row execute function public._lvc_store_contact_touch_updated_at();

comment on table public.store_profile is 'Public store identity and owner/contact information. Singleton starts unpublished; only admins can edit it.';
comment on table public.store_locations is 'Admin-managed store addresses and optional coordinates/map URLs; public reads only published rows while the profile is published.';
comment on table public.store_contact_links is 'Admin-managed social/contact links; public reads only published HTTPS links while the profile is published.';
comment on column public.store_profile.owner_name_ar is 'Merchant-provided owner name for customer display; never inferred or seeded.';
comment on column public.store_profile.phone is 'Merchant-provided public store phone; not an order/customer phone.';

commit;
