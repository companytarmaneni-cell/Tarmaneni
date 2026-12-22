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
