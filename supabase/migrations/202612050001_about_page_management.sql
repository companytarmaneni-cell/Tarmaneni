-- Add customizable About-page sections and branch-specific social links.
-- Existing owner names, addresses, phone numbers, and social URLs remain untouched.
begin;

alter table public.store_contact_links
  add column if not exists location_id uuid;

do $lvc_add_location_fk$
begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid='public.store_contact_links'::regclass
      and conname='store_contact_links_location_id_fkey'
  ) then
    alter table public.store_contact_links
      add constraint store_contact_links_location_id_fkey
      foreign key (location_id) references public.store_locations(id) on delete cascade;
  end if;
end
$lvc_add_location_fk$;

alter table public.store_contact_links
  drop constraint if exists store_contact_links_unique_url;
create unique index if not exists store_contact_links_general_unique_idx
  on public.store_contact_links(profile_id,platform,url) where location_id is null;
create unique index if not exists store_contact_links_location_unique_idx
  on public.store_contact_links(profile_id,location_id,platform,url) where location_id is not null;

create table if not exists public.store_about_sections (
  id uuid primary key default gen_random_uuid(),
  profile_id boolean not null default true references public.store_profile(id) on update cascade on delete cascade,
  title_ar text not null,
  title_en text,
  body_ar text not null,
  body_en text,
  sort_order integer not null default 0,
  is_published boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint store_about_sections_title_ar_length check (pg_catalog.char_length(pg_catalog.btrim(title_ar)) between 1 and 120),
  constraint store_about_sections_title_en_length check (title_en is null or pg_catalog.char_length(title_en)<=120),
  constraint store_about_sections_body_ar_length check (pg_catalog.char_length(pg_catalog.btrim(body_ar)) between 1 and 3000),
  constraint store_about_sections_body_en_length check (body_en is null or pg_catalog.char_length(body_en)<=3000),
  constraint store_about_sections_sort_nonnegative check (sort_order>=0)
);
create index if not exists store_about_sections_public_order_idx
  on public.store_about_sections(profile_id,sort_order,id) where is_published;

alter table public.store_about_sections owner to postgres;
alter table public.store_about_sections enable row level security;
revoke all privileges on table public.store_about_sections from public,anon,authenticated;
grant select on public.store_about_sections to anon,authenticated;
grant insert,update,delete on public.store_about_sections to authenticated;

drop policy if exists lvc_store_contact_links_public_read on public.store_contact_links;
create policy lvc_store_contact_links_public_read on public.store_contact_links for select to anon,authenticated
  using (
    is_published
    and exists (select 1 from public.store_profile p where p.id=profile_id and p.is_published)
    and (
      location_id is null
      or exists (
        select 1 from public.store_locations l
        where l.id=location_id and l.profile_id=store_contact_links.profile_id and l.is_published
      )
    )
  );

drop policy if exists lvc_store_about_sections_public_read on public.store_about_sections;
drop policy if exists lvc_store_about_sections_admin_all on public.store_about_sections;
create policy lvc_store_about_sections_public_read on public.store_about_sections for select to anon,authenticated
  using (is_published and exists (
    select 1 from public.store_profile p where p.id=profile_id and p.is_published
  ));
create policy lvc_store_about_sections_admin_all on public.store_about_sections for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

create or replace function public._lvc_store_contact_touch_updated_at()
returns trigger language plpgsql set search_path=''
as $$ begin new.updated_at:=pg_catalog.now(); return new; end $$;
alter function public._lvc_store_contact_touch_updated_at() owner to postgres;
revoke all privileges on function public._lvc_store_contact_touch_updated_at() from public,anon,authenticated;
drop trigger if exists lvc_store_about_sections_touch_updated_at on public.store_about_sections;
create trigger lvc_store_about_sections_touch_updated_at before update on public.store_about_sections
  for each row execute function public._lvc_store_contact_touch_updated_at();

-- Only the store name is needed to publish the page. Missing merchant-supplied
-- owner/phone/address details are omitted until the manager provides them.
alter table public.store_profile drop constraint if exists store_profile_publish_required;
alter table public.store_profile add constraint store_profile_publish_required check (
  not is_published or nullif(pg_catalog.btrim(store_name_ar),'') is not null
);

-- Seed only the brand name and business description explicitly provided by the
-- user. Do not infer an owner name, founding date, address, phone, or social URL.
update public.store_profile
set store_name_ar=coalesce(nullif(pg_catalog.btrim(store_name_ar),''),'متجر ترمانيني'),
    store_name_en=coalesce(nullif(pg_catalog.btrim(store_name_en),''),'Tarmanini Store'),
    description_ar=coalesce(nullif(pg_catalog.btrim(description_ar),''),'متجر ترمانيني متخصص في بيع الألبسة الرجالية والنسائية والولادية بمختلف أنواعها.'),
    description_en=coalesce(nullif(pg_catalog.btrim(description_en),''),'Tarmanini Store specializes in a wide range of men’s, women’s, and children’s clothing.'),
    is_published=case when nullif(pg_catalog.btrim(store_name_ar),'') is null then true else is_published end
where id=true;

comment on table public.store_about_sections is 'Admin-managed, bilingual About-page sections. Public reads require section and store profile publication.';
comment on column public.store_contact_links.location_id is 'Optional branch binding; NULL denotes a store-wide link. Branch links are public only while their branch is published.';
comment on column public.store_profile.owner_name_ar is 'Merchant-provided owner name for customer display; never inferred or seeded.';
comment on column public.store_profile.phone is 'Merchant-provided public store phone; not an order/customer phone.';

commit;
