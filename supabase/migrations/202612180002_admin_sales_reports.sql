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
