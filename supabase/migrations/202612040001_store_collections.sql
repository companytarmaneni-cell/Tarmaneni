-- Privacy-scoped public product collections for Store Tarmanini.
-- Apply after 202612020001_usd_syp_daily_rate.sql.
-- Returns product UUIDs only; raw activity rows and customer identifiers remain private.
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
