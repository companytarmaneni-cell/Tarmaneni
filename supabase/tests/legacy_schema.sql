-- LVC TARMANI database schema
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  role text not null default 'customer' check (role in ('customer','admin')),
  preferred_language text not null default 'ar' check (preferred_language in ('ar','en')),
  preferred_currency text not null default 'USD',
  created_at timestamptz not null default now()
);

create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null check (slug in ('men','women','kids')),
  name_ar text not null, name_en text not null,
  is_active boolean not null default true, sort_order int not null default 0
);
insert into public.categories(slug,name_ar,name_en,sort_order) values
('men','الألبسة الرجالية','Men',1),('women','الألبسة النسائية','Women',2),
('kids','الألبسة الولادية','Kids',3) on conflict(slug) do nothing;

create table if not exists public.exchange_rates (
  currency_code text primary key check (currency_code ~ '^[A-Z]{3}$'),
  currency_name_ar text not null,
  currency_name_en text not null,
  rate_from_usd numeric(18,8) not null check (rate_from_usd > 0),
  symbol text not null,
  is_active boolean not null default true,
  updated_at timestamptz not null default now()
);
insert into public.exchange_rates(currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol)
values ('USD','دولار أمريكي','US Dollar',1,'$'),
('EUR','يورو','Euro',0.92,'€'),('ILS','شيكل','Israeli Shekel',3.7,'₪'),
('SYP','ليرة سورية','Syrian Pound',13000,'ل.س')
on conflict(currency_code) do nothing;
-- Rates above are example seed values only. Replace with verified current rates.

create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  category_id uuid not null references public.categories(id),
  name_ar text not null, name_en text not null,
  description_ar text, description_en text,
  price numeric(12,2) not null check(price >= 0),
  sale_price numeric(12,2) check(sale_price is null or sale_price >= 0),
  currency text not null default 'USD' references public.exchange_rates(currency_code),
  sku text unique,
  stock_quantity int not null default 0 check(stock_quantity >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists products_category_active_idx on public.products(category_id,is_active);
create index if not exists products_created_idx on public.products(created_at desc);

create table if not exists public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  storage_path text not null,
  alt_ar text, alt_en text, sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create table if not exists public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  size text, color text, sku text unique,
  stock_quantity int not null default 0 check(stock_quantity >= 0)
);
create table if not exists public.favorites (
  user_id uuid not null references auth.users(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(user_id,product_id)
);
create table if not exists public.orders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id),
  status text not null default 'pending' check(status in
    ('pending','confirmed','processing','shipped','delivered','cancelled')),
  customer_name text not null, phone text not null, address text not null, notes text,
  subtotal numeric(12,2) not null default 0,
  delivery_fee numeric(12,2) not null default 0,
  total numeric(12,2) not null default 0,
  currency text not null default 'USD' references public.exchange_rates(currency_code),
  created_at timestamptz not null default now()
);
create table if not exists public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name_ar text not null, product_name_en text not null,
  unit_price numeric(12,2) not null check(unit_price >= 0),
  quantity int not null check(quantity > 0),
  selected_size text, selected_color text
);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 insert into public.profiles(id,full_name)
 values(new.id,coalesce(new.raw_user_meta_data ->> 'full_name',''));
 return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute procedure public.handle_new_user();

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
 select exists(select 1 from public.profiles p
 where p.id=(select auth.uid()) and p.role='admin');
$$;

alter table public.profiles enable row level security;
alter table public.categories enable row level security;
alter table public.exchange_rates enable row level security;
alter table public.products enable row level security;
alter table public.product_images enable row level security;
alter table public.product_variants enable row level security;
alter table public.favorites enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;

create policy "profiles self or admin read" on public.profiles for select to authenticated
using(id=(select auth.uid()) or public.is_admin());
create policy "profiles self update" on public.profiles for update to authenticated
using(id=(select auth.uid())) with check(id=(select auth.uid()) and role='customer');
create policy "profiles admin update" on public.profiles for update to authenticated
using(public.is_admin()) with check(public.is_admin());

create policy "categories public read" on public.categories for select to anon,authenticated
using(is_active or public.is_admin());
create policy "categories admin all" on public.categories for all to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "rates public read" on public.exchange_rates for select to anon,authenticated
using(is_active or public.is_admin());
create policy "rates admin all" on public.exchange_rates for all to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "products public read" on public.products for select to anon,authenticated
using(is_active or public.is_admin());
create policy "products admin all" on public.products for all to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "images public read" on public.product_images for select to anon,authenticated using(true);
create policy "images admin all" on public.product_images for all to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "variants public read" on public.product_variants for select to anon,authenticated using(true);
create policy "variants admin all" on public.product_variants for all to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "favorites own" on public.favorites for all to authenticated
using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy "orders own or admin read" on public.orders for select to authenticated
using(user_id=(select auth.uid()) or public.is_admin());
create policy "orders own create" on public.orders for insert to authenticated
with check(user_id=(select auth.uid()));
create policy "orders admin update" on public.orders for update to authenticated
using(public.is_admin()) with check(public.is_admin());
create policy "order items own/admin read" on public.order_items for select to authenticated
using(exists(select 1 from public.orders o where o.id=order_id
and (o.user_id=(select auth.uid()) or public.is_admin())));
create policy "order items own create" on public.order_items for insert to authenticated
with check(exists(select 1 from public.orders o where o.id=order_id and o.user_id=(select auth.uid())));
create policy "order items admin manage" on public.order_items for all to authenticated
using(public.is_admin()) with check(public.is_admin());

insert into storage.buckets(id,name,public) values('product-images','product-images',true)
on conflict(id) do update set public=true;
create policy "public product image read" on storage.objects for select to anon,authenticated
using(bucket_id='product-images');
create policy "admin image insert" on storage.objects for insert to authenticated
with check(bucket_id='product-images' and public.is_admin());
create policy "admin image update" on storage.objects for update to authenticated
using(bucket_id='product-images' and public.is_admin())
with check(bucket_id='product-images' and public.is_admin());
create policy "admin image delete" on storage.objects for delete to authenticated
using(bucket_id='product-images' and public.is_admin());
