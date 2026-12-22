-- LOCAL ONLY: run via run_admin_sales_reports.py, never against live Supabase.
\set ON_ERROR_STOP on
begin;
create schema lvc_sales_test;
create function lvc_sales_test.assert(p_ok boolean,p_label text) returns void language plpgsql as $$
begin if p_ok is distinct from true then raise exception 'ASSERT FAILED: %',p_label; end if; raise notice 'PASS: %',p_label; end $$;
create function lvc_sales_test.expect_error(p_sql text,p_expected text) returns void language plpgsql as $$
declare v_state text; v_message text;
begin
  begin execute p_sql;
  exception when others then
    get stacked diagnostics v_state=returned_sqlstate,v_message=message_text;
    if v_state=p_expected or v_message=p_expected then raise notice 'PASS expected error: %',p_expected; return; end if;
    raise exception 'Expected %, got [%] %',p_expected,v_state,v_message;
  end;
  raise exception 'Expected error % but statement succeeded: %',p_expected,p_sql;
end $$;
create function lvc_sales_test.oid(p_n int) returns uuid language sql immutable as $$
  select ('93000000-0000-0000-0000-'||lpad(p_n::text,12,'0'))::uuid;
$$;
create table lvc_sales_test.reports(label text primary key,body jsonb);
grant usage on schema lvc_sales_test to authenticated,anon;
grant execute on all functions in schema lvc_sales_test to authenticated,anon;
grant select,insert on lvc_sales_test.reports to authenticated;

select lvc_sales_test.assert((select a.atttypid='timestamptz'::regtype from pg_attribute a where a.attrelid='public.orders'::regclass and a.attname='delivered_at'),'delivery instant has timestamptz type');
select lvc_sales_test.assert((select a.attnotnull and pg_get_expr(d.adbin,d.adrelid)='false' from pg_attribute a join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum where a.attrelid='public.orders'::regclass and a.attname='delivery_date_estimated'),'estimated flag is NOT NULL DEFAULT false');
select lvc_sales_test.assert((select bool_and(delivered_at=coalesce(updated_at,created_at) and delivery_date_estimated) from public.orders where id::text like '93000000-%' and status='delivered'),'legacy delivered rows backfill updated_at with explicit estimated flag');
select lvc_sales_test.assert((select delivered_at=created_at and updated_at is null and delivery_date_estimated from public.orders where id=lvc_sales_test.oid(10)),'legacy missing updated_at falls back to created_at without rewriting it');
select lvc_sales_test.assert((select bool_and(delivered_at is null and not delivery_date_estimated) from public.orders where id::text like '93000000-%' and status<>'delivered'),'migration does not invent delivery dates for any other status');
select lvc_sales_test.assert((select col_description('public.orders'::regclass,attnum) ilike '%Historical approximation%' from pg_attribute where attrelid='public.orders'::regclass and attname='delivered_at'),'historical approximation is explicitly documented on delivery column');
select lvc_sales_test.assert((select p.prosecdef and p.provolatile='s' and r.rolname='postgres' and 'search_path=""'=any(p.proconfig) from pg_proc p join pg_roles r on r.oid=p.proowner where p.oid='public.admin_sales_report(date,date)'::regprocedure),'report is STABLE, security definer, postgres-owned with empty search_path');
select lvc_sales_test.assert(has_function_privilege('authenticated','public.admin_sales_report(date,date)','EXECUTE') and not has_function_privilege('anon','public.admin_sales_report(date,date)','EXECUTE') and not exists(select 1 from pg_proc p cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a where p.oid='public.admin_sales_report(date,date)'::regprocedure and a.grantee=0 and a.privilege_type='EXECUTE'),'report EXECUTE grants are authenticated only, never PUBLIC/anon');
select lvc_sales_test.assert(not has_function_privilege('authenticated','public._lvc_record_order_delivery()','EXECUTE') and not has_function_privilege('anon','public._lvc_record_order_delivery()','EXECUTE'),'delivery trigger helper is not client-callable');
select lvc_sales_test.assert(not has_table_privilege('authenticated','public.orders','INSERT,UPDATE,DELETE') and not has_any_column_privilege('authenticated','public.orders','INSERT,UPDATE'),'clients retain no order DML, including date-column DML');
select lvc_sales_test.assert(exists(select 1 from pg_indexes where schemaname='public' and tablename='orders' and indexname='orders_delivered_at_idx' and indexdef like '%(delivered_at)%WHERE (status = ''delivered''::text)%'),'delivered timestamp has the partial delivered-only index');
select lvc_sales_test.assert(exists(select 1 from pg_index x join pg_attribute a on a.attrelid=x.indrelid and a.attname='order_id' where x.indrelid='public.order_items'::regclass and x.indisvalid and x.indpred is null and x.indkey[0]=a.attnum),'order-item order join has a leading order_id index');

