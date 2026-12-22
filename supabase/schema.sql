-- Standalone Supabase SQL Editor setup; no psql \i directives.
-- Existing projects should apply the ordered migrations listed in README_AR.md.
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
  is_verified boolean not null default false,
  updated_at timestamptz not null default now()
);
insert into public.exchange_rates(currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol,is_verified)
values ('USD','دولار أمريكي','US Dollar',1,'$',true),
('EUR','يورو','Euro',0.92,'€',false),('ILS','شيكل','Israeli Shekel',3.7,'₪',false),
('SYP','ليرة سورية','Syrian Pound',13000,'ل.س',false)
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

-- LVC TARMANI: run as postgres in Supabase SQL Editor AFTER the original schema.
-- Rerunnable; preserves all existing tables, rows and unverified example FX rates.
begin;

alter table public.exchange_rates add column if not exists is_verified boolean not null default false;
update public.exchange_rates set rate_from_usd=1,is_verified=true,is_active=true where currency_code='USD';
alter table public.product_variants add column if not exists is_active boolean not null default true;
alter table public.orders add column if not exists request_id uuid;
alter table public.orders add column if not exists request_payload jsonb;
alter table public.orders add column if not exists exchange_rate numeric(18,8) not null default 1;
alter table public.orders add column if not exists payment_method text not null default 'cod';
alter table public.orders add column if not exists stock_released boolean not null default false;
-- Original client-created orders did not deduct inventory through this RPC.
alter table public.orders add column if not exists inventory_managed boolean not null default false;
alter table public.orders add column if not exists updated_at timestamptz not null default now();
alter table public.order_items add column if not exists variant_id uuid references public.product_variants(id) on delete set null;
alter table public.order_items add column if not exists source_currency text;
alter table public.order_items add column if not exists source_exchange_rate numeric(18,8);
create unique index if not exists orders_user_request_uidx on public.orders(user_id,request_id);
create index if not exists order_items_product_idx on public.order_items(product_id,order_id);
create index if not exists order_items_variant_idx on public.order_items(variant_id);
create index if not exists orders_user_created_idx on public.orders(user_id,created_at desc);
create index if not exists product_variants_product_idx on public.product_variants(product_id,id);
create index if not exists product_images_product_idx on public.product_images(product_id,sort_order,id);

create table if not exists public.store_settings (
  id boolean primary key default true check(id),
  delivery_fee_usd numeric(12,2) not null default 0 check(delivery_fee_usd >= 0),
  accepting_orders boolean not null default true
);
insert into public.store_settings(id) values(true) on conflict(id) do nothing;
create table if not exists public.storage_cleanup_queue (
  id uuid primary key default gen_random_uuid(),
  path text not null unique,
  created_at timestamptz not null default now()
);

-- NOT VALID avoids rejecting historical rows; new orders must obey full invariants.
do $$ begin
  if not exists(select 1 from pg_catalog.pg_constraint where conrelid='public.exchange_rates'::regclass and conname='rates_usd_identity') then
    alter table public.exchange_rates add constraint rates_usd_identity
      check(currency_code <> 'USD' or (rate_from_usd=1 and is_verified and is_active)) not valid;
  end if;
  if not exists(select 1 from pg_catalog.pg_constraint where conrelid='public.orders'::regclass and conname='orders_rpc_integrity') then
    alter table public.orders add constraint orders_rpc_integrity check(request_id is null or
      (request_payload is not null and exchange_rate > 0 and payment_method='cod'
       and subtotal >= 0 and delivery_fee >= 0 and total=subtotal+delivery_fee
       and inventory_managed)) not valid;
  end if;
end $$;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path=''
as $$ begin
  insert into public.profiles(id,full_name,role)
  values(new.id,left(coalesce(new.raw_user_meta_data->>'full_name',''),120),'customer')
  on conflict(id) do nothing;
  return new;
end $$;
alter function public.handle_new_user() owner to postgres;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.role='admin'); $$;
alter function public.is_admin() owner to postgres;

-- Internal helpers have NO client EXECUTE grants. All callers run as postgres.
create or replace function public._lvc_order_json(p_order_id uuid)
returns jsonb language sql stable security definer set search_path=''
as $$
  select pg_catalog.to_jsonb(o) || pg_catalog.jsonb_build_object('order_items',coalesce(
    (select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(i) order by i.id) from public.order_items i where i.order_id=o.id),'[]'::jsonb))
  from public.orders o where o.id=p_order_id;
$$;

create or replace function public._lvc_refresh_stock(p_product_id uuid)
returns void language plpgsql security definer set search_path=''
as $$ declare v_sum bigint; begin
  select sum(v.stock_quantity)::bigint into v_sum from public.product_variants v
  where v.product_id=p_product_id and v.is_active;
  if v_sum is not null then
    if v_sum > 2147483647 then raise exception 'invalid_stock'; end if;
    update public.products set stock_quantity=v_sum::integer,updated_at=now() where id=p_product_id;
  end if;
end $$;

create or replace function public._lvc_release_stock(p_order_id uuid)
returns void language plpgsql security definer set search_path=''
as $$ declare v_order public.orders%rowtype; v_item record; v_id uuid; begin
  -- Caller first locks order. Product UUID order, then (product UUID, variant UUID)
  -- is shared by checkout/save/cancellation. No caller locks product then order.
  select * into v_order from public.orders where id=p_order_id for update;
  if v_order.stock_released then return; end if;
  if v_order.inventory_managed then
    perform p.id from public.products p where p.id in
      (select i.product_id from public.order_items i where i.order_id=p_order_id)
      order by p.id for update;
    perform v.id from public.product_variants v where v.product_id in
      (select i.product_id from public.order_items i where i.order_id=p_order_id)
      order by v.product_id,v.id for update;
    for v_item in select * from public.order_items where order_id=p_order_id order by product_id,variant_id nulls first loop
      if v_item.product_id is null then raise exception 'stock_reference_missing'; end if;
      if v_item.variant_id is not null then
        update public.product_variants set stock_quantity=stock_quantity+v_item.quantity where id=v_item.variant_id;
        if not found then raise exception 'stock_reference_missing'; end if;
      else
        update public.products set stock_quantity=stock_quantity+v_item.quantity where id=v_item.product_id;
        if not found then raise exception 'stock_reference_missing'; end if;
      end if;
    end loop;
    for v_id in select distinct product_id from public.order_items where order_id=p_order_id order by product_id loop
      perform public._lvc_refresh_stock(v_id);
    end loop;
  end if;
  update public.orders set stock_released=true,updated_at=now() where id=p_order_id;
end $$;

create or replace function public.search_products(p_query text default '',p_category_id uuid default null,p_offset int default 0,p_limit int default 20)
returns setof public.products language sql stable security invoker set search_path=''
as $$
  select p.* from public.products p join public.categories c on c.id=p.category_id
  where p.is_active and c.is_active and (p_category_id is null or p.category_id=p_category_id)
    and (coalesce(p_query,'')='' or
      pg_catalog.strpos(pg_catalog.lower(p.name_ar),pg_catalog.lower(left(coalesce(p_query,''),200)))>0 or
      pg_catalog.strpos(pg_catalog.lower(p.name_en),pg_catalog.lower(left(coalesce(p_query,''),200)))>0 or
      pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_ar,'')),pg_catalog.lower(left(coalesce(p_query,''),200)))>0 or
      pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_en,'')),pg_catalog.lower(left(coalesce(p_query,''),200)))>0)
  order by p.created_at desc,p.id
  offset least(greatest(coalesce(p_offset,0),0),100000)
  limit least(greatest(coalesce(p_limit,20),1),100);
$$;

create or replace function public.place_order(p_request_id uuid,p_items jsonb,p_customer_name text,p_phone text,p_address text,p_notes text default '',p_currency text default 'USD')
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_uid uuid := auth.uid(); v_order public.orders%rowtype; v_id uuid;
  v_payload jsonb; v_items jsonb; v_line jsonb; v_product public.products%rowtype;
  v_variant public.product_variants%rowtype; v_pid uuid; v_vid uuid; v_qty integer;
  v_target numeric; v_source numeric; v_unit numeric; v_subtotal numeric := 0;
  v_delivery numeric; v_fee numeric; v_accepting boolean; v_has_variants boolean;
  v_total_qty bigint; v_n integer; v_rate record;
