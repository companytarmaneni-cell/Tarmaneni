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