create temp table sales_before_reports as select
 (select md5(jsonb_agg(to_jsonb(o) order by o.id)::text) from public.orders o) as orders_hash,
 (select md5(jsonb_agg(to_jsonb(i) order by i.id)::text) from public.order_items i) as items_hash,
 (select md5(jsonb_agg(to_jsonb(p) order by p.id)::text) from public.products p) as products_hash,
 (select md5(jsonb_agg(to_jsonb(c) order by c.product_id)::text) from public.product_costs c) as costs_hash;

select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
set local role authenticated;
insert into lvc_sales_test.reports values('day',public.admin_sales_report('2024-02-29','2024-02-29'));
do $$ declare r jsonb; first_row jsonb; begin
 select body into r from lvc_sales_test.reports where label='day';
 perform lvc_sales_test.assert(r->>'store_name_ar'='متجر ترمانيني' and r->>'timezone'='Asia/Damascus' and r->>'start_date'='2024-02-29' and r->>'end_date'='2024-02-29' and r->>'basis'='delivered_at' and r->>'status'='delivered','report metadata matches the exact frontend contract');
 perform lvc_sales_test.assert((select array_agg(k order by k) from jsonb_object_keys(r) k)=array['basis','end_date','estimated_date_units','generated_at','group_count','rows','start_date','status','store_name_ar','timezone','total_orders','total_units'],'top-level contract contains only the required keys (no PII/prices/costs)');
 perform lvc_sales_test.assert(r->>'generated_at' ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?\+00:00$' and (r->>'generated_at')::timestamptz between transaction_timestamp() and clock_timestamp(),'generated_at is a server-generated ISO UTC instant');
 perform lvc_sales_test.assert((r->>'total_units')::int=34 and (r->>'total_orders')::int=3 and (r->>'group_count')::int=8 and (r->>'estimated_date_units')::int=34,'same-day inclusive Damascus boundaries sum units, distinct orders and legacy estimated units');
 perform lvc_sales_test.assert(jsonb_array_length(r->'rows')=8,'historic names, product IDs, colors and sizes produce eight separate groups');
 first_row := r->'rows'->0;
 perform lvc_sales_test.assert(first_row=jsonb_build_object('product_id','92000000-0000-0000-0000-000000000001','product_name_ar','قميص','product_name_en','Shirt','selected_color','Red','selected_size','M','quantity',14,'order_count',3,'estimated_date_units',14),'multiple lines and orders combine trimmed snapshots as quantity=14, not line count');
 perform lvc_sales_test.assert(exists(select 1 from jsonb_array_elements(r->'rows') x where x->'product_id'='null'::jsonb and x->>'product_name_en'='Deleted snapshot' and (x->>'quantity')::int=6),'deleted product remains in report via null ID and historical snapshot');
 perform lvc_sales_test.assert(exists(select 1 from jsonb_array_elements(r->'rows') x where x->'selected_color'='null'::jsonb and x->'selected_size'='null'::jsonb and x->>'product_name_en'='Shirt' and (x->>'quantity')::int=5),'null, empty and whitespace-only colors/sizes group into JSON null');
 perform lvc_sales_test.assert(exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'selected_size'='L' and (x->>'quantity')::int=4) and exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'selected_color'='Blue' and (x->>'quantity')::int=1),'different colors and sizes stay separate, never current variant data');
 perform lvc_sales_test.assert(exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'product_name_ar'='قميص قديم' and x->>'product_name_en'='Shirt v2') and exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'product_name_ar'='قميص' and x->>'product_name_en'='Shirt legacy EN'),'Arabic and English historic name snapshots independently separate groups');
 perform lvc_sales_test.assert(exists(select 1 from jsonb_array_elements(r->'rows') x where x->>'product_id'='92000000-0000-0000-0000-000000000002' and (x->>'quantity')::int=2),'identical names/color/size on different product UUIDs do not merge');
 perform lvc_sales_test.assert(not (r::text like '%CURRENT-%' or r::text like '%Current renamed%' or r::text like '%SECRET%'),'current catalog fields and customer PII never enter report');
 perform lvc_sales_test.assert((select bool_and((select array_agg(k order by k) from jsonb_object_keys(x) k)=array['estimated_date_units','order_count','product_id','product_name_ar','product_name_en','quantity','selected_color','selected_size']) from jsonb_array_elements(r->'rows') x),'row contract contains exactly the nine allowed keys');
 perform lvc_sales_test.assert((select sum((x->>'quantity')::bigint)=34 and sum((x->>'estimated_date_units')::bigint)=34 and bool_and(jsonb_typeof(x->'quantity')='number' and (x->>'quantity') ~ '^[0-9]+$') from jsonb_array_elements(r->'rows') x),'row sums match snapshot totals and quantities are JSON integers');
 perform lvc_sales_test.assert((select jsonb_agg(x order by (x->>'quantity')::bigint desc,(x->>'product_name_ar') collate "C",(x->>'product_name_en') collate "C",(x->>'selected_color') collate "C" nulls first,(x->>'selected_size') collate "C" nulls first,(x->>'product_id')::uuid nulls first)=r->'rows' from jsonb_array_elements(r->'rows') x),'rows are deterministically sorted by quantity, names, normalized color/size and UUID');