begin
  if v_uid is null then raise exception 'auth_required'; end if;
  if not exists(select 1 from auth.users u where u.id=v_uid and
    (u.email_confirmed_at is not null or u.phone_confirmed_at is not null)) then raise exception 'account_unverified'; end if;
  if p_request_id is null or p_customer_name is null or length(btrim(p_customer_name)) not between 2 and 120
    or p_phone is null or length(btrim(p_phone)) not between 5 and 30
    or p_address is null or length(btrim(p_address)) not between 5 and 1000
    or length(coalesce(p_notes,''))>2000 or p_currency is null or p_currency !~ '^[A-Z]{3}$'
    then raise exception 'invalid_input'; end if;
  if p_items is null or pg_catalog.jsonb_typeof(p_items)<>'array' then raise exception 'invalid_items'; end if;
  v_n := pg_catalog.jsonb_array_length(p_items);
  if v_n not between 1 and 100 then raise exception 'invalid_items'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_items) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      coalesce(v_line->>'product_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
      (v_line->>'variant_id' is not null and (v_line->>'variant_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      pg_catalog.jsonb_typeof(v_line->'quantity') is distinct from 'number' or
      coalesce(v_line->>'quantity','') !~ '^[0-9]{1,4}$' or
      (v_line->>'quantity')::integer not between 1 and 1000 then raise exception 'invalid_items'; end if;
    if exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('product_id','variant_id','quantity')) then raise exception 'invalid_items'; end if;
  end loop;
  -- Canonical equality ignores line ordering, UUID case and absent-vs-null variant.
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('product_id',(x->>'product_id')::uuid,
    'variant_id',(x->>'variant_id')::uuid,'quantity',(x->>'quantity')::integer)
    order by (x->>'product_id')::uuid,(x->>'variant_id')::uuid nulls first),sum((x->>'quantity')::integer)
    into v_items,v_total_qty from pg_catalog.jsonb_array_elements(p_items) x;
  if v_total_qty>10000 then raise exception 'invalid_items'; end if;
  if exists(select 1 from pg_catalog.jsonb_array_elements(v_items) x
    group by x->>'product_id',x->>'variant_id' having count(*)>1) then raise exception 'duplicate_items'; end if;
  v_payload := pg_catalog.jsonb_build_object('items',v_items,'customer_name',btrim(p_customer_name),
    'phone',btrim(p_phone),'address',btrim(p_address),'notes',coalesce(p_notes,''),'currency',p_currency);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text||':'||p_request_id::text,0));
  select * into v_order from public.orders where user_id=v_uid and request_id=p_request_id for update;
  if found then
    if v_order.request_payload is distinct from v_payload then raise exception 'request_conflict'; end if;
    return public._lvc_order_json(v_order.id);
  end if;
  select delivery_fee_usd,accepting_orders into v_fee,v_accepting from public.store_settings where id=true for share;
  if not found or not v_accepting then raise exception 'orders_closed'; end if;
  if not exists(select 1 from public.exchange_rates where currency_code=p_currency) then raise exception 'currency_unavailable'; end if;
  v_id := gen_random_uuid();
  insert into public.orders(id,user_id,request_id,request_payload,customer_name,phone,address,notes,currency,inventory_managed)
  values(v_id,v_uid,p_request_id,v_payload,btrim(p_customer_name),btrim(p_phone),btrim(p_address),coalesce(p_notes,''),p_currency,true);
  perform p.id from public.products p where p.id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by p.id for update;
  perform v.id from public.product_variants v where v.product_id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by v.product_id,v.id for update;
  -- Freeze only the needed exchange rates, always in currency-code order.
  for v_rate in select r.* from public.exchange_rates r where r.currency_code=p_currency or r.currency_code in
    (select p.currency from public.products p where p.id in
      (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x))
    order by r.currency_code for share loop
    if not v_rate.is_active or not v_rate.is_verified or v_rate.rate_from_usd<=0 or
      (v_rate.currency_code<>'USD' and (v_rate.updated_at<now()-interval '24 hours' or v_rate.updated_at>now())) or
      (v_rate.currency_code='USD' and v_rate.rate_from_usd<>1) then raise exception 'currency_unavailable'; end if;
  end loop;
  select rate_from_usd into v_target from public.exchange_rates where currency_code=p_currency;
  if v_target is null then raise exception 'currency_unavailable'; end if;
  v_delivery := round(v_fee*v_target,2);
  for v_line in select value from pg_catalog.jsonb_array_elements(v_items) loop
    v_pid := (v_line->>'product_id')::uuid; v_vid := (v_line->>'variant_id')::uuid; v_qty := (v_line->>'quantity')::integer;
    select * into v_product from public.products where id=v_pid;
    if not found then raise exception 'product_unavailable'; end if;
    if not v_product.is_active or not exists(select 1 from public.categories where id=v_product.category_id and is_active)
      then raise exception 'product_unavailable'; end if;
    select exists(select 1 from public.product_variants where product_id=v_pid and is_active) into v_has_variants;
    v_variant := null;
    if v_vid is null then
      if v_has_variants then raise exception 'variant_required'; end if;
      if v_product.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    else
      select * into v_variant from public.product_variants where id=v_vid and product_id=v_pid and is_active;
      if not found then raise exception 'variant_unavailable'; end if;
      if v_variant.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    end if;
    select rate_from_usd into v_source from public.exchange_rates where currency_code=v_product.currency;
    if v_source is null then raise exception 'currency_unavailable'; end if;
    if v_product.sale_price is not null and v_product.sale_price>v_product.price then raise exception 'invalid_price'; end if;
    v_unit := round(coalesce(v_product.sale_price,v_product.price)/v_source*v_target,2);
    if v_unit<0 or v_unit>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    v_subtotal := v_subtotal+v_unit*v_qty;
    if v_subtotal+v_delivery>9999999999.99 or v_delivery>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    if v_vid is null then
      update public.products set stock_quantity=stock_quantity-v_qty,updated_at=now() where id=v_pid;
    else
      update public.product_variants set stock_quantity=stock_quantity-v_qty where id=v_vid;
    end if;
    insert into public.order_items(order_id,product_id,variant_id,product_name_ar,product_name_en,unit_price,quantity,selected_size,selected_color,source_currency,source_exchange_rate)
      values(v_id,v_pid,v_vid,v_product.name_ar,v_product.name_en,v_unit,v_qty,v_variant.size,v_variant.color,v_product.currency,v_source);
  end loop;
  for v_pid in select distinct (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x order by 1 loop
    perform public._lvc_refresh_stock(v_pid);
  end loop;
  update public.orders set subtotal=v_subtotal,delivery_fee=v_delivery,total=v_subtotal+v_delivery,exchange_rate=v_target,updated_at=now() where id=v_id;
  return public._lvc_order_json(v_id);
end $$;

create or replace function public.admin_transition_order(p_order_id uuid,p_status text)
returns jsonb language plpgsql security definer set search_path=''
as $$ declare v_order public.orders%rowtype; begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception 'order_not_found'; end if;
  if p_status is null or not (
    (v_order.status='pending' and p_status in ('confirmed','cancelled')) or
    (v_order.status='confirmed' and p_status in ('processing','cancelled')) or
    (v_order.status='processing' and p_status in ('shipped','cancelled')) or
    (v_order.status='shipped' and p_status='delivered')) then raise exception 'invalid_transition'; end if;
  if p_status='cancelled' then perform public._lvc_release_stock(p_order_id); end if;
  update public.orders set status=p_status,updated_at=now() where id=p_order_id;
  return public._lvc_order_json(p_order_id);
end $$;

create or replace function public.cancel_order(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$ declare v_order public.orders%rowtype; begin
  if auth.uid() is null then raise exception 'auth_required'; end if;
  select * into v_order from public.orders where id=p_order_id and user_id=auth.uid() for update;
  if not found then raise exception 'order_not_found'; end if;
  if v_order.status<>'pending' then raise exception 'invalid_transition'; end if;
  perform public._lvc_release_stock(p_order_id);
  update public.orders set status='cancelled',updated_at=now() where id=p_order_id;
  return public._lvc_order_json(p_order_id);
end $$;

create or replace function public.admin_save_product(p_product_id uuid,p_payload jsonb,p_variants jsonb,p_image_paths text[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare
  v_cat uuid; v_price numeric; v_sale numeric; v_stock bigint; v_active boolean;
  v_line jsonb; v_vid uuid; v_ids uuid[] := '{}'::uuid[]; v_path text; v_ordinal integer := 0;
  v_reserved bigint; v_sum numeric; v_product_exists boolean;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_product_id is null or pg_catalog.jsonb_typeof(p_payload) is distinct from 'object'
    or pg_catalog.jsonb_typeof(p_variants) is distinct from 'array' then raise exception 'invalid_input'; end if;
  if pg_catalog.jsonb_array_length(p_variants)>100 or coalesce(cardinality(p_image_paths),0)>12
    then raise exception 'invalid_input'; end if;
  if exists(select 1 from pg_catalog.jsonb_object_keys(p_payload) k where k not in
    ('category_id','name_ar','name_en','description_ar','description_en','price','sale_price','currency','sku','stock_quantity','is_active')) then raise exception 'invalid_input'; end if;
  if coalesce(p_payload->>'category_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    or pg_catalog.jsonb_typeof(p_payload->'name_ar') is distinct from 'string'
    or pg_catalog.jsonb_typeof(p_payload->'name_en') is distinct from 'string'
    or length(btrim(p_payload->>'name_ar')) not between 1 and 200
    or length(btrim(p_payload->>'name_en')) not between 1 and 200
    or length(coalesce(p_payload->>'description_ar',''))>10000
    or length(coalesce(p_payload->>'description_en',''))>10000
    or length(coalesce(p_payload->>'sku',''))>100
    or p_payload->>'currency' is distinct from 'USD'
    or pg_catalog.jsonb_typeof(p_payload->'price') is distinct from 'number'
    or coalesce(p_payload->>'price','') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'
    or (p_payload->>'sale_price' is not null and (pg_catalog.jsonb_typeof(p_payload->'sale_price')<>'number'
      or (p_payload->>'sale_price') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'))
    or pg_catalog.jsonb_typeof(p_payload->'stock_quantity') is distinct from 'number'
    or coalesce(p_payload->>'stock_quantity','') !~ '^[0-9]{1,10}$'
    or pg_catalog.jsonb_typeof(p_payload->'is_active') is distinct from 'boolean'
    then raise exception 'invalid_input'; end if;
  v_cat := (p_payload->>'category_id')::uuid; v_price := (p_payload->>'price')::numeric;
  v_sale := (p_payload->>'sale_price')::numeric; v_stock := (p_payload->>'stock_quantity')::bigint;
  v_active := (p_payload->>'is_active')::boolean;
  if v_stock>1000000000 or v_sale>v_price then raise exception 'invalid_input'; end if;
  if not exists(select 1 from public.categories where id=v_cat and is_active) then raise exception 'category_unavailable'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p
      where p is null or length(p)>255 or left(p,length(p_product_id::text)+1)<>p_product_id::text||'/'
      or substring(p from length(p_product_id::text)+2) !~ '^[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'
      or pg_catalog.strpos(p,'..')>0) then raise exception 'invalid_image_path'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p group by p having count(*)>1)
    then raise exception 'invalid_image_path'; end if;
  -- Serialize admin saves before product/variant locks (new cross-product UUID/SKU collisions).
  perform pg_catalog.pg_advisory_xact_lock(17001,1);
  -- Inserting a supplied UUID also serializes concurrent first saves via its PK.
  insert into public.products(id,category_id,name_ar,name_en,price,currency,stock_quantity,is_active)
    values(p_product_id,v_cat,btrim(p_payload->>'name_ar'),btrim(p_payload->>'name_en'),v_price,'USD',0,false)
    on conflict(id) do nothing;
  perform id from public.products where id=p_product_id for update;
  perform id from public.product_variants where product_id=p_product_id order by product_id,id for update;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
    where i.product_id=p_product_id and i.variant_id is null and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_variants) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('id','size','color','sku','stock_quantity','is_active')) or
      (v_line->>'id' is not null and (v_line->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      length(coalesce(v_line->>'size',''))>50 or length(coalesce(v_line->>'color',''))>100 or length(coalesce(v_line->>'sku',''))>100 or
      pg_catalog.jsonb_typeof(v_line->'stock_quantity') is distinct from 'number' or
      coalesce(v_line->>'stock_quantity','') !~ '^[0-9]{1,10}$' or
      pg_catalog.jsonb_typeof(v_line->'is_active') is distinct from 'boolean'
      then raise exception 'invalid_input'; end if;
    v_vid := coalesce((v_line->>'id')::uuid,gen_random_uuid());
    if v_vid=any(v_ids) then raise exception 'duplicate_variants'; end if;
    v_ids := array_append(v_ids,v_vid);
    if exists(select 1 from public.product_variants where id=v_vid and product_id<>p_product_id)
      then raise exception 'variant_unavailable'; end if;
    v_stock := (v_line->>'stock_quantity')::bigint;
    select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
      where i.variant_id=v_vid and o.inventory_managed and not o.stock_released
        and o.status in ('pending','confirmed','processing','shipped');
    if v_stock>1000000000 or v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
    insert into public.product_variants(id,product_id,size,color,sku,stock_quantity,is_active)
      values(v_vid,p_product_id,nullif(btrim(v_line->>'size'),''),nullif(btrim(v_line->>'color'),''),nullif(btrim(v_line->>'sku'),''),v_stock::int,(v_line->>'is_active')::boolean)
      on conflict(id) do update set size=excluded.size,color=excluded.color,sku=excluded.sku,
        stock_quantity=excluded.stock_quantity,is_active=excluded.is_active
      where public.product_variants.product_id=excluded.product_id;
    if not found then raise exception 'variant_unavailable'; end if;
  end loop;
  update public.product_variants set is_active=false where product_id=p_product_id and not (id=any(v_ids));
  -- Include outstanding reservations in the aggregate cap, so cancellation cannot overflow.
  select coalesce(sum(v.stock_quantity),0) into v_sum from public.product_variants v where v.product_id=p_product_id and v.is_active;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i
    join public.product_variants v on v.id=i.variant_id join public.orders o on o.id=i.order_id
    where v.product_id=p_product_id and v.is_active and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_sum+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  update public.products set category_id=v_cat,name_ar=btrim(p_payload->>'name_ar'),name_en=btrim(p_payload->>'name_en'),
    description_ar=nullif(p_payload->>'description_ar',''),description_en=nullif(p_payload->>'description_en',''),
    price=v_price,sale_price=v_sale,currency='USD',sku=nullif(btrim(p_payload->>'sku'),''),
    stock_quantity=(p_payload->>'stock_quantity')::integer,is_active=v_active,updated_at=now() where id=p_product_id;
  perform public._lvc_refresh_stock(p_product_id);
  insert into public.storage_cleanup_queue(path)
    select storage_path from public.product_images where product_id=p_product_id
      and not(storage_path=any(coalesce(p_image_paths,'{}'::text[]))) on conflict(path) do nothing;
  delete from public.product_images where product_id=p_product_id;
  foreach v_path in array coalesce(p_image_paths,'{}'::text[]) loop
    insert into public.product_images(product_id,storage_path,sort_order) values(p_product_id,v_path,v_ordinal);
    v_ordinal := v_ordinal+1;
  end loop;
  -- A reattached path must not be deleted by a pending cleanup retry.
  delete from public.storage_cleanup_queue where path=any(coalesce(p_image_paths,'{}'::text[]));
  return p_product_id;
end $$;

create or replace function public.admin_delete_product(p_product_id uuid)
returns text[] language plpgsql security definer set search_path=''
as $$ declare v_paths text[]; begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  perform id from public.products where id=p_product_id for update;
  if not found then raise exception 'product_unavailable'; end if;
  perform id from public.product_variants where product_id=p_product_id order by product_id,id for update;
  if exists(select 1 from public.order_items i join public.orders o on o.id=i.order_id
    where i.product_id=p_product_id and o.status in ('pending','confirmed','processing','shipped')) then
    raise exception 'product_has_unsettled_orders';
  end if;
  select coalesce(array_agg(storage_path order by sort_order,id),'{}'::text[]) into v_paths
    from public.product_images where product_id=p_product_id;
  insert into public.storage_cleanup_queue(path) select pg_catalog.unnest(v_paths) on conflict(path) do nothing;
  delete from public.products where id=p_product_id;
  return v_paths;
end $$;

-- Remove ORIGINAL permissive policies explicitly, then any stale policy on owned tables.
drop policy if exists "profiles self or admin read" on public.profiles;
drop policy if exists "profiles self update" on public.profiles;
drop policy if exists "profiles admin update" on public.profiles;
drop policy if exists "categories public read" on public.categories;
drop policy if exists "categories admin all" on public.categories;
drop policy if exists "rates public read" on public.exchange_rates;
drop policy if exists "rates admin all" on public.exchange_rates;
drop policy if exists "products public read" on public.products;
drop policy if exists "products admin all" on public.products;
drop policy if exists "images public read" on public.product_images;
drop policy if exists "images admin all" on public.product_images;
drop policy if exists "variants public read" on public.product_variants;
drop policy if exists "variants admin all" on public.product_variants;
drop policy if exists "favorites own" on public.favorites;
drop policy if exists "orders own or admin read" on public.orders;
drop policy if exists "orders own create" on public.orders;
drop policy if exists "orders admin update" on public.orders;
drop policy if exists "order items own/admin read" on public.order_items;
drop policy if exists "order items own create" on public.order_items;
drop policy if exists "order items admin manage" on public.order_items;
do $$ declare v record; v_table text; v_col record; begin
  for v in select schemaname,tablename,policyname from pg_catalog.pg_policies
    where schemaname='public' and tablename=any(array['profiles','categories','exchange_rates','products','product_images','product_variants','favorites','orders','order_items','store_settings','storage_cleanup_queue']) loop
    execute format('drop policy %I on %I.%I',v.policyname,v.schemaname,v.tablename);
  end loop;
  foreach v_table in array array['profiles','categories','exchange_rates','products','product_images','product_variants','favorites','orders','order_items','store_settings','storage_cleanup_queue'] loop
    execute format('alter table public.%I enable row level security',v_table);
    execute format('revoke all privileges on table public.%I from public,anon,authenticated',v_table);
    -- Table REVOKE does not remove independently granted column privileges.
    for v_col in select a.attname from pg_catalog.pg_attribute a where a.attrelid=pg_catalog.to_regclass('public.'||v_table) and a.attnum>0 and not a.attisdropped loop
      execute format('revoke select (%I),insert (%I),update (%I),references (%I) on public.%I from public,anon,authenticated',v_col.attname,v_col.attname,v_col.attname,v_col.attname,v_table);
    end loop;
  end loop;
end $$;

create policy lvc_profiles_read on public.profiles for select to authenticated
  using(id=(select auth.uid()) or (select public.is_admin()));
create policy lvc_profiles_self_update on public.profiles for update to authenticated
  using(id=(select auth.uid()) and role='customer') with check(id=(select auth.uid()) and role='customer');
create policy lvc_profiles_admin_update on public.profiles for update to authenticated
  using((select public.is_admin())) with check((select public.is_admin()));
create policy lvc_categories_read on public.categories for select to anon,authenticated
  using(is_active or (select public.is_admin()));
create policy lvc_categories_admin on public.categories for all to authenticated
  using((select public.is_admin())) with check((select public.is_admin()));
create policy lvc_rates_read on public.exchange_rates for select to anon,authenticated
  using(is_active or (select public.is_admin()));
create policy lvc_rates_admin on public.exchange_rates for all to authenticated
  using((select public.is_admin())) with check((select public.is_admin()));
create policy lvc_products_read on public.products for select to anon,authenticated
  using((select public.is_admin()) or (is_active and exists(select 1 from public.categories c where c.id=category_id and c.is_active)));
create policy lvc_images_read on public.product_images for select to anon,authenticated
  using((select public.is_admin()) or exists(select 1 from public.products p join public.categories c on c.id=p.category_id where p.id=product_id and p.is_active and c.is_active));
create policy lvc_variants_read on public.product_variants for select to anon,authenticated
  using((select public.is_admin()) or (is_active and exists(select 1 from public.products p join public.categories c on c.id=p.category_id where p.id=product_id and p.is_active and c.is_active)));
create policy lvc_favorites_read on public.favorites for select to authenticated using(user_id=(select auth.uid()));
create policy lvc_favorites_insert on public.favorites for insert to authenticated
  with check(user_id=(select auth.uid()) and exists(select 1 from public.products p join public.categories c on c.id=p.category_id where p.id=product_id and p.is_active and c.is_active));
create policy lvc_favorites_delete on public.favorites for delete to authenticated using(user_id=(select auth.uid()));
create policy lvc_orders_read on public.orders for select to authenticated using(user_id=(select auth.uid()) or (select public.is_admin()));
create policy lvc_order_items_read on public.order_items for select to authenticated
  using(exists(select 1 from public.orders o where o.id=order_id and (o.user_id=(select auth.uid()) or (select public.is_admin()))));
create policy lvc_settings_read on public.store_settings for select to authenticated using((select auth.uid()) is not null);
create policy lvc_settings_admin_update on public.store_settings for update to authenticated
  using((select public.is_admin())) with check((select public.is_admin()));
create policy lvc_cleanup_admin_read on public.storage_cleanup_queue for select to authenticated using((select public.is_admin()));
create policy lvc_cleanup_admin_delete on public.storage_cleanup_queue for delete to authenticated using((select public.is_admin()));

grant usage on schema public to anon,authenticated;
grant select on public.categories,public.exchange_rates,public.products,public.product_images,public.product_variants to anon,authenticated;
grant select,update on public.profiles to authenticated;
grant insert,update,delete on public.categories,public.exchange_rates to authenticated;
-- Favorites use INSERT/DELETE rather than upsert; UPDATE is deliberately not granted.
grant select,insert,delete on public.favorites to authenticated;
grant select on public.orders,public.order_items to authenticated;
grant select,update on public.store_settings to authenticated;
grant select,delete on public.storage_cleanup_queue to authenticated;

-- Public photos are intentionally public even when their product is archived.
-- SQL metadata visibility is stricter; deleting referenced files is forbidden.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
  values('product-images','product-images',true,5242880,array['image/jpeg','image/png','image/webp'])
  on conflict(id) do update set public=true,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists "public product image read" on storage.objects;
drop policy if exists "admin image insert" on storage.objects;
drop policy if exists "admin image update" on storage.objects;
drop policy if exists "admin image delete" on storage.objects;
drop policy if exists lvc_storage_read on storage.objects;
drop policy if exists lvc_storage_insert on storage.objects;
drop policy if exists lvc_storage_update on storage.objects;
drop policy if exists lvc_storage_delete on storage.objects;
create policy lvc_storage_read on storage.objects for select to anon,authenticated using(bucket_id='product-images');
create policy lvc_storage_insert on storage.objects for insert to authenticated
  with check(bucket_id='product-images' and (select public.is_admin()) and length(name)<=255
    and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'
    and pg_catalog.strpos(name,'..')=0);
create policy lvc_storage_update on storage.objects for update to authenticated
  using(bucket_id='product-images' and (select public.is_admin()) and not exists(select 1 from public.product_images i where i.storage_path=name))
  with check(bucket_id='product-images' and (select public.is_admin()) and length(name)<=255
    and name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'
    and pg_catalog.strpos(name,'..')=0 and not exists(select 1 from public.product_images i where i.storage_path=name));
create policy lvc_storage_delete on storage.objects for delete to authenticated
  using(bucket_id='product-images' and (select public.is_admin()) and not exists(select 1 from public.product_images i where i.storage_path=name));

-- Functions are owned by a trusted role, with an empty search_path and explicit refs.
-- Revoke old client-specific grants as well as PostgreSQL's implicit PUBLIC EXECUTE.
do $$ declare v record; begin
  for v in select p.oid::regprocedure as sig from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=any(array['handle_new_user','is_admin','_lvc_order_json','_lvc_refresh_stock','_lvc_release_stock','search_products','place_order','admin_transition_order','cancel_order','admin_save_product','admin_delete_product']) loop
    execute format('alter function %s owner to postgres',v.sig);
    execute format('revoke all privileges on function %s from public,anon,authenticated',v.sig);
  end loop;
end $$;
alter default privileges for role postgres in schema public revoke execute on functions from public;
grant execute on function public.is_admin() to anon,authenticated;
grant execute on function public.search_products(text,uuid,integer,integer) to anon,authenticated;
grant execute on function public.place_order(uuid,jsonb,text,text,text,text,text) to authenticated;
grant execute on function public.admin_transition_order(uuid,text) to authenticated;
grant execute on function public.cancel_order(uuid) to authenticated;
grant execute on function public.admin_save_product(uuid,jsonb,jsonb,text[]) to authenticated;
grant execute on function public.admin_delete_product(uuid) to authenticated;

comment on column public.exchange_rates.is_verified is 'Non-USD checkout requires manual verification and a timestamp within the last 24 hours; seed quotes are examples only.';
comment on column public.orders.inventory_managed is 'False on legacy client-created orders: do not invent a historical stock deduction on cancellation.';
comment on table public.store_settings is 'One row (id=true); delivery fee in USD, converted by place_order. Auth read, admin update only.';
comment on table public.storage_cleanup_queue is 'Admin retries Storage.remove(path), then deletes queue row only on successful removal.';
commit;
-- Market analytics for Store Tarmanini.
-- Apply after 202611290001_harden_shop.sql in the Supabase SQL Editor.
-- Stores product-level events only; no customer contact data or actor IDs are exposed.
begin;

create table if not exists public.product_activity (
  id bigint generated by default as identity primary key,
  product_id uuid references public.products(id) on delete set null,
  event_type text not null check (event_type in ('view','favorite_added','favorite_removed','cart_added')),
  quantity integer not null default 1 check (quantity between 1 and 1000),
  product_name_ar text not null,
  product_name_en text not null,
  created_at timestamptz not null default now()
);
create index if not exists product_activity_created_idx
  on public.product_activity(created_at desc, id desc);
create index if not exists product_activity_product_event_idx
  on public.product_activity(product_id, event_type, created_at desc);

alter table public.product_activity owner to postgres;
alter table public.product_activity enable row level security;
revoke all privileges on table public.product_activity from public, anon, authenticated;
do $$ declare v_col record; begin
  for v_col in
    select a.attname from pg_catalog.pg_attribute a
    where a.attrelid='public.product_activity'::regclass and a.attnum>0 and not a.attisdropped
  loop
    execute format(
      'revoke select (%1$I),insert (%1$I),update (%1$I),references (%1$I) on public.product_activity from public,anon,authenticated',
      v_col.attname
    );
  end loop;
end $$;

create or replace function public._lvc_capture_favorite_activity()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v_product_id uuid;
  v_user_id uuid;
  v_event text;
  v_name_ar text;
  v_name_en text;
begin
  if tg_op='INSERT' then
    v_product_id := new.product_id;
    v_user_id := new.user_id;
    v_event := 'favorite_added';
  else
    v_product_id := old.product_id;
    v_user_id := old.user_id;
    v_event := 'favorite_removed';
  end if;
  -- Ignore service/admin cascades and record only the signed-in owner's action.
  if auth.uid() is distinct from v_user_id then
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  select p.name_ar,p.name_en into v_name_ar,v_name_en
    from public.products p where p.id=v_product_id;
  if not found then
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  insert into public.product_activity(product_id,event_type,quantity,product_name_ar,product_name_en)
    values(v_product_id,v_event,1,v_name_ar,v_name_en);
  if tg_op='DELETE' then return old; else return new; end if;
end $$;
alter function public._lvc_capture_favorite_activity() owner to postgres;
revoke all privileges on function public._lvc_capture_favorite_activity() from public,anon,authenticated;
drop trigger if exists lvc_capture_favorite_activity on public.favorites;
create trigger lvc_capture_favorite_activity
after insert or delete on public.favorites
for each row execute function public._lvc_capture_favorite_activity();

create or replace function public.track_product_activity(
  p_product_id uuid,
  p_event_type text,
  p_quantity integer default 1
)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v_name_ar text; v_name_en text;
begin
  if auth.uid() is null then raise exception 'auth_required'; end if;
  if p_product_id is null or p_event_type is null or p_event_type not in ('view','cart_added')
     or p_quantity is null or p_quantity not between 1 and 1000 then
    raise exception 'invalid_input';
  end if;
  select p.name_ar,p.name_en into v_name_ar,v_name_en
    from public.products p join public.categories c on c.id=p.category_id
    where p.id=p_product_id and p.is_active and c.is_active;
  if not found then raise exception 'product_unavailable'; end if;
  insert into public.product_activity(product_id,event_type,quantity,product_name_ar,product_name_en)
    values(p_product_id,p_event_type,p_quantity,v_name_ar,v_name_en);
  return true;
end $$;
alter function public.track_product_activity(uuid,text,integer) owner to postgres;
revoke all privileges on function public.track_product_activity(uuid,text,integer) from public,anon,authenticated;
grant execute on function public.track_product_activity(uuid,text,integer) to authenticated;

create or replace function public._lvc_market_product_stats(p_since timestamptz)
returns table(
  product_id uuid,
  name_ar text,
  name_en text,
  is_active boolean,
  views bigint,
  likes bigint,
  active_favorites bigint,
  cart_adds bigint,
  order_count bigint,
  order_units bigint
)
language sql stable security definer set search_path=''
as $$
  with activity as (
    select a.product_id,
      count(*) filter (where a.event_type='view') as views,
      count(*) filter (where a.event_type='favorite_added') as likes,
      coalesce(sum(a.quantity) filter (where a.event_type='cart_added'),0) as cart_adds
    from public.product_activity a
    where a.product_id is not null and (p_since is null or a.created_at>=p_since)
    group by a.product_id
  ), ordered as (
    select i.product_id,count(distinct o.id) as order_count,
      coalesce(sum(i.quantity),0) as order_units
    from public.orders o join public.order_items i on i.order_id=o.id
    where i.product_id is not null and (p_since is null or o.created_at>=p_since)
    group by i.product_id
  ), favorites_now as (
    select f.product_id,count(*) as active_favorites
    from public.favorites f group by f.product_id
  )
  select p.id,p.name_ar,p.name_en,p.is_active,
    coalesce(a.views,0)::bigint,coalesce(a.likes,0)::bigint,
    coalesce(f.active_favorites,0)::bigint,coalesce(a.cart_adds,0)::bigint,
    coalesce(o.order_count,0)::bigint,coalesce(o.order_units,0)::bigint
  from public.products p
  left join activity a on a.product_id=p.id
  left join ordered o on o.product_id=p.id
  left join favorites_now f on f.product_id=p.id;
$$;
alter function public._lvc_market_product_stats(timestamptz) owner to postgres;
revoke all privileges on function public._lvc_market_product_stats(timestamptz) from public,anon,authenticated;

create or replace function public.admin_market_insights(
  p_days integer default 30,
  p_activity_offset integer default 0,
  p_activity_limit integer default 40
)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare
  v_since timestamptz;
  v_summary jsonb;
  v_top_viewed jsonb;
  v_top_demand jsonb;
  v_activity jsonb;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_days is null or p_activity_offset is null or p_activity_limit is null
     or p_days not in (0,7,30,90,365) or p_activity_offset<0 or p_activity_offset>1000000
     or p_activity_limit<1 or p_activity_limit>50 then
    raise exception 'invalid_input';
  end if;
  v_since := case when p_days=0 then null else now()-make_interval(days=>p_days) end;

  select jsonb_build_object(
    'views',count(*) filter (where a.event_type='view'),
    'likes',count(*) filter (where a.event_type='favorite_added'),
    'unlikes',count(*) filter (where a.event_type='favorite_removed'),
    'cart_adds',coalesce(sum(a.quantity) filter (where a.event_type='cart_added'),0)
  ) into v_summary
  from public.product_activity a
  where v_since is null or a.created_at>=v_since;
  v_summary := v_summary || jsonb_build_object(
    'active_favorites',(select count(*) from public.favorites),
    'orders',(select count(*) from public.orders o where v_since is null or o.created_at>=v_since),
    'pending_orders',(select count(*) from public.orders o where o.status='pending' and (v_since is null or o.created_at>=v_since)),
    'order_units',(select coalesce(sum(i.quantity),0) from public.orders o join public.order_items i on i.order_id=o.id where v_since is null or o.created_at>=v_since)
  );

  select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) into v_top_viewed
  from (
    select * from public._lvc_market_product_stats(v_since)
    where views>0
    order by views desc,order_units desc,likes desc
    limit 8
  ) t;
  select coalesce(jsonb_agg(to_jsonb(t)),'[]'::jsonb) into v_top_demand
  from (
    select * from public._lvc_market_product_stats(v_since)
    where order_units>0 or cart_adds>0 or likes>0 or active_favorites>0
    order by order_units desc,order_count desc,cart_adds desc,likes desc,views desc
    limit 8
  ) t;

  with feed as (
    select a.id::text as event_id,a.product_id,a.event_type,a.quantity,
      null::uuid as order_id,a.product_name_ar,a.product_name_en,a.created_at
    from public.product_activity a
    where v_since is null or a.created_at>=v_since
    union all
    select i.id::text as event_id,i.product_id,'order_placed'::text as event_type,
      i.quantity,o.id as order_id,i.product_name_ar,i.product_name_en,o.created_at
    from public.orders o join public.order_items i on i.order_id=o.id
    where v_since is null or o.created_at>=v_since
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'event_id',f.event_id,'product_id',f.product_id,'event_type',f.event_type,
      'quantity',f.quantity,'order_id',f.order_id,'product_name_ar',f.product_name_ar,
      'product_name_en',f.product_name_en,'created_at',f.created_at
    ) order by f.created_at desc,f.event_id desc),'[]'::jsonb)
    into v_activity
  from (
    select * from feed
    order by created_at desc,event_id desc
    offset p_activity_offset limit p_activity_limit
  ) f;

  return jsonb_build_object(
    'period_days',p_days,
    'summary',v_summary,
    'top_viewed',v_top_viewed,
    'top_demand',v_top_demand,
    'activity',v_activity,
    'has_more',jsonb_array_length(v_activity)=p_activity_limit
  );
end $$;
alter function public.admin_market_insights(integer,integer,integer) owner to postgres;
revoke all privileges on function public.admin_market_insights(integer,integer,integer) from public,anon,authenticated;
grant execute on function public.admin_market_insights(integer,integer,integer) to authenticated;

comment on table public.product_activity is 'Product-level views, favorite changes and cart additions. No customer contact details or actor identifiers; client access only through tightly scoped RPCs.';
comment on function public.admin_market_insights(integer,integer,integer) is 'Admin-only, privacy-minimized market metrics and a paginated recent product/order activity feed.';

commit;

-- Daily USD/SYP rate controls are included for fresh standalone installs.
-- LVC TARMANI: USD/SYP-only currency support with administrator-entered daily SYP rates.
-- Apply after 202612010001_market_analytics.sql on an existing database.
-- Preserves historic orders and product prices; unsupported legacy products are archived for review.
begin;

alter table public.exchange_rates
  add column if not exists rate_date date;
update public.exchange_rates
set rate_date = (updated_at at time zone 'Asia/Damascus')::date
where rate_date is null;
alter table public.exchange_rates alter column rate_date
  set default ((now() at time zone 'Asia/Damascus')::date);
alter table public.exchange_rates alter column rate_date set not null;

-- Keep legacy quote rows for historical foreign keys, but remove unsupported rates from the store.
update public.exchange_rates
set is_active = false, is_verified = false
where currency_code not in ('USD','SYP');
update public.exchange_rates
set rate_from_usd = 1, is_active = true, is_verified = true,
    rate_date = (now() at time zone 'Asia/Damascus')::date
where currency_code = 'USD';
insert into public.exchange_rates
  (currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol,is_active,is_verified,rate_date)
values ('SYP','ليرة سورية','Syrian Pound',1,'ل.س',true,false,
        (now() at time zone 'Asia/Damascus')::date)
on conflict (currency_code) do nothing;
update public.exchange_rates set is_active = true where currency_code = 'SYP';

-- Existing product prices and historical orders are not re-denominated.
-- Hide products priced in retired currencies until the administrator reviews and reprices them.
update public.products
set is_active = false, updated_at = now()
where currency not in ('USD','SYP') and is_active;
do $$ begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.products'::regclass
      and conname = 'products_supported_currency'
  ) then
    alter table public.products add constraint products_supported_currency
      check (currency in ('USD','SYP')) not valid;
  end if;
end $$;

-- Preferences are not financial records: reset only unsupported saved preferences to USD.
update public.profiles
set preferred_currency = 'USD'
where upper(btrim(preferred_currency)) not in ('USD','SYP');
do $$ begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_supported_currency'
  ) then
    alter table public.profiles add constraint profiles_supported_currency
      check (preferred_currency in ('USD','SYP')) not valid;
  end if;
