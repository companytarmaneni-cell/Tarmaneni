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