end $$;

select lvc_sales_test.assert((public.admin_sales_report('2024-02-28','2024-03-05')->>'total_units')::int=245,'inclusive weekly range includes all seven local dates but no non-delivered statuses');
select lvc_sales_test.assert((public.admin_sales_report('2024-02-01','2024-02-29')->>'total_units')::int=147,'leap February monthly range includes first and last day, excludes March midnight');
select lvc_sales_test.assert((public.admin_sales_report('2024-02-28','2024-02-28')->>'total_units')::int=100 and (public.admin_sales_report('2024-03-01','2024-03-01')->>'total_units')::int=100,'instants immediately before and at exclusive end midnight belong to adjacent days');
select lvc_sales_test.assert((public.admin_sales_report('2025-01-01','2025-01-31')-array['generated_at'])=jsonb_build_object('store_name_ar','متجر ترمانيني','timezone','Asia/Damascus','start_date','2025-01-01','end_date','2025-01-31','basis','delivered_at','status','delivered','total_units',0,'total_orders',0,'group_count',0,'estimated_date_units',0,'rows','[]'::jsonb),'sparse empty range returns [] and integer zero totals, never null');
select lvc_sales_test.assert((public.admin_sales_report('2024-01-01','2024-12-31')->>'start_date')='2024-01-01','maximum inclusive 366-day leap-year range is accepted');
select lvc_sales_test.assert((public.admin_sales_report('2023-01-01','2024-01-01')->>'end_date')='2024-01-01','366 calendar dates across a non-leap year are accepted');
select lvc_sales_test.expect_error($q$select public.admin_sales_report(null,'2024-02-29')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-02-29',null)$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report(null,null)$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-03-01','2024-02-29')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-01-01','2025-01-01')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2023-01-01','2024-01-02')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('infinity','infinity')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('-infinity','2024-01-01')$q$,'22023');
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2023-02-29','2023-03-01')$q$,'22008');
set local timezone='Pacific/Auckland';
set local datestyle='German, DMY';
select lvc_sales_test.assert((public.admin_sales_report(date '2024-02-29',date '2024-02-29')-'generated_at')=(select body-'generated_at' from lvc_sales_test.reports where label='day'),'report dates, grouping and boundaries do not depend on caller timezone/DateStyle');
reset timezone;
reset datestyle;
reset role;
select lvc_sales_test.assert((select b.orders_hash=(select md5(jsonb_agg(to_jsonb(o) order by o.id)::text) from public.orders o) and b.items_hash=(select md5(jsonb_agg(to_jsonb(i) order by i.id)::text) from public.order_items i) and b.products_hash=(select md5(jsonb_agg(to_jsonb(p) order by p.id)::text) from public.products p) and b.costs_hash=(select md5(jsonb_agg(to_jsonb(c) order by c.product_id)::text) from public.product_costs c) from sales_before_reports b),'all report calls are read-only: entire order/item/product/cost rows unchanged');

-- Identity checks happen before validation: neither null parameters nor guessed
-- dates can turn a customer/missing JWT into an admin.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000002',true);
set local role authenticated;
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-02-29','2024-02-29')$q$,'forbidden');
select lvc_sales_test.expect_error($q$select public.admin_sales_report(null,null)$q$,'forbidden');
select lvc_sales_test.expect_error($q$update public.orders set delivered_at=now()$q$,'42501');
select lvc_sales_test.expect_error($q$select public._lvc_record_order_delivery()$q$,'42501');
reset role;
select set_config('request.jwt.claim.sub','',true);
set local role authenticated;
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-02-29','2024-02-29')$q$,'forbidden');
reset role;
set local role anon;
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-02-29','2024-02-29')$q$,'42501');
reset role;
-- Even an admin JWT on the anon DB role has no EXECUTE.
select set_config('request.jwt.claim.sub','91000000-0000-0000-0000-000000000001',true);
set local role anon;
select lvc_sales_test.expect_error($q$select public.admin_sales_report('2024-02-29','2024-02-29')$q$,'42501');
reset role;