end $$;

create table if not exists public.exchange_rate_history (
  currency_code text not null default 'SYP' check (currency_code = 'SYP'),
  rate_date date not null,
  rate_from_usd numeric(18,8) not null check (rate_from_usd > 0),
  recorded_by uuid references public.profiles(id) on delete set null,
  recorded_at timestamptz not null default now(),
  primary key (currency_code, rate_date)
);
alter table public.exchange_rate_history owner to postgres;
alter table public.exchange_rate_history enable row level security;
revoke all privileges on table public.exchange_rate_history from public,anon,authenticated;
grant select on public.exchange_rate_history to authenticated;
drop policy if exists lvc_exchange_rate_history_admin_read on public.exchange_rate_history;
create policy lvc_exchange_rate_history_admin_read
  on public.exchange_rate_history for select to authenticated
  using ((select public.is_admin()));

-- Do not trust a legacy SYP quote until it is represented in the admin-entered daily history.
update public.exchange_rates r
set is_verified = false
where r.currency_code = 'SYP'
  and not exists (
    select 1 from public.exchange_rate_history h
    where h.currency_code = 'SYP'
      and h.rate_date = r.rate_date
      and h.rate_from_usd = r.rate_from_usd
      and h.rate_date <= (now() at time zone 'Asia/Damascus')::date
  );

