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