-- Trigger regressions: inserted fake timestamps/flags are replaced by server
-- values, and direct updates cannot tamper with first-delivery audit fields.
insert into public.orders(id,user_id,status,customer_name,phone,address,delivered_at,delivery_date_estimated)
values(lvc_sales_test.oid(20),'91000000-0000-0000-0000-000000000002','pending','Trigger','123','Local','2000-01-01',true),
 (lvc_sales_test.oid(21),'91000000-0000-0000-0000-000000000002','delivered','Trigger','123','Local','2000-01-01',true);
select lvc_sales_test.assert((select delivered_at is null and not delivery_date_estimated from public.orders where id=lvc_sales_test.oid(20)),'non-delivered privileged insert cannot fabricate delivery fields');
select lvc_sales_test.assert((select delivered_at=now() and not delivery_date_estimated from public.orders where id=lvc_sales_test.oid(21)),'privileged delivered insert is stamped with server now, not client date');
create temp table sales_before_transition as select to_jsonb(o)-array['status','updated_at','delivered_at','delivery_date_estimated'] as body from public.orders o where id=lvc_sales_test.oid(9);
set local role authenticated;
select lvc_sales_test.assert((public.admin_transition_order(lvc_sales_test.oid(9),'delivered')->>'delivered_at')::timestamptz=now(),'existing admin shipped-to-delivered RPC automatically records delivery instant');
reset role;
select lvc_sales_test.assert((select delivered_at=now() and not delivery_date_estimated from public.orders where id=lvc_sales_test.oid(9)),'first status transition records an exact, non-estimated date');
select lvc_sales_test.assert((select to_jsonb(o)-array['status','updated_at','delivered_at','delivery_date_estimated']=(select body from sales_before_transition) from public.orders o where id=lvc_sales_test.oid(9)),'delivery trigger leaves all other financial/customer/order columns unchanged');
update public.orders set delivered_at='1999-01-01',delivery_date_estimated=true,notes='unrelated update' where id=lvc_sales_test.oid(9);
select lvc_sales_test.assert((select delivered_at=now() and not delivery_date_estimated and notes='unrelated update' from public.orders where id=lvc_sales_test.oid(9)),'later updates preserve delivery instant and flag while allowing unrelated changes');
update public.orders set delivered_at=null,delivery_date_estimated=false where id=lvc_sales_test.oid(1);
select lvc_sales_test.assert((select delivered_at='2024-02-28 21:00Z'::timestamptz and delivery_date_estimated from public.orders where id=lvc_sales_test.oid(1)),'legacy estimated timestamp cannot be erased or relabeled as exact');
update public.orders set status='shipped' where id=lvc_sales_test.oid(1);
update public.orders set status='delivered' where id=lvc_sales_test.oid(1);
select lvc_sales_test.assert((select delivered_at='2024-02-28 21:00Z'::timestamptz and delivery_date_estimated from public.orders where id=lvc_sales_test.oid(1)),'even privileged re-delivery preserves the first delivery timestamp');
update public.orders set delivered_at=now(),delivery_date_estimated=true where id=lvc_sales_test.oid(20);
select lvc_sales_test.assert((select delivered_at is null and not delivery_date_estimated from public.orders where id=lvc_sales_test.oid(20)),'date-only update cannot fabricate delivery for an undelivered order');
-- A single item can exceed a 32-bit report SUM across orders. JSON integer
-- aggregation must be exact rather than overflowing or counting the lines.
insert into public.order_items(order_id,product_id,product_name_ar,product_name_en,unit_price,quantity)
values(lvc_sales_test.oid(21),null,'وحدات جديدة','New delivered units',0,1500000000),
 (lvc_sales_test.oid(9),null,'وحدات جديدة','New delivered units',0,1500000000);
set local role authenticated;
do $$ declare r jsonb; x jsonb; d date; begin
 d := (now() at time zone 'Asia/Damascus')::date;
 r := public.admin_sales_report(d,d);
 select value into x from jsonb_array_elements(r->'rows') where value->>'product_name_en'='New delivered units';
 perform lvc_sales_test.assert((x->>'quantity')::bigint=3000000000 and (x->>'order_count')::int=2 and (x->>'estimated_date_units')::int=0,'new deliveries sum integer quantities beyond int32 without being marked estimated');
 perform lvc_sales_test.assert((r->>'total_units')::bigint>=3000000000,'new deliveries appear under their server Damascus calendar date');
end $$;
reset role;
rollback;