-- The only client write path records a dated history row and updates the active quote atomically.
create or replace function public.set_daily_syp_rate(p_rate_from_usd numeric,p_rate_date date)
returns void language plpgsql security definer set search_path=''
as $$
declare
  v_today date := (now() at time zone 'Asia/Damascus')::date;
  v_live_rate numeric(18,8);
  v_live_date date;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_rate_from_usd is null or p_rate_from_usd <= 0
     or p_rate_from_usd > 9999999999.99
     or p_rate_date is null or p_rate_date > v_today then
    raise exception 'invalid_input';
  end if;

  insert into public.exchange_rate_history
    (currency_code,rate_date,rate_from_usd,recorded_by,recorded_at)
  values ('SYP',p_rate_date,round(p_rate_from_usd,8),auth.uid(),now())
  on conflict (currency_code,rate_date) do update
    set rate_from_usd = excluded.rate_from_usd,
        recorded_by = excluded.recorded_by,
        recorded_at = excluded.recorded_at;

  select h.rate_from_usd,h.rate_date into v_live_rate,v_live_date
  from public.exchange_rate_history h
  where h.currency_code = 'SYP' and h.rate_date <= v_today
  order by h.rate_date desc limit 1;
  if v_live_rate is null then raise exception 'currency_unavailable'; end if;

  update public.exchange_rates
  set rate_from_usd = v_live_rate,
      rate_date = v_live_date,
      is_active = true,
      is_verified = true,
      updated_at = now()
  where currency_code = 'SYP';
  if not found then
    insert into public.exchange_rates
      (currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol,
       is_active,is_verified,updated_at,rate_date)
    values ('SYP','ليرة سورية','Syrian Pound',v_live_rate,'ل.س',true,true,now(),v_live_date);
  end if;
end $$;
alter function public.set_daily_syp_rate(numeric,date) owner to postgres;
revoke all privileges on function public.set_daily_syp_rate(numeric,date) from public,anon,authenticated;
grant execute on function public.set_daily_syp_rate(numeric,date) to authenticated;

-- Keep quote writes on the audited RPC only. RLS protects reads; the table is not directly writable by clients.
drop policy if exists lvc_rates_admin on public.exchange_rates;
revoke insert,update,delete on public.exchange_rates from public,anon,authenticated;

-- Runs inside place_order's transaction before insertion. It also validates SYP source-price products.
create or replace function public._lvc_require_supported_order_currency()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v_today date := (now() at time zone 'Asia/Damascus')::date;
  v_needs_syp boolean := false;
  v_source_currency text;
  v_rate_active boolean;
  v_rate_verified boolean;
  v_rate_amount numeric;
  v_rate_updated_at timestamptz;
  v_rate_date date;
begin
  if new.currency not in ('USD','SYP') then raise exception 'currency_unavailable'; end if;
  v_needs_syp := new.currency = 'SYP';

  if new.request_payload is not null
     and pg_catalog.jsonb_typeof(new.request_payload->'items') = 'array' then
    for v_source_currency in
      select distinct p.currency
      from pg_catalog.jsonb_array_elements(new.request_payload->'items') as items(item)
      join public.products p on p.id = (items.item->>'product_id')::uuid
    loop
      if v_source_currency not in ('USD','SYP') then
        raise exception 'currency_unavailable';
      end if;
      if v_source_currency = 'SYP' then v_needs_syp := true; end if;
    end loop;
  end if;

  if v_needs_syp then
    select r.is_active,r.is_verified,r.rate_from_usd,r.updated_at,r.rate_date
      into v_rate_active,v_rate_verified,v_rate_amount,v_rate_updated_at,v_rate_date
    from public.exchange_rates r
    where r.currency_code = 'SYP'
    for share;
    if not found or v_rate_active is distinct from true
       or v_rate_verified is distinct from true or v_rate_amount is null
       or v_rate_amount <= 0 or v_rate_date is distinct from v_today
       or v_rate_updated_at is null
       or v_rate_updated_at < now() - interval '24 hours'
       or v_rate_updated_at > now() then
      raise exception 'currency_unavailable';
    end if;
  end if;
  return new;
end $$;
alter function public._lvc_require_supported_order_currency() owner to postgres;
revoke all privileges on function public._lvc_require_supported_order_currency() from public,anon,authenticated;
drop trigger if exists lvc_supported_order_currency on public.orders;
create trigger lvc_supported_order_currency
  before insert on public.orders
  for each row execute function public._lvc_require_supported_order_currency();

comment on column public.exchange_rates.rate_date is 'Market-effective date in Asia/Damascus; SYP checkout requires today’s verified rate.';
comment on table public.exchange_rate_history is 'Admin-entered daily SYP rate history; edits replace only that date and never rewrite historic orders.';
comment on function public.set_daily_syp_rate(numeric,date) is 'Admin-only atomic RPC that records a dated SYP quote and refreshes the current quote.';

commit;


-- Privacy-scoped public product collections for fresh installations.
begin;

create or replace function public.store_collection_product_ids(
  p_collection text,
  p_query text default '',
  p_offset integer default 0,
  p_limit integer default 20
)
returns setof uuid
language plpgsql stable security definer set search_path=''
as $$
declare
  v_query text := pg_catalog.lower(pg_catalog.btrim(coalesce(p_query,'')));
begin
  if p_collection is null or p_collection not in ('deals','trending')
     or p_query is not null and pg_catalog.char_length(pg_catalog.btrim(p_query))>100
     or p_offset is null or p_offset<0 or p_offset>1000000
     or p_limit is null or p_limit<1 or p_limit>100 then
    raise exception 'invalid_input';
  end if;

  if p_collection='deals' then
    return query
    select p.id
    from public.products p
    join public.categories c on c.id=p.category_id
    where p.is_active and c.is_active
      and p.sale_price is not null and p.sale_price<p.price
      and (
        v_query=''
        or pg_catalog.strpos(pg_catalog.lower(p.name_ar),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(p.name_en),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_ar,'')),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_en,'')),v_query)>0
      )
    order by (p.price-p.sale_price)/nullif(p.price,0) desc,
      p.created_at desc,p.id
    offset p_offset limit p_limit;
  else
    return query
    with activity_score as (
      select a.product_id,
        sum(case a.event_type
          when 'view' then 1
          when 'favorite_added' then 3
          when 'cart_added' then 5*a.quantity
          else 0
        end)::bigint as score,
        max(a.created_at) as last_activity
      from public.product_activity a
      where a.product_id is not null
        and a.created_at>=pg_catalog.now()-pg_catalog.make_interval(days=>30)
        and a.event_type in ('view','favorite_added','cart_added')
      group by a.product_id
    )
    select p.id
    from activity_score a
    join public.products p on p.id=a.product_id
    join public.categories c on c.id=p.category_id
    where p.is_active and c.is_active and a.score>0
      and (
        v_query=''
        or pg_catalog.strpos(pg_catalog.lower(p.name_ar),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(p.name_en),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_ar,'')),v_query)>0
        or pg_catalog.strpos(pg_catalog.lower(coalesce(p.description_en,'')),v_query)>0
      )
    order by a.score desc,a.last_activity desc,p.created_at desc,p.id
    offset p_offset limit p_limit;
  end if;
  return;
end $$;

alter function public.store_collection_product_ids(text,text,integer,integer) owner to postgres;
revoke all privileges on function public.store_collection_product_ids(text,text,integer,integer) from public,anon,authenticated;
grant execute on function public.store_collection_product_ids(text,text,integer,integer) to anon,authenticated;
comment on function public.store_collection_product_ids(text,text,integer,integer) is
  'Returns only active product UUIDs for genuine deals or 30-day weighted product trends; never exposes raw activity rows, scores, or customer identifiers.';

commit;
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

-- Standalone schema includes the idempotent About-page management extension.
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
-- Admin-managed demo catalog for Store Tarmanini.
-- Apply after 202612050001_about_page_management.sql.
-- Demo items are visibly marked and cannot be used to place real orders.
begin;

alter table public.products
  add column if not exists is_demo boolean not null default false;

comment on column public.products.is_demo is
  'True only for clearly labeled sample catalog products. Demo products cannot be ordered and can be bulk-deleted by an administrator.';

