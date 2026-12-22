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