create or replace function public.admin_seed_demo_data()
returns integer language plpgsql security definer set search_path=''
as $$
declare
  v_count integer;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;

  perform pg_catalog.pg_advisory_xact_lock(17002,1);
  select count(*)::integer into v_count from public.products where is_demo;
  if v_count > 0 then return v_count; end if;

  insert into public.products(
    id,category_id,name_ar,name_en,description_ar,description_en,
    price,sale_price,currency,sku,stock_quantity,is_active,is_demo
  )
  select gen_random_uuid(),c.id,d.name_ar,d.name_en,d.description_ar,d.description_en,
    d.price,d.sale_price,'USD',null,d.stock_quantity,true,true
  from (values
    ('men','قميص قطني تجريبي','Demo Cotton Shirt','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',24.99::numeric,19.99::numeric,25),
    ('men','بنطال كلاسيكي تجريبي','Demo Classic Trousers','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',34.50::numeric,null::numeric,18),
    ('women','فستان صيفي تجريبي','Demo Summer Dress','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',39.99::numeric,29.99::numeric,12),
    ('women','سترة ناعمة تجريبية','Demo Soft Cardigan','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',32.00::numeric,null::numeric,15),
    ('kids','كنزة أطفال تجريبية','Demo Kids Hoodie','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',18.50::numeric,14.99::numeric,20),
    ('kids','بيجاما أطفال تجريبية','Demo Kids Pajamas','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',16.99::numeric,null::numeric,16)
  ) as d(slug,name_ar,name_en,description_ar,description_en,price,sale_price,stock_quantity)
  join public.categories c on c.slug=d.slug and c.is_active;

  get diagnostics v_count = row_count;
  if v_count <> 6 then raise exception 'demo_categories_unavailable'; end if;
  return v_count;
end $$;
alter function public.admin_seed_demo_data() owner to postgres;
revoke all privileges on function public.admin_seed_demo_data() from public,anon,authenticated;
grant execute on function public.admin_seed_demo_data() to authenticated;

create or replace function public.admin_delete_demo_data()
returns integer language plpgsql security definer set search_path=''
as $$
declare
  v_count integer;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;

  if exists (
    select 1
    from public.order_items i
    join public.orders o on o.id=i.order_id
    join public.products p on p.id=i.product_id
    where p.is_demo and o.status in ('pending','confirmed','processing','shipped')
  ) then
    raise exception 'demo_products_have_unsettled_orders';
  end if;

  delete from public.products where is_demo;
  get diagnostics v_count = row_count;
  return v_count;
end $$;
alter function public.admin_delete_demo_data() owner to postgres;
revoke all privileges on function public.admin_delete_demo_data() from public,anon,authenticated;
grant execute on function public.admin_delete_demo_data() to authenticated;

create or replace function public._lvc_reject_demo_order_item()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if new.product_id is not null and exists (
    select 1 from public.products p where p.id=new.product_id and p.is_demo
  ) then
    raise exception 'demo_product_unavailable';
  end if;
  return new;
end $$;
alter function public._lvc_reject_demo_order_item() owner to postgres;
revoke all privileges on function public._lvc_reject_demo_order_item() from public,anon,authenticated;
drop trigger if exists lvc_reject_demo_order_item on public.order_items;
create trigger lvc_reject_demo_order_item
before insert or update of product_id on public.order_items
for each row execute function public._lvc_reject_demo_order_item();

notify pgrst, 'reload schema';
commit;

-- Private USD-reference purchase costs and minimal admin product entry.
-- Apply after 202612090001_admin_demo_catalog.sql. Rerunnable; no price/order conversion.
begin;

-- Extend only the category slug CHECK(s), preserving their existing allowed values
-- and any unrelated category constraints. Also handles a renamed legacy CHECK.
do $$ declare v record; begin
  for v in
    select c.conname,pg_catalog.pg_get_expr(c.conbin,c.conrelid) as expression,c.convalidated
    from pg_catalog.pg_constraint c
    join pg_catalog.pg_attribute a on a.attrelid=c.conrelid and a.attname='slug'
    where c.conrelid='public.categories'::regclass and c.contype='c'
      and c.conkey=array[a.attnum]::smallint[]
      and pg_catalog.strpos(pg_catalog.pg_get_expr(c.conbin,c.conrelid),'''general''')=0
  loop
    execute pg_catalog.format('alter table public.categories drop constraint %I',v.conname);
    execute pg_catalog.format('alter table public.categories add constraint %I check ((%s) or slug = ''general'')%s',
      v.conname,v.expression,case when v.convalidated then '' else ' not valid' end);
  end loop;
end $$;
insert into public.categories(slug,name_ar,name_en,is_active,sort_order)
values('general','عام','General',true,4)
on conflict(slug) do update set name_ar=excluded.name_ar,name_en=excluded.name_en;
-- Deliberately never reset is_active or sort_order on conflict: an admin may hide/reorder General.

create table if not exists public.product_costs (
  product_id uuid primary key references public.products(id) on delete cascade,
  cost_price numeric(12,2) check(cost_price is null or (cost_price>=0 and cost_price<=9999999999.99)),
  currency text not null default 'USD' check(currency='USD'),
  updated_at timestamptz not null default now()
);
alter table public.product_costs owner to postgres;
alter table public.product_costs enable row level security;
-- Reruns remove stale policies and independently granted column privileges too.
do $$ declare v record; begin
  for v in select policyname from pg_catalog.pg_policies
    where schemaname='public' and tablename='product_costs' loop
    execute pg_catalog.format('drop policy %I on public.product_costs',v.policyname);
  end loop;
  for v in select attname from pg_catalog.pg_attribute
    where attrelid='public.product_costs'::regclass and attnum>0 and not attisdropped loop
    execute pg_catalog.format('revoke select (%I),insert (%I),update (%I),references (%I) on public.product_costs from public,anon,authenticated',
      v.attname,v.attname,v.attname,v.attname);
  end loop;
end $$;
revoke all privileges on table public.product_costs from public,anon,authenticated;
grant select on table public.product_costs to authenticated;
create policy lvc_product_costs_admin_read on public.product_costs
  for select to authenticated using((select public.is_admin()));
comment on table public.product_costs is 'Private admin-only purchase costs normalized by the client to USD reference. Never joined into public product/search/order RPC results. Writes only through admin_save_product.';
comment on column public.product_costs.cost_price is 'Nullable USD-reference cost. Omission in admin_save_product preserves the current value; explicit JSON null clears it.';

-- Full replacement retains the original advisory/product/variant lock order,
-- outstanding reservation caps, variant archival, and atomic image cleanup.
create or replace function public.admin_save_product(p_product_id uuid,p_payload jsonb,p_variants jsonb,p_image_paths text[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare
  v_cat uuid; v_price numeric; v_sale numeric; v_cost numeric; v_stock bigint; v_active boolean;
  v_name_ar text; v_name_en text; v_product_stock integer;
  v_line jsonb; v_vid uuid; v_ids uuid[] := '{}'::uuid[]; v_path text; v_ordinal integer := 0;
  v_reserved bigint; v_sum numeric;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_product_id is null or pg_catalog.jsonb_typeof(p_payload) is distinct from 'object'
    or pg_catalog.jsonb_typeof(p_variants) is distinct from 'array' then raise exception 'invalid_input'; end if;
  if pg_catalog.jsonb_array_length(p_variants)>100 or coalesce(cardinality(p_image_paths),0)>12
    then raise exception 'invalid_input'; end if;
  if exists(select 1 from pg_catalog.jsonb_object_keys(p_payload) k where k not in
    ('category_id','name_ar','name_en','description_ar','description_en','price','sale_price','currency','sku','stock_quantity','is_active','cost_price')) then raise exception 'invalid_input'; end if;
  -- Optional text fields must still be strings (or null), never JSON objects/arrays.
  if exists(select 1 from pg_catalog.jsonb_each(p_payload) x where x.key in
    ('name_ar','name_en','description_ar','description_en','sku') and pg_catalog.jsonb_typeof(x.value) not in ('string','null'))
    then raise exception 'invalid_input'; end if;
  v_name_ar := nullif(pg_catalog.regexp_replace(p_payload->>'name_ar','^[[:space:]]+|[[:space:]]+$','','g'),'');
  v_name_en := nullif(pg_catalog.regexp_replace(p_payload->>'name_en','^[[:space:]]+|[[:space:]]+$','','g'),'');
  if (v_name_ar is null and v_name_en is null)
    or length(v_name_ar)>200 or length(v_name_en)>200
    or (p_payload->>'category_id' is not null and (p_payload->>'category_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
    or length(coalesce(p_payload->>'description_ar',''))>10000
    or length(coalesce(p_payload->>'description_en',''))>10000
    or length(coalesce(p_payload->>'sku',''))>100
    or (p_payload ? 'currency' and p_payload->>'currency' is distinct from 'USD')
    or pg_catalog.jsonb_typeof(p_payload->'price') is distinct from 'number'
    or coalesce(p_payload->>'price','') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'
    or (p_payload->>'sale_price' is not null and (pg_catalog.jsonb_typeof(p_payload->'sale_price')<>'number'
      or (p_payload->>'sale_price') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'))
    or (p_payload->>'cost_price' is not null and (pg_catalog.jsonb_typeof(p_payload->'cost_price')<>'number'
      or (p_payload->>'cost_price') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'))
    or (p_payload->>'stock_quantity' is not null and (pg_catalog.jsonb_typeof(p_payload->'stock_quantity')<>'number'
      or (p_payload->>'stock_quantity') !~ '^[0-9]{1,10}$'))
    or (p_payload ? 'is_active' and pg_catalog.jsonb_typeof(p_payload->'is_active') is distinct from 'boolean')
    then raise exception 'invalid_input'; end if;
  v_name_ar := coalesce(v_name_ar,v_name_en);
  v_name_en := coalesce(v_name_en,v_name_ar);
  if p_payload->>'category_id' is null then
    select id into v_cat from public.categories where slug='general';
  else
    v_cat := (p_payload->>'category_id')::uuid;
  end if;
  v_price := (p_payload->>'price')::numeric; v_sale := (p_payload->>'sale_price')::numeric;
  v_cost := (p_payload->>'cost_price')::numeric;
  v_stock := coalesce((p_payload->>'stock_quantity')::bigint,0);
  v_active := coalesce((p_payload->>'is_active')::boolean,true);
  if v_stock>1000000000 or v_sale>v_price then raise exception 'invalid_input'; end if;
  v_product_stock := v_stock::integer;
  if not exists(select 1 from public.categories where id=v_cat and is_active) then raise exception 'category_unavailable'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p
      where p is null or length(p)>255 or left(p,length(p_product_id::text)+1)<>p_product_id::text||'/'
      or substring(p from length(p_product_id::text)+2) !~ '^[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'
      or pg_catalog.strpos(p,'..')>0) then raise exception 'invalid_image_path'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p group by p having count(*)>1)
    then raise exception 'invalid_image_path'; end if;
  -- Serialize admin saves before product/variant locks (new cross-product UUID/SKU collisions).
  perform pg_catalog.pg_advisory_xact_lock(17001,1);
  -- Inserting a supplied UUID also serializes concurrent first saves via its PK.
  insert into public.products(id,category_id,name_ar,name_en,price,currency,stock_quantity,is_active)
    values(p_product_id,v_cat,v_name_ar,v_name_en,v_price,'USD',0,false)
    on conflict(id) do nothing;
  perform id from public.products where id=p_product_id for update;
  perform id from public.product_variants where product_id=p_product_id order by product_id,id for update;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
    where i.product_id=p_product_id and i.variant_id is null and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_variants) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('id','size','color','sku','stock_quantity','is_active')) or
      (v_line->>'id' is not null and (v_line->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      length(coalesce(v_line->>'size',''))>50 or length(coalesce(v_line->>'color',''))>100 or length(coalesce(v_line->>'sku',''))>100 or
      pg_catalog.jsonb_typeof(v_line->'stock_quantity') is distinct from 'number' or
      coalesce(v_line->>'stock_quantity','') !~ '^[0-9]{1,10}$' or
      pg_catalog.jsonb_typeof(v_line->'is_active') is distinct from 'boolean'
      then raise exception 'invalid_input'; end if;
    v_vid := coalesce((v_line->>'id')::uuid,gen_random_uuid());
    if v_vid=any(v_ids) then raise exception 'duplicate_variants'; end if;
    v_ids := array_append(v_ids,v_vid);
    if exists(select 1 from public.product_variants where id=v_vid and product_id<>p_product_id)
      then raise exception 'variant_unavailable'; end if;
    v_stock := (v_line->>'stock_quantity')::bigint;
    select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
      where i.variant_id=v_vid and o.inventory_managed and not o.stock_released
        and o.status in ('pending','confirmed','processing','shipped');
    if v_stock>1000000000 or v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
    insert into public.product_variants(id,product_id,size,color,sku,stock_quantity,is_active)
      values(v_vid,p_product_id,nullif(btrim(v_line->>'size'),''),nullif(btrim(v_line->>'color'),''),nullif(btrim(v_line->>'sku'),''),v_stock::int,(v_line->>'is_active')::boolean)
      on conflict(id) do update set size=excluded.size,color=excluded.color,sku=excluded.sku,
        stock_quantity=excluded.stock_quantity,is_active=excluded.is_active
      where public.product_variants.product_id=excluded.product_id;
    if not found then raise exception 'variant_unavailable'; end if;
  end loop;
  update public.product_variants set is_active=false where product_id=p_product_id and not (id=any(v_ids));
  -- Include outstanding reservations in the aggregate cap, so cancellation cannot overflow.
  select coalesce(sum(v.stock_quantity),0) into v_sum from public.product_variants v where v.product_id=p_product_id and v.is_active;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i
    join public.product_variants v on v.id=i.variant_id join public.orders o on o.id=i.order_id
    where v.product_id=p_product_id and v.is_active and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_sum+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  update public.products set category_id=v_cat,name_ar=v_name_ar,name_en=v_name_en,
    description_ar=nullif(p_payload->>'description_ar',''),description_en=nullif(p_payload->>'description_en',''),
    price=v_price,sale_price=v_sale,currency='USD',sku=nullif(btrim(p_payload->>'sku'),''),
    stock_quantity=v_product_stock,is_active=v_active,updated_at=now() where id=p_product_id;
  perform public._lvc_refresh_stock(p_product_id);
  -- The same product lock serializes cost updates with ordinary product saves.
  -- Missing key means preserve; a present JSON null deliberately clears the value.
  if p_payload ? 'cost_price' then
    insert into public.product_costs(product_id,cost_price,currency,updated_at)
      values(p_product_id,v_cost,'USD',now())
      on conflict(product_id) do update set cost_price=excluded.cost_price,currency='USD',updated_at=excluded.updated_at;
  end if;
  insert into public.storage_cleanup_queue(path)
    select storage_path from public.product_images where product_id=p_product_id
      and not(storage_path=any(coalesce(p_image_paths,'{}'::text[]))) on conflict(path) do nothing;
  delete from public.product_images where product_id=p_product_id;
  foreach v_path in array coalesce(p_image_paths,'{}'::text[]) loop
    insert into public.product_images(product_id,storage_path,sort_order) values(p_product_id,v_path,v_ordinal);
    v_ordinal := v_ordinal+1;
  end loop;
  -- A reattached path must not be deleted by a pending cleanup retry.
  delete from public.storage_cleanup_queue where path=any(coalesce(p_image_paths,'{}'::text[]));
  return p_product_id;
end $$;
alter function public.admin_save_product(uuid,jsonb,jsonb,text[]) owner to postgres;
revoke all privileges on function public.admin_save_product(uuid,jsonb,jsonb,text[]) from public,anon,authenticated;
grant execute on function public.admin_save_product(uuid,jsonb,jsonb,text[]) to authenticated;
comment on function public.admin_save_product(uuid,jsonb,jsonb,text[]) is 'Admin-only atomic product/variant/image/private-cost save. At least one name and a USD-reference price are required; missing category defaults to General, stock to zero, active to true. Optional cost_price is USD reference, omitted preserves and null clears.';

notify pgrst, 'reload schema';
commit;
-- Admin-only sold-unit reports, using historical order-item snapshots.
-- Apply after 202612180001_private_product_costs.sql. No financial/status rewrites.
begin;

alter table public.orders add column if not exists delivered_at timestamptz;
alter table public.orders add column if not exists delivery_date_estimated boolean not null default false;

-- Drop only our trigger while backfilling, so reruns are safe as well.
-- The ALTER TABLE lock keeps concurrent order writes outside this transaction.
drop trigger if exists lvc_record_order_delivery on public.orders;
-- Historical approximation, NOT an actual historical delivery event: older orders
-- have no delivery audit timestamp. updated_at (or created_at) is the best available
-- proxy. Keep the estimated flag visible in every affected report; never invent
-- precision or rewrite status, prices, totals, exchange rates, or updated_at.
update public.orders
set delivered_at=coalesce(updated_at,created_at),delivery_date_estimated=true
where status='delivered' and delivered_at is null;
comment on column public.orders.delivered_at is 'First recorded delivery instant. Historical approximation for pre-migration delivered orders: updated_at, falling back to created_at; see delivery_date_estimated. Never inferred from current product/variant data.';
comment on column public.orders.delivery_date_estimated is 'True only for historical delivery-date approximations backfilled from updated_at/created_at. New delivery events are recorded by the server and are not estimated.';

create or replace function public._lvc_record_order_delivery()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if tg_op='INSERT' then
    -- Even privileged inserts cannot supply a fabricated delivery timestamp.
    new.delivered_at := case when new.status='delivered' then pg_catalog.now() else null end;
    new.delivery_date_estimated := false;
  elsif new.status='delivered' and old.status is distinct from 'delivered' and old.delivered_at is null then
    new.delivered_at := pg_catalog.now();
    new.delivery_date_estimated := false;
  else
    -- Preserve the first delivery (including historical estimates) on all other
    -- updates. Also blocks direct date/flag edits and later re-delivery resets.
    new.delivered_at := old.delivered_at;
    new.delivery_date_estimated := old.delivery_date_estimated;
  end if;
  return new;
end $$;
alter function public._lvc_record_order_delivery() owner to postgres;
revoke all privileges on function public._lvc_record_order_delivery() from public,anon,authenticated;
create trigger lvc_record_order_delivery before insert or update on public.orders
for each row execute function public._lvc_record_order_delivery();

create index if not exists orders_delivered_at_idx on public.orders(delivered_at)
where status='delivered';
-- An existing non-partial btree whose first key is order_id already supports
-- this join (including a composite index); avoid building a duplicate index.
do $$ begin
  if not exists (
    select 1 from pg_catalog.pg_index x
    join pg_catalog.pg_class c on c.oid=x.indexrelid
    join pg_catalog.pg_am am on am.oid=c.relam
    join pg_catalog.pg_attribute a on a.attrelid=x.indrelid and a.attname='order_id'
    where x.indrelid='public.order_items'::regclass and x.indisvalid and x.indisready
      and x.indpred is null and x.indexprs is null and x.indkey[0]=a.attnum and am.amname='btree'
  ) then
    create index if not exists order_items_order_id_idx on public.order_items(order_id);
  end if;
end $$;

create or replace function public.admin_sales_report(p_start_date date,p_end_date date)
returns jsonb language plpgsql stable security definer set search_path='' set timezone='UTC' set datestyle='ISO, YMD'
as $$
declare
  v_start timestamptz;
  v_end timestamptz;
  v_report jsonb;
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode='42501'; end if;
  if p_start_date is null or p_end_date is null then
    raise exception 'invalid_date_range' using errcode='22023';
  end if;
  if not pg_catalog.isfinite(p_start_date) or not pg_catalog.isfinite(p_end_date) then
    raise exception 'invalid_date_range' using errcode='22023';
  end if;
  if p_end_date<p_start_date then
    raise exception 'invalid_date_range' using errcode='22023';
  end if;
  if p_end_date-p_start_date>365 then
    raise exception 'invalid_date_range' using errcode='22023';
  end if;
  -- Inclusive local calendar dates, half-open instants; independent of the
  -- caller/session timezone and correct across historical offset changes.
  v_start := p_start_date::timestamp at time zone 'Asia/Damascus';
  v_end := (p_end_date+1)::timestamp at time zone 'Asia/Damascus';

  -- One statement / one MVCC snapshot supplies both rows and totals. There is
  -- deliberately no products or variants join: deletion/renaming must not erase
  -- sold units or replace the names/colors/sizes captured at checkout.
  with lines as materialized (
    select o.id as order_id,o.delivery_date_estimated,i.product_id,
      i.product_name_ar,i.product_name_en,
      nullif(pg_catalog.regexp_replace(i.selected_color,'^[[:space:]]+|[[:space:]]+$','','g'),'') as selected_color,
      nullif(pg_catalog.regexp_replace(i.selected_size,'^[[:space:]]+|[[:space:]]+$','','g'),'') as selected_size,
      i.quantity
    from public.orders o join public.order_items i on i.order_id=o.id
    where o.status='delivered' and o.delivered_at>=v_start and o.delivered_at<v_end
  ), grouped as (
    select product_id,product_name_ar,product_name_en,selected_color,selected_size,
      sum(quantity)::bigint as quantity,count(distinct order_id) as order_count,
      coalesce(sum(quantity) filter(where delivery_date_estimated),0)::bigint as estimated_date_units
    from lines
    group by product_id,product_name_ar,product_name_en,selected_color,selected_size
  )
  select pg_catalog.jsonb_build_object(
    'store_name_ar','متجر ترمانيني',
    'generated_at',pg_catalog.statement_timestamp(),
    'timezone','Asia/Damascus',
    'start_date',p_start_date,'end_date',p_end_date,
    'basis','delivered_at','status','delivered',
    'total_units',(select coalesce(sum(quantity),0)::bigint from lines),
    'total_orders',(select count(distinct order_id) from lines),
    'group_count',(select count(*) from grouped),
    'estimated_date_units',(select coalesce(sum(quantity) filter(where delivery_date_estimated),0)::bigint from lines),
    'rows',coalesce((select pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'product_id',product_id,'product_name_ar',product_name_ar,'product_name_en',product_name_en,
        'selected_color',selected_color,'selected_size',selected_size,
        'quantity',quantity,'order_count',order_count,'estimated_date_units',estimated_date_units
      ) order by quantity desc,product_name_ar collate "C",product_name_en collate "C",
        selected_color collate "C" nulls first,selected_size collate "C" nulls first,product_id nulls first
    ) from grouped),'[]'::jsonb)
  ) into v_report;
  return v_report;
end $$;
alter function public.admin_sales_report(date,date) owner to postgres;
revoke all privileges on function public.admin_sales_report(date,date) from public,anon,authenticated;
grant execute on function public.admin_sales_report(date,date) to authenticated;
comment on function public.admin_sales_report(date,date) is 'Admin-only delivered units by immutable order-item product/name/color/size snapshots. Inclusive Asia/Damascus dates, at most 366 days. JSON integer totals count quantities and distinct participating orders, never line counts; estimated_date_units flags historical date approximations. No costs, prices, or customer PII. Stable row order: quantity DESC, Arabic name, English name, color NULLS FIRST, size NULLS FIRST, product UUID NULLS FIRST (text uses C collation).';

notify pgrst, 'reload schema';
commit;
-- SYP-only pricing and explicit one-time catalog reset.
-- Apply after 202612180002_admin_sales_reports.sql.
-- Historical orders, order_items snapshots, totals and recorded rates are never converted or rewritten.
begin;

-- Serialize catalog/order mutations while the precondition and wipe execute atomically.
lock table public.orders in share row exclusive mode;
lock table public.order_items in share row exclusive mode;
lock table public.products in access exclusive mode;

-- A catalog reset must not silently strand inventory reservations or an in-flight shipment.
do $$
declare v_order uuid; v_product uuid;
begin
  select i.order_id,i.product_id into v_order,v_product
  from public.order_items i join public.orders o on o.id=i.order_id
  where i.product_id is not null and o.status in ('pending','confirmed','processing','shipped')
  order by i.order_id,i.product_id limit 1;
  if found then
    raise exception 'syp_catalog_wipe_blocked: unsettled order % references product %; settle/cancel the order before applying this migration',v_order,v_product;
  end if;
end $$;

-- Explicit catalog wipe: queue every Storage path, then cascade only product-owned data.
-- Order snapshots remain; the order_items.product_id FK is guaranteed ON DELETE SET NULL.
do $$
declare v_col smallint; v_fk record; v_seen integer:=0;
begin
  select attnum into v_col from pg_catalog.pg_attribute
  where attrelid='public.order_items'::regclass and attname='product_id' and not attisdropped;
  for v_fk in
    select conname,confdeltype from pg_catalog.pg_constraint
    where conrelid='public.order_items'::regclass and contype='f'
      and confrelid='public.products'::regclass and conkey=array[v_col]::smallint[]
  loop
    v_seen:=v_seen+1;
    if v_fk.confdeltype<>'n' then
      execute pg_catalog.format('alter table public.order_items drop constraint %I',v_fk.conname);
      execute pg_catalog.format('alter table public.order_items add constraint %I foreign key (product_id) references public.products(id) on delete set null',v_fk.conname);
    end if;
  end loop;
  if v_seen=0 then
    alter table public.order_items add constraint order_items_product_id_syp_fkey
      foreign key(product_id) references public.products(id) on delete set null;
  end if;
end $$;

insert into public.storage_cleanup_queue(path)
select distinct pi.storage_path from public.product_images pi
on conflict(path) do nothing;
delete from public.products;

-- Replace non-financial account display preference with the sole supported currency.
do $$ declare v_col smallint; v record; begin
  update public.profiles set preferred_currency='SYP' where preferred_currency is distinct from 'SYP';
  alter table public.profiles alter column preferred_currency set default 'SYP';
  select attnum into v_col from pg_catalog.pg_attribute
    where attrelid='public.profiles'::regclass and attname='preferred_currency' and not attisdropped;
  for v in select conname from pg_catalog.pg_constraint
    where conrelid='public.profiles'::regclass and contype='c' and conkey=array[v_col]::smallint[] loop
    execute pg_catalog.format('alter table public.profiles drop constraint %I',v.conname);
  end loop;
  alter table public.profiles add constraint profiles_syp_only check(preferred_currency='SYP');
end $$;

-- Legacy delivery fees are not converted. Require an explicit new SYP amount before checkout.
alter table public.store_settings drop column if exists delivery_fee_usd;
alter table public.store_settings add column if not exists delivery_fee_syp numeric(12,2);
do $$ declare v_col smallint; begin
  select attnum into v_col from pg_catalog.pg_attribute where attrelid='public.store_settings'::regclass
    and attname='delivery_fee_syp' and not attisdropped;
  if not exists(select 1 from pg_catalog.pg_constraint where conrelid='public.store_settings'::regclass
    and contype='c' and conkey=array[v_col]::smallint[]) then
    alter table public.store_settings add constraint store_settings_delivery_fee_syp_nonnegative check(delivery_fee_syp>=0);
  end if;
end $$;
comment on column public.store_settings.delivery_fee_syp is 'Delivery fee in the new Syrian Pound (SYP); legacy USD fees were intentionally not converted. NULL means an administrator must set the fee before checkout.';

-- Remove live FX writers/checkers and their trigger dependencies before dropping rates.
drop trigger if exists lvc_supported_order_currency on public.orders;
drop function if exists public._lvc_require_supported_order_currency();
drop function if exists public.set_daily_syp_rate(numeric,date);

-- Historical order.currency/exchange_rate and order_items source snapshots remain untouched;
-- remove every FK to rates rather than rewriting those immutable records.
do $$ declare v record; begin
  for v in select conrelid::regclass as relation_name,conname from pg_catalog.pg_constraint
    where contype='f' and confrelid=pg_catalog.to_regclass('public.exchange_rates') loop
    execute pg_catalog.format('alter table %s drop constraint %I',v.relation_name,v.conname);
  end loop;
end $$;
drop table if exists public.exchange_rate_history;
drop table if exists public.exchange_rates;

-- Products and private costs are now currency-free; their prices/costs are direct SYP values.
alter table public.products drop column if exists currency;
alter table public.product_costs drop column if exists currency;
alter table public.orders alter column currency set default 'SYP';
comment on column public.products.price is 'Base sale price denominated directly in the new Syrian Pound (SYP).';
comment on column public.products.sale_price is 'Optional discounted sale price denominated directly in the new Syrian Pound (SYP).';
comment on table public.product_costs is 'Private admin-only purchase costs denominated directly in SYP. Never joined into public product/search/order RPC results. Writes only through admin_save_product.';
comment on column public.product_costs.cost_price is 'Nullable private acquisition cost denominated directly in the new Syrian Pound (SYP); omitted admin_save_product input preserves the value and explicit JSON null clears it.';

create or replace function public.place_order(p_request_id uuid,p_items jsonb,p_customer_name text,p_phone text,p_address text,p_notes text default '',p_currency text default 'SYP')
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_uid uuid := auth.uid(); v_order public.orders%rowtype; v_id uuid;
  v_payload jsonb; v_items jsonb; v_line jsonb; v_product public.products%rowtype;
  v_variant public.product_variants%rowtype; v_pid uuid; v_vid uuid; v_qty integer;
  v_unit numeric; v_subtotal numeric := 0;
  v_delivery numeric; v_fee numeric; v_accepting boolean; v_has_variants boolean;
  v_total_qty bigint; v_n integer;
begin
  if v_uid is null then raise exception 'auth_required'; end if;
  if not exists(select 1 from auth.users u where u.id=v_uid and
    (u.email_confirmed_at is not null or u.phone_confirmed_at is not null)) then raise exception 'account_unverified'; end if;
  if p_request_id is null or p_customer_name is null or length(btrim(p_customer_name)) not between 2 and 120
    or p_phone is null or length(btrim(p_phone)) not between 5 and 30
    or p_address is null or length(btrim(p_address)) not between 5 and 1000
    or length(coalesce(p_notes,''))>2000
    then raise exception 'invalid_input'; end if;
  if p_currency is distinct from 'SYP' then raise exception 'currency_unavailable'; end if;
  if p_items is null or pg_catalog.jsonb_typeof(p_items)<>'array' then raise exception 'invalid_items'; end if;
  v_n := pg_catalog.jsonb_array_length(p_items);
  if v_n not between 1 and 100 then raise exception 'invalid_items'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_items) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      coalesce(v_line->>'product_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
      (v_line->>'variant_id' is not null and (v_line->>'variant_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      pg_catalog.jsonb_typeof(v_line->'quantity') is distinct from 'number' or
      coalesce(v_line->>'quantity','') !~ '^[0-9]{1,4}$' or
      (v_line->>'quantity')::integer not between 1 and 1000 then raise exception 'invalid_items'; end if;
    if exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('product_id','variant_id','quantity')) then raise exception 'invalid_items'; end if;
  end loop;
  -- Canonical equality ignores line ordering, UUID case and absent-vs-null variant.
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('product_id',(x->>'product_id')::uuid,
    'variant_id',(x->>'variant_id')::uuid,'quantity',(x->>'quantity')::integer)
    order by (x->>'product_id')::uuid,(x->>'variant_id')::uuid nulls first),sum((x->>'quantity')::integer)
    into v_items,v_total_qty from pg_catalog.jsonb_array_elements(p_items) x;
  if v_total_qty>10000 then raise exception 'invalid_items'; end if;
  if exists(select 1 from pg_catalog.jsonb_array_elements(v_items) x
    group by x->>'product_id',x->>'variant_id' having count(*)>1) then raise exception 'duplicate_items'; end if;
  v_payload := pg_catalog.jsonb_build_object('items',v_items,'customer_name',btrim(p_customer_name),
    'phone',btrim(p_phone),'address',btrim(p_address),'notes',coalesce(p_notes,''),'currency',p_currency);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text||':'||p_request_id::text,0));
  select * into v_order from public.orders where user_id=v_uid and request_id=p_request_id for update;
  if found then
    if v_order.request_payload is distinct from v_payload then raise exception 'request_conflict'; end if;
    return public._lvc_order_json(v_order.id);
  end if;
  select delivery_fee_syp,accepting_orders into v_fee,v_accepting from public.store_settings where id=true for share;
  if not found or not v_accepting then raise exception 'orders_closed'; end if;
  if v_fee is null then raise exception 'delivery_fee_not_configured'; end if;
  v_id := gen_random_uuid();
  insert into public.orders(id,user_id,request_id,request_payload,customer_name,phone,address,notes,currency,exchange_rate,inventory_managed)
  values(v_id,v_uid,p_request_id,v_payload,btrim(p_customer_name),btrim(p_phone),btrim(p_address),coalesce(p_notes,''),p_currency,1,true);
  perform p.id from public.products p where p.id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by p.id for update;
  perform v.id from public.product_variants v where v.product_id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by v.product_id,v.id for update;
  -- Product prices and delivery fees are already denominated in SYP.
  v_delivery := v_fee;
  for v_line in select value from pg_catalog.jsonb_array_elements(v_items) loop
    v_pid := (v_line->>'product_id')::uuid; v_vid := (v_line->>'variant_id')::uuid; v_qty := (v_line->>'quantity')::integer;
    select * into v_product from public.products where id=v_pid;
    if not found then raise exception 'product_unavailable'; end if;
    if not v_product.is_active or not exists(select 1 from public.categories where id=v_product.category_id and is_active)
      then raise exception 'product_unavailable'; end if;
    select exists(select 1 from public.product_variants where product_id=v_pid and is_active) into v_has_variants;
    v_variant := null;
    if v_vid is null then
      if v_has_variants then raise exception 'variant_required'; end if;
      if v_product.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    else
      select * into v_variant from public.product_variants where id=v_vid and product_id=v_pid and is_active;
      if not found then raise exception 'variant_unavailable'; end if;
      if v_variant.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    end if;
    if v_product.sale_price is not null and v_product.sale_price>v_product.price then raise exception 'invalid_price'; end if;
    v_unit := coalesce(v_product.sale_price,v_product.price);
    if v_unit<0 or v_unit>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    v_subtotal := v_subtotal+v_unit*v_qty;
    if v_subtotal+v_delivery>9999999999.99 or v_delivery>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    if v_vid is null then
      update public.products set stock_quantity=stock_quantity-v_qty,updated_at=now() where id=v_pid;
    else
      update public.product_variants set stock_quantity=stock_quantity-v_qty where id=v_vid;
    end if;
    insert into public.order_items(order_id,product_id,variant_id,product_name_ar,product_name_en,unit_price,quantity,selected_size,selected_color,source_currency,source_exchange_rate)
      values(v_id,v_pid,v_vid,v_product.name_ar,v_product.name_en,v_unit,v_qty,v_variant.size,v_variant.color,'SYP',1);
  end loop;
  for v_pid in select distinct (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x order by 1 loop
    perform public._lvc_refresh_stock(v_pid);
  end loop;
  update public.orders set subtotal=v_subtotal,delivery_fee=v_delivery,total=v_subtotal+v_delivery,exchange_rate=1,updated_at=now() where id=v_id;
  return public._lvc_order_json(v_id);
end $$;

create or replace function public.admin_save_product(p_product_id uuid,p_payload jsonb,p_variants jsonb,p_image_paths text[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare
  v_cat uuid; v_price numeric; v_sale numeric; v_cost numeric; v_stock bigint; v_active boolean;
  v_name_ar text; v_name_en text; v_product_stock integer;
  v_line jsonb; v_vid uuid; v_ids uuid[] := '{}'::uuid[]; v_path text; v_ordinal integer := 0;
  v_reserved bigint; v_sum numeric;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_product_id is null or pg_catalog.jsonb_typeof(p_payload) is distinct from 'object'
    or pg_catalog.jsonb_typeof(p_variants) is distinct from 'array' then raise exception 'invalid_input'; end if;
  if pg_catalog.jsonb_array_length(p_variants)>100 or coalesce(cardinality(p_image_paths),0)>12
    then raise exception 'invalid_input'; end if;
  if exists(select 1 from pg_catalog.jsonb_object_keys(p_payload) k where k not in
    ('category_id','name_ar','name_en','description_ar','description_en','price','sale_price','sku','stock_quantity','is_active','cost_price')) then raise exception 'invalid_input'; end if;
  -- Optional text fields must still be strings (or null), never JSON objects/arrays.
  if exists(select 1 from pg_catalog.jsonb_each(p_payload) x where x.key in
    ('name_ar','name_en','description_ar','description_en','sku') and pg_catalog.jsonb_typeof(x.value) not in ('string','null'))
    then raise exception 'invalid_input'; end if;
  v_name_ar := nullif(pg_catalog.regexp_replace(p_payload->>'name_ar','^[[:space:]]+|[[:space:]]+$','','g'),'');
  v_name_en := nullif(pg_catalog.regexp_replace(p_payload->>'name_en','^[[:space:]]+|[[:space:]]+$','','g'),'');
  if (v_name_ar is null and v_name_en is null)
    or length(v_name_ar)>200 or length(v_name_en)>200
    or (p_payload->>'category_id' is not null and (p_payload->>'category_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
    or length(coalesce(p_payload->>'description_ar',''))>10000
    or length(coalesce(p_payload->>'description_en',''))>10000
    or length(coalesce(p_payload->>'sku',''))>100
    or pg_catalog.jsonb_typeof(p_payload->'price') is distinct from 'number'
    or coalesce(p_payload->>'price','') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'
    or (p_payload->>'sale_price' is not null and (pg_catalog.jsonb_typeof(p_payload->'sale_price')<>'number'
      or (p_payload->>'sale_price') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'))
    or (p_payload->>'cost_price' is not null and (pg_catalog.jsonb_typeof(p_payload->'cost_price')<>'number'
      or (p_payload->>'cost_price') !~ '^(0|[1-9][0-9]{0,9})(\.[0-9]{1,2})?$'))
    or (p_payload->>'stock_quantity' is not null and (pg_catalog.jsonb_typeof(p_payload->'stock_quantity')<>'number'
      or (p_payload->>'stock_quantity') !~ '^[0-9]{1,10}$'))
    or (p_payload ? 'is_active' and pg_catalog.jsonb_typeof(p_payload->'is_active') is distinct from 'boolean')
    then raise exception 'invalid_input'; end if;
  v_name_ar := coalesce(v_name_ar,v_name_en);
  v_name_en := coalesce(v_name_en,v_name_ar);
  if p_payload->>'category_id' is null then
    select id into v_cat from public.categories where slug='general';
  else
    v_cat := (p_payload->>'category_id')::uuid;
  end if;
  v_price := (p_payload->>'price')::numeric; v_sale := (p_payload->>'sale_price')::numeric;
  v_cost := (p_payload->>'cost_price')::numeric;
  v_stock := coalesce((p_payload->>'stock_quantity')::bigint,0);
  v_active := coalesce((p_payload->>'is_active')::boolean,true);
  if v_stock>1000000000 or v_sale>v_price then raise exception 'invalid_input'; end if;
  v_product_stock := v_stock::integer;
  if not exists(select 1 from public.categories where id=v_cat and is_active) then raise exception 'category_unavailable'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p
      where p is null or length(p)>255 or left(p,length(p_product_id::text)+1)<>p_product_id::text||'/'
      or substring(p from length(p_product_id::text)+2) !~ '^[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg|png|webp)$'
      or pg_catalog.strpos(p,'..')>0) then raise exception 'invalid_image_path'; end if;
  if exists(select 1 from pg_catalog.unnest(coalesce(p_image_paths,'{}'::text[])) p group by p having count(*)>1)
    then raise exception 'invalid_image_path'; end if;
  -- Serialize admin saves before product/variant locks (new cross-product UUID/SKU collisions).
  perform pg_catalog.pg_advisory_xact_lock(17001,1);
  -- Inserting a supplied UUID also serializes concurrent first saves via its PK.
  insert into public.products(id,category_id,name_ar,name_en,price,stock_quantity,is_active)
    values(p_product_id,v_cat,v_name_ar,v_name_en,v_price,0,false)
    on conflict(id) do nothing;
  perform id from public.products where id=p_product_id for update;
  perform id from public.product_variants where product_id=p_product_id order by product_id,id for update;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
    where i.product_id=p_product_id and i.variant_id is null and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_variants) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('id','size','color','sku','stock_quantity','is_active')) or
      (v_line->>'id' is not null and (v_line->>'id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      length(coalesce(v_line->>'size',''))>50 or length(coalesce(v_line->>'color',''))>100 or length(coalesce(v_line->>'sku',''))>100 or
      pg_catalog.jsonb_typeof(v_line->'stock_quantity') is distinct from 'number' or
      coalesce(v_line->>'stock_quantity','') !~ '^[0-9]{1,10}$' or
      pg_catalog.jsonb_typeof(v_line->'is_active') is distinct from 'boolean'
      then raise exception 'invalid_input'; end if;
    v_vid := coalesce((v_line->>'id')::uuid,gen_random_uuid());
    if v_vid=any(v_ids) then raise exception 'duplicate_variants'; end if;
    v_ids := array_append(v_ids,v_vid);
    if exists(select 1 from public.product_variants where id=v_vid and product_id<>p_product_id)
      then raise exception 'variant_unavailable'; end if;
    v_stock := (v_line->>'stock_quantity')::bigint;
    select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i join public.orders o on o.id=i.order_id
      where i.variant_id=v_vid and o.inventory_managed and not o.stock_released
        and o.status in ('pending','confirmed','processing','shipped');
    if v_stock>1000000000 or v_stock+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
    insert into public.product_variants(id,product_id,size,color,sku,stock_quantity,is_active)
      values(v_vid,p_product_id,nullif(btrim(v_line->>'size'),''),nullif(btrim(v_line->>'color'),''),nullif(btrim(v_line->>'sku'),''),v_stock::int,(v_line->>'is_active')::boolean)
      on conflict(id) do update set size=excluded.size,color=excluded.color,sku=excluded.sku,
        stock_quantity=excluded.stock_quantity,is_active=excluded.is_active
      where public.product_variants.product_id=excluded.product_id;
    if not found then raise exception 'variant_unavailable'; end if;
  end loop;
  update public.product_variants set is_active=false where product_id=p_product_id and not (id=any(v_ids));
  -- Include outstanding reservations in the aggregate cap, so cancellation cannot overflow.
  select coalesce(sum(v.stock_quantity),0) into v_sum from public.product_variants v where v.product_id=p_product_id and v.is_active;
  select coalesce(sum(i.quantity),0) into v_reserved from public.order_items i
    join public.product_variants v on v.id=i.variant_id join public.orders o on o.id=i.order_id
    where v.product_id=p_product_id and v.is_active and o.inventory_managed and not o.stock_released
      and o.status in ('pending','confirmed','processing','shipped');
  if v_sum+v_reserved>2147483647 then raise exception 'invalid_stock'; end if;
  update public.products set category_id=v_cat,name_ar=v_name_ar,name_en=v_name_en,
    description_ar=nullif(p_payload->>'description_ar',''),description_en=nullif(p_payload->>'description_en',''),
    price=v_price,sale_price=v_sale,sku=nullif(btrim(p_payload->>'sku'),''),
    stock_quantity=v_product_stock,is_active=v_active,updated_at=now() where id=p_product_id;
  perform public._lvc_refresh_stock(p_product_id);
  -- The same product lock serializes cost updates with ordinary product saves.
  -- Missing key means preserve; a present JSON null deliberately clears the value.
  if p_payload ? 'cost_price' then
    insert into public.product_costs(product_id,cost_price,updated_at)
      values(p_product_id,v_cost,now())
      on conflict(product_id) do update set cost_price=excluded.cost_price,updated_at=excluded.updated_at;
  end if;
  insert into public.storage_cleanup_queue(path)
    select storage_path from public.product_images where product_id=p_product_id
      and not(storage_path=any(coalesce(p_image_paths,'{}'::text[]))) on conflict(path) do nothing;
  delete from public.product_images where product_id=p_product_id;
  foreach v_path in array coalesce(p_image_paths,'{}'::text[]) loop
    insert into public.product_images(product_id,storage_path,sort_order) values(p_product_id,v_path,v_ordinal);
    v_ordinal := v_ordinal+1;
  end loop;
  -- A reattached path must not be deleted by a pending cleanup retry.
  delete from public.storage_cleanup_queue where path=any(coalesce(p_image_paths,'{}'::text[]));
  return p_product_id;
end $$;

create or replace function public.admin_seed_demo_data()
returns integer language plpgsql security definer set search_path=''
as $$
declare
  v_count integer;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;

  perform pg_catalog.pg_advisory_xact_lock(17002,1);
  select count(*)::integer into v_count from public.products where is_demo;
  if v_count > 0 then return v_count; end if;

  insert into public.products(
    id,category_id,name_ar,name_en,description_ar,description_en,
    price,sale_price,sku,stock_quantity,is_active,is_demo
  )
  select gen_random_uuid(),c.id,d.name_ar,d.name_en,d.description_ar,d.description_en,
    d.price,d.sale_price,null,d.stock_quantity,true,true
  from (values
    ('men','قميص قطني تجريبي','Demo Cotton Shirt','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',24.99::numeric,19.99::numeric,25),
    ('men','بنطال كلاسيكي تجريبي','Demo Classic Trousers','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',34.50::numeric,null::numeric,18),
    ('women','فستان صيفي تجريبي','Demo Summer Dress','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',39.99::numeric,29.99::numeric,12),
    ('women','سترة ناعمة تجريبية','Demo Soft Cardigan','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',32.00::numeric,null::numeric,15),
    ('kids','كنزة أطفال تجريبية','Demo Kids Hoodie','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',18.50::numeric,14.99::numeric,20),
    ('kids','بيجاما أطفال تجريبية','Demo Kids Pajamas','عينة للعرض فقط — ليست منتجاً حقيقياً ولا يمكن طلبها.','Display sample only — not a real product and cannot be ordered.',16.99::numeric,null::numeric,16)
  ) as d(slug,name_ar,name_en,description_ar,description_en,price,sale_price,stock_quantity)
  join public.categories c on c.slug=d.slug and c.is_active;

  get diagnostics v_count = row_count;
  if v_count <> 6 then raise exception 'demo_categories_unavailable'; end if;
  return v_count;
end $$;

-- Newly inserted orders and their item snapshots are required to use SYP at identity rate.
create or replace function public._lvc_require_syp_order_currency()
returns trigger language plpgsql security definer set search_path=''
as $$ begin
  if new.currency is distinct from 'SYP' or new.exchange_rate is distinct from 1 then
    raise exception 'currency_unavailable';
  end if;
  return new;
end $$;
alter function public._lvc_require_syp_order_currency() owner to postgres;
revoke all privileges on function public._lvc_require_syp_order_currency() from public,anon,authenticated;
drop trigger if exists lvc_syp_only_order_currency on public.orders;
create trigger lvc_syp_only_order_currency before insert on public.orders
for each row execute function public._lvc_require_syp_order_currency();

create or replace function public._lvc_require_syp_order_item()
returns trigger language plpgsql security definer set search_path=''
as $$ begin
  if exists(select 1 from public.orders o where o.id=new.order_id and o.request_id is not null)
     and (new.source_currency is distinct from 'SYP' or new.source_exchange_rate is distinct from 1) then
    raise exception 'currency_unavailable';
  end if;
  return new;
end $$;
alter function public._lvc_require_syp_order_item() owner to postgres;
revoke all privileges on function public._lvc_require_syp_order_item() from public,anon,authenticated;
drop trigger if exists lvc_syp_only_order_item on public.order_items;
create trigger lvc_syp_only_order_item before insert on public.order_items
for each row execute function public._lvc_require_syp_order_item();

comment on function public.place_order(uuid,jsonb,text,text,text,text,text) is 'Authenticated, verified-account COD checkout. Product prices and delivery fees are used directly in SYP; only p_currency=SYP is accepted, order and source snapshots use exchange rate 1, and request-id retries are idempotent.';
comment on function public.admin_save_product(uuid,jsonb,jsonb,text[]) is 'Admin-only atomic product/variant/image/private-cost save. Price, sale price and optional cost_price are entered directly in SYP; currency keys are rejected. Missing category defaults to General, stock to zero, active to true. Omitted cost preserves and JSON null clears.';
comment on function public.admin_seed_demo_data() is 'Admin-only demo catalog seeder; sample prices are direct SYP amounts, products remain non-orderable.';

notify pgrst, 'reload schema';
commit;

-- Delivery charges are agreed directly with the customer by phone, outside the app.
-- Existing order delivery_fee snapshots are deliberately preserved; new orders store zero.
begin;

create or replace function public.place_order(p_request_id uuid,p_items jsonb,p_customer_name text,p_phone text,p_address text,p_notes text default '',p_currency text default 'SYP')
returns jsonb language plpgsql security definer set search_path=''
as $$
declare
  v_uid uuid := auth.uid(); v_order public.orders%rowtype; v_id uuid;
  v_payload jsonb; v_items jsonb; v_line jsonb; v_product public.products%rowtype;
  v_variant public.product_variants%rowtype; v_pid uuid; v_vid uuid; v_qty integer;
  v_unit numeric; v_subtotal numeric := 0; v_delivery numeric := 0;
  v_accepting boolean; v_has_variants boolean; v_total_qty bigint; v_n integer;
begin
  if v_uid is null then raise exception 'auth_required'; end if;
  if not exists(select 1 from auth.users u where u.id=v_uid and
    (u.email_confirmed_at is not null or u.phone_confirmed_at is not null)) then raise exception 'account_unverified'; end if;
  if p_request_id is null or p_customer_name is null or length(btrim(p_customer_name)) not between 2 and 120
    or p_phone is null or length(btrim(p_phone)) not between 5 and 30
    or p_address is null or length(btrim(p_address)) not between 5 and 1000
    or length(coalesce(p_notes,''))>2000
    then raise exception 'invalid_input'; end if;
  if p_currency is distinct from 'SYP' then raise exception 'currency_unavailable'; end if;
  if p_items is null or pg_catalog.jsonb_typeof(p_items)<>'array' then raise exception 'invalid_items'; end if;
  v_n := pg_catalog.jsonb_array_length(p_items);
  if v_n not between 1 and 100 then raise exception 'invalid_items'; end if;
  for v_line in select value from pg_catalog.jsonb_array_elements(p_items) loop
    if pg_catalog.jsonb_typeof(v_line)<>'object' or
      coalesce(v_line->>'product_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or
      (v_line->>'variant_id' is not null and (v_line->>'variant_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') or
      pg_catalog.jsonb_typeof(v_line->'quantity') is distinct from 'number' or
      coalesce(v_line->>'quantity','') !~ '^[0-9]{1,4}$' or
      (v_line->>'quantity')::integer not between 1 and 1000 then raise exception 'invalid_items'; end if;
    if exists(select 1 from pg_catalog.jsonb_object_keys(v_line) k where k not in ('product_id','variant_id','quantity')) then raise exception 'invalid_items'; end if;
  end loop;
  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('product_id',(x->>'product_id')::uuid,
    'variant_id',(x->>'variant_id')::uuid,'quantity',(x->>'quantity')::integer)
    order by (x->>'product_id')::uuid,(x->>'variant_id')::uuid nulls first),sum((x->>'quantity')::integer)
    into v_items,v_total_qty from pg_catalog.jsonb_array_elements(p_items) x;
  if v_total_qty>10000 then raise exception 'invalid_items'; end if;
  if exists(select 1 from pg_catalog.jsonb_array_elements(v_items) x
    group by x->>'product_id',x->>'variant_id' having count(*)>1) then raise exception 'duplicate_items'; end if;
  v_payload := pg_catalog.jsonb_build_object('items',v_items,'customer_name',btrim(p_customer_name),
    'phone',btrim(p_phone),'address',btrim(p_address),'notes',coalesce(p_notes,''),'currency',p_currency);
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_uid::text||':'||p_request_id::text,0));
  select * into v_order from public.orders where user_id=v_uid and request_id=p_request_id for update;
  if found then
    if v_order.request_payload is distinct from v_payload then raise exception 'request_conflict'; end if;
    return public._lvc_order_json(v_order.id);
  end if;
  select accepting_orders into v_accepting from public.store_settings where id=true for share;
  if not found or not v_accepting then raise exception 'orders_closed'; end if;
  v_id := gen_random_uuid();
  insert into public.orders(id,user_id,request_id,request_payload,customer_name,phone,address,notes,currency,exchange_rate,inventory_managed)
  values(v_id,v_uid,p_request_id,v_payload,btrim(p_customer_name),btrim(p_phone),btrim(p_address),coalesce(p_notes,''),p_currency,1,true);
  perform p.id from public.products p where p.id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by p.id for update;
  perform v.id from public.product_variants v where v.product_id in
    (select (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x)
    order by v.product_id,v.id for update;
  -- Only product prices are included; delivery is arranged separately by phone.
  for v_line in select value from pg_catalog.jsonb_array_elements(v_items) loop
    v_pid := (v_line->>'product_id')::uuid; v_vid := (v_line->>'variant_id')::uuid; v_qty := (v_line->>'quantity')::integer;
    select * into v_product from public.products where id=v_pid;
    if not found then raise exception 'product_unavailable'; end if;
    if not v_product.is_active or not exists(select 1 from public.categories where id=v_product.category_id and is_active)
      then raise exception 'product_unavailable'; end if;
    select exists(select 1 from public.product_variants where product_id=v_pid and is_active) into v_has_variants;
    v_variant := null;
    if v_vid is null then
      if v_has_variants then raise exception 'variant_required'; end if;
      if v_product.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    else
      select * into v_variant from public.product_variants where id=v_vid and product_id=v_pid and is_active;
      if not found then raise exception 'variant_unavailable'; end if;
      if v_variant.stock_quantity<v_qty then raise exception 'insufficient_stock'; end if;
    end if;
    if v_product.sale_price is not null and v_product.sale_price>v_product.price then raise exception 'invalid_price'; end if;
    v_unit := coalesce(v_product.sale_price,v_product.price);
    if v_unit<0 or v_unit>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    v_subtotal := v_subtotal+v_unit*v_qty;
    if v_subtotal>9999999999.99 then raise exception 'order_total_out_of_range'; end if;
    if v_vid is null then
      update public.products set stock_quantity=stock_quantity-v_qty,updated_at=now() where id=v_pid;
    else
      update public.product_variants set stock_quantity=stock_quantity-v_qty where id=v_vid;
    end if;
    insert into public.order_items(order_id,product_id,variant_id,product_name_ar,product_name_en,unit_price,quantity,selected_size,selected_color,source_currency,source_exchange_rate)
      values(v_id,v_pid,v_vid,v_product.name_ar,v_product.name_en,v_unit,v_qty,v_variant.size,v_variant.color,'SYP',1);
  end loop;
  for v_pid in select distinct (x->>'product_id')::uuid from pg_catalog.jsonb_array_elements(v_items) x order by 1 loop
    perform public._lvc_refresh_stock(v_pid);
  end loop;
  update public.orders set subtotal=v_subtotal,delivery_fee=0,total=v_subtotal,exchange_rate=1,updated_at=now() where id=v_id;
  return public._lvc_order_json(v_id);
end $$;

alter table public.store_settings drop column if exists delivery_fee_syp;
comment on column public.orders.delivery_fee is 'Historical snapshot only. New app orders store zero; any delivery charge is agreed directly with the customer by phone and is not included in subtotal or total.';
comment on function public.place_order(uuid,jsonb,text,text,text,text,text) is 'Authenticated SYP checkout. Total includes product prices only; delivery charges are agreed by phone outside the app. New orders store delivery_fee=0 and identity exchange rate 1.';

notify pgrst, 'reload schema';
commit;
