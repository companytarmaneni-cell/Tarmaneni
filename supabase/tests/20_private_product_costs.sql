-- LOCAL ONLY: executed by run_private_product_costs.py after the legacy suite.
\set ON_ERROR_STOP on
begin;
create schema lvc_cost_test;
create function lvc_cost_test.assert(p_ok boolean,p_label text) returns void language plpgsql as $$
begin if p_ok is distinct from true then raise exception 'ASSERT FAILED: %',p_label; end if; raise notice 'PASS: %',p_label; end $$;
create function lvc_cost_test.expect_error(p_sql text,p_expected text) returns void language plpgsql as $$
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
create function lvc_cost_test.pid(p_n integer) returns uuid language sql immutable as $$
  select ('82000000-0000-0000-0000-'||lpad(p_n::text,12,'0'))::uuid;
$$;
create function lvc_cost_test.save(p_n integer,p_payload jsonb,p_variants jsonb default '[]',p_paths text[] default '{}')
returns uuid language sql as $$ select public.admin_save_product(lvc_cost_test.pid(p_n),p_payload,p_variants,p_paths); $$;
grant usage on schema lvc_cost_test to anon,authenticated;
grant execute on all functions in schema lvc_cost_test to anon,authenticated;

insert into auth.users(id,email_confirmed_at) values
 ('81000000-0000-0000-0000-000000000001',now()),('81000000-0000-0000-0000-000000000002',now());
update public.profiles set role='admin' where id='81000000-0000-0000-0000-000000000001';
select lvc_cost_test.assert(not exists(select 1 from pg_attribute where attrelid='public.products'::regclass and attnum>0 and not attisdropped and attname in ('cost_price','cost_currency')),'cost is never a products column');
select lvc_cost_test.assert(has_table_privilege('authenticated','public.product_costs','SELECT') and not has_table_privilege('anon','public.product_costs','SELECT'),'only authenticated has table SELECT permission');
select lvc_cost_test.assert(not has_table_privilege('authenticated','public.product_costs','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') and not has_any_column_privilege('authenticated','public.product_costs','INSERT,UPDATE,REFERENCES'),'no client table or column cost writes');
select lvc_cost_test.assert((select count(*)=1 and bool_and(cmd='SELECT' and roles=array['authenticated']::name[]) from pg_policies where schemaname='public' and tablename='product_costs'),'cost table has only the authenticated SELECT policy');
select lvc_cost_test.assert((select relrowsecurity from pg_class where oid='public.product_costs'::regclass),'cost RLS is enabled');
select lvc_cost_test.assert((select count(*)=1 and bool_and(is_active and name_ar='عام' and name_en='General') from public.categories where slug='general'),'General is seeded explicitly, active and bilingual');

select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',true);
set local role authenticated;
select lvc_cost_test.save(1,'{"name_ar":"  منتج بسيط  ","price":12.50,"cost_price":4.25}');
select lvc_cost_test.assert((select p.name_ar='منتج بسيط' and p.name_en=p.name_ar and p.stock_quantity=0 and p.is_active and p.currency='USD' and p.sale_price is null and p.sku is null and c.slug='general' from public.products p join public.categories c on c.id=p.category_id where p.id=lvc_cost_test.pid(1)),'Arabic-only sparse save fills both names and General/stock/active/USD defaults');
select lvc_cost_test.assert((select cost_price=4.25 and currency='USD' and updated_at is not null from public.product_costs where product_id=lvc_cost_test.pid(1)),'admin reads private normalized USD cost');
select lvc_cost_test.save(2,'{"name_en":"English only","name_ar":null,"price":0,"category_id":null,"stock_quantity":null,"sale_price":null,"description_ar":null,"sku":null}');
select lvc_cost_test.assert((select name_ar='English only' and name_en=name_ar and stock_quantity=0 and price=0 from public.products where id=lvc_cost_test.pid(2)) and not exists(select 1 from public.product_costs where product_id=lvc_cost_test.pid(2)),'English-only save handles null stock/category and omitted cost creates no row');
select lvc_cost_test.save(3,'{"name_ar":"عربي","name_en":"English","price":10,"sale_price":8,"currency":"USD","sku":" SKU-3 ","stock_quantity":9,"is_active":false,"description_ar":"وصف","cost_price":9999999999.99}');
select lvc_cost_test.assert((select name_ar='عربي' and name_en='English' and stock_quantity=9 and not is_active and sku='SKU-3' and sale_price=8 from public.products where id=lvc_cost_test.pid(3)) and (select cost_price=9999999999.99 from public.product_costs where product_id=lvc_cost_test.pid(3)),'optional descriptors and independent cost upper bound are supported');
select lvc_cost_test.save(4,'{"name_en":"Blank other","name_ar":"   ","price":1,"cost_price":0}');
select lvc_cost_test.save(5,jsonb_build_object('name_ar',repeat('ن',200),'price',9999999999.99,'cost_price',null));
select lvc_cost_test.assert((select name_ar=name_en from public.products where id=lvc_cost_test.pid(4)) and (select length(name_en)=200 from public.products where id=lvc_cost_test.pid(5)) and (select cost_price=0 from public.product_costs where product_id=lvc_cost_test.pid(4)) and (select cost_price is null from public.product_costs where product_id=lvc_cost_test.pid(5)),'blank name fallback, 200-character name, price maximum, zero/null cost are accepted');

-- Every rejected payload is tested against the same absent ID; no partial product is allowed.
do $$ declare v jsonb; begin
  for v in select value from jsonb_array_elements('[
    {"price":1},{"name_ar":" ","name_en":null,"price":1},
    {"name_en":"\t\r\n","price":1},
    {"name_en":42,"price":1},{"name_ar":[],"name_en":"Valid","price":1},
    {"name_en":"Bad","category_id":"not-a-uuid","price":1},
    {"name_en":"Bad","currency":"EUR","price":1},{"name_en":"Bad","currency":"SYP","price":1},{"name_en":"Bad","currency":null,"price":1},
    {"name_en":"Bad"},{"name_en":"Bad","price":null},{"name_en":"Bad","price":"1"},
    {"name_en":"Bad","price":-1},{"name_en":"Bad","price":10000000000},{"name_en":"Bad","price":1.001},
    {"name_en":"Bad","price":1,"sale_price":2},{"name_en":"Bad","price":1,"sale_price":"NaN"},
    {"name_en":"Bad","price":1,"cost_price":"NaN"},{"name_en":"Bad","price":1,"cost_price":"Infinity"},
    {"name_en":"Bad","price":1,"cost_price":"4.25"},{"name_en":"Bad","price":1,"cost_price":-0.01},
    {"name_en":"Bad","price":1,"cost_price":10000000000},{"name_en":"Bad","price":1,"cost_price":0.001},
    {"name_en":"Bad","price":1,"cost_price":{}},{"name_en":"Bad","price":1,"cost_price":true},
    {"name_en":"Bad","price":1,"stock_quantity":-1},{"name_en":"Bad","price":1,"stock_quantity":"0"},
    {"name_en":"Bad","price":1,"stock_quantity":1000000001},{"name_en":"Bad","price":1,"stock_quantity":1.1},
    {"name_en":"Bad","price":1,"is_active":null},{"name_en":"Bad","price":1,"is_active":"true"},
    {"name_en":"Bad","price":1,"description_ar":{}},{"name_en":"Bad","price":1,"sku":[]},
    {"name_en":"Bad","price":1,"cost_currency":"SYP"}
  ]') loop
    perform lvc_cost_test.expect_error(format('select lvc_cost_test.save(99,%L::jsonb)',v::text),'invalid_input');
  end loop;
  perform lvc_cost_test.expect_error(format('select lvc_cost_test.save(99,%L::jsonb)',jsonb_build_object('name_en',repeat('x',201),'price',1)::text),'invalid_input');
end $$;
select lvc_cost_test.assert(not exists(select 1 from public.products where id=lvc_cost_test.pid(99)),'invalid payloads never insert partial products');

-- Updates: the absence/presence of cost_price, not its truthiness, controls writes.
select lvc_cost_test.save(1,'{"name_en":"Updated without cost","price":15,"is_active":false}');
select lvc_cost_test.assert((select cost_price=4.25 from public.product_costs where product_id=lvc_cost_test.pid(1)),'omitted cost preserves existing value even on archive save');
select lvc_cost_test.save(1,'{"name_en":"Updated with cost","price":15,"cost_price":6.75}');
select lvc_cost_test.assert((select cost_price=6.75 from public.product_costs where product_id=lvc_cost_test.pid(1)),'present cost replaces previous value');
select lvc_cost_test.save(1,'{"name_en":"Cleared cost","price":15,"cost_price":null}');
select lvc_cost_test.assert((select cost_price is null and currency='USD' from public.product_costs where product_id=lvc_cost_test.pid(1)),'explicit null clears private cost');
select lvc_cost_test.save(1,'{"name_en":"Private cost fixture","price":15,"sale_price":12,"stock_quantity":8,"cost_price":5}',
 '[{"id":"83000000-0000-0000-0000-000000000001","size":"M","stock_quantity":8,"is_active":true}]',
 array['82000000-0000-0000-0000-000000000001/original.jpg']);

-- SQL joins/subqueries model PostgREST nested relations: customers get no child rows.
select lvc_cost_test.assert((select jsonb_array_length(coalesce((select jsonb_agg(to_jsonb(c)) from public.product_costs c where c.product_id=p.id),'[]'))=1 from public.products p where p.id=lvc_cost_test.pid(1)),'admin nested relation can read private cost');
select lvc_cost_test.expect_error($q$insert into public.product_costs(product_id,cost_price) values(lvc_cost_test.pid(2),1)$q$,'42501');
select lvc_cost_test.expect_error($q$update public.product_costs set cost_price=1 where product_id=lvc_cost_test.pid(1)$q$,'42501');
select lvc_cost_test.expect_error($q$delete from public.product_costs where product_id=lvc_cost_test.pid(1)$q$,'42501');
reset role;
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000002',true);
set local role authenticated;
select lvc_cost_test.assert(not exists(select 1 from public.product_costs),'customer direct read returns no private cost rows');
select lvc_cost_test.assert((select coalesce((select jsonb_agg(to_jsonb(c)) from public.product_costs c where c.product_id=p.id),'[]')='[]'::jsonb from public.products p where p.id=lvc_cost_test.pid(1)),'customer nested product relation exposes no costs');
select lvc_cost_test.assert((select c.product_id is null from public.products p left join public.product_costs c on c.product_id=p.id where p.id=lvc_cost_test.pid(1)),'customer left-join nested cost is empty');
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(1,'{"name_en":"Forbidden","price":1,"cost_price":1}')$q$,'forbidden');
select lvc_cost_test.expect_error($q$update public.product_costs set cost_price=1$q$,'42501');
select lvc_cost_test.assert((select count(*)=1 and bool_and(not (to_jsonb(p) ? 'cost_price') and not (to_jsonb(p) ? 'product_costs')) from public.search_products('Private cost fixture',null,0,20) p),'public search result has no cost keys');
select lvc_cost_test.assert(exists(select 1 from public.search_products('Private cost fixture',(select id from public.categories where slug='general'),0,20)),'General products work with existing category/search filters');
select lvc_cost_test.assert(exists(select 1 from public.store_collection_product_ids('deals','Private cost fixture',0,20) p where p=lvc_cost_test.pid(1)),'General products work with existing deal collections');
select lvc_cost_test.assert(not (public.place_order('84000000-0000-0000-0000-000000000001',
 '[{"product_id":"82000000-0000-0000-0000-000000000001","variant_id":"83000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Local test address')::text like '%cost_price%'),'checkout result exposes no private costs');
select lvc_cost_test.assert((select total=12 and currency='USD' from public.orders where request_id='84000000-0000-0000-0000-000000000001'),'checkout still uses unchanged public USD sale price');
select public.cancel_order((select id from public.orders where request_id='84000000-0000-0000-0000-000000000001'));
reset role;
select set_config('request.jwt.claim.sub','',true);
set local role anon;
select lvc_cost_test.expect_error('select * from public.product_costs','42501');
select lvc_cost_test.expect_error($q$select p.id,(select jsonb_agg(to_jsonb(c)) from public.product_costs c where c.product_id=p.id) from public.products p$q$,'42501');
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(1,'{"name_en":"Forbidden","price":1,"cost_price":1}')$q$,'42501');
select lvc_cost_test.assert((select count(*)=1 and bool_and(not (to_jsonb(p) ? 'cost_price')) from public.search_products('Private cost fixture',null,0,20) p),'anonymous public search remains available without costs');
reset role;

-- A failure AFTER cost/product/variant/cleanup writes must roll back all of them.
create function lvc_cost_test.fail_image() returns trigger language plpgsql as $$
begin if new.storage_path like '%/rollback.jpg' then raise exception 'test_image_failure'; end if; return new; end $$;
create trigger cost_test_fail_image before insert on public.product_images for each row execute function lvc_cost_test.fail_image();
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',true);
set local role authenticated;
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(1,'{"name_en":"Must roll back","price":99,"stock_quantity":99,"cost_price":99}',
 '[{"id":"83000000-0000-0000-0000-000000000001","stock_quantity":3,"is_active":true}]',
 array['82000000-0000-0000-0000-000000000001/rollback.jpg'])$q$,'test_image_failure');
select lvc_cost_test.assert((select name_en='Private cost fixture' and price=15 and stock_quantity=8 from public.products where id=lvc_cost_test.pid(1)) and (select cost_price=5 from public.product_costs where product_id=lvc_cost_test.pid(1)),'late failure rolls back normal product and private cost changes together');
select lvc_cost_test.assert((select stock_quantity=8 and size='M' from public.product_variants where id='83000000-0000-0000-0000-000000000001') and (select count(*)=1 and bool_and(storage_path like '%/original.jpg') from public.product_images where product_id=lvc_cost_test.pid(1)) and not exists(select 1 from public.storage_cleanup_queue where path like '82000000-%'),'late failure restores variants/images and rolls back cleanup queue writes');
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(77,'{"name_en":"Failed new","price":1,"cost_price":1}','[]',array['82000000-0000-0000-0000-000000000077/rollback.jpg'])$q$,'test_image_failure');
select lvc_cost_test.assert(not exists(select 1 from public.products where id=lvc_cost_test.pid(77)) and not exists(select 1 from public.product_costs where product_id=lvc_cost_test.pid(77)),'failed new save leaves neither product nor private cost row');
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(1,'{"name_en":"Bad image","price":1,"cost_price":1}','[]',array['foreign/a.jpg'])$q$,'invalid_image_path');
select lvc_cost_test.assert((select cost_price=5 from public.product_costs where product_id=lvc_cost_test.pid(1)),'invalid image does not alter private cost');

-- Hidden General is respected rather than silently reactivated or replaced.
update public.categories set is_active=false where slug='general';
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(88,'{"name_en":"Hidden default","price":1}')$q$,'category_unavailable');
update public.categories set is_active=true where slug='general';
select lvc_cost_test.save(6,jsonb_build_object('name_en','Explicit category','category_id',(select id from public.categories where slug='men'),'price',1));
select lvc_cost_test.assert((select c.slug='men' from public.products p join public.categories c on c.id=p.category_id where p.id=lvc_cost_test.pid(6)),'explicit category is not changed to General');
select public.admin_delete_product(lvc_cost_test.pid(4));
select lvc_cost_test.assert(not exists(select 1 from public.product_costs where product_id=lvc_cost_test.pid(4)),'product delete cascades to private costs');
reset role;
select lvc_cost_test.expect_error($q$insert into public.product_costs(product_id,cost_price) values(lvc_cost_test.pid(2),'NaN')$q$,'23514');
select lvc_cost_test.expect_error($q$insert into public.product_costs(product_id,cost_price) values(lvc_cost_test.pid(2),-1)$q$,'23514');
select lvc_cost_test.expect_error($q$insert into public.product_costs(product_id,cost_price,currency) values(lvc_cost_test.pid(2),1,'SYP')$q$,'23514');

-- Preserve the original reservation/aggregate caps, even on sparse saves.
set local role authenticated;
select lvc_cost_test.save(8,'{"name_en":"Reserved base","price":1,"stock_quantity":1,"cost_price":2}');
reset role;
insert into public.orders(id,user_id,status,customer_name,phone,address,inventory_managed)
 values('84000000-0000-0000-0000-000000000002','81000000-0000-0000-0000-000000000002','pending','Customer','123456','Local address',true);
insert into public.order_items(order_id,product_id,product_name_ar,product_name_en,unit_price,quantity)
 values('84000000-0000-0000-0000-000000000002',lvc_cost_test.pid(8),'Reserved base','Reserved base',1,1500000000);
set local role authenticated;
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(8,'{"name_en":"Too much reserved","price":1,"stock_quantity":1000000000,"cost_price":3}')$q$,'invalid_stock');
select lvc_cost_test.assert((select stock_quantity=1 and name_en='Reserved base' from public.products where id=lvc_cost_test.pid(8)) and (select cost_price=2 from public.product_costs where product_id=lvc_cost_test.pid(8)),'outstanding reservations still protect cancellation capacity without partial cost changes');
select lvc_cost_test.expect_error($q$select lvc_cost_test.save(78,'{"name_en":"Aggregate overflow","price":1,"cost_price":1}',
 '[{"stock_quantity":800000000,"is_active":true},{"stock_quantity":800000000,"is_active":true},{"stock_quantity":800000000,"is_active":true}]')$q$,'invalid_stock');
select lvc_cost_test.assert(not exists(select 1 from public.products where id=lvc_cost_test.pid(78)) and not exists(select 1 from public.product_variants where product_id=lvc_cost_test.pid(78)),'active-variant aggregate overflow still rolls back the whole save');

-- The replacement save must not clear the demo flag or bypass its order trigger.
select lvc_cost_test.assert(public.admin_seed_demo_data()=6,'demo catalog remains seedable after private-cost migration');
select set_config('lvc_cost_test.demo_id',(select id::text from public.products where is_demo order by id limit 1),true);
select public.admin_save_product(current_setting('lvc_cost_test.demo_id')::uuid,'{"name_en":"Demo edited","price":5,"stock_quantity":2,"cost_price":3}','[]','{}');
select lvc_cost_test.assert((select is_demo from public.products where id=current_setting('lvc_cost_test.demo_id')::uuid),'sparse admin save retains existing demo flag');
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000002',true);
select lvc_cost_test.expect_error(format('select public.place_order(gen_random_uuid(),%L::jsonb,''Customer'',''123456'',''Local test address'')',
 jsonb_build_array(jsonb_build_object('product_id',current_setting('lvc_cost_test.demo_id'),'quantity',1))::text),'demo_product_unavailable');
select set_config('request.jwt.claim.sub','81000000-0000-0000-0000-000000000001',true);
select lvc_cost_test.assert(public.admin_delete_demo_data()=6,'demo bulk deletion remains available');
select lvc_cost_test.assert(not exists(select 1 from public.products where is_demo),'demo bulk deletion removes all demo rows');
select lvc_cost_test.assert(not exists(select 1 from public.product_costs where product_id=current_setting('lvc_cost_test.demo_id')::uuid),'demo deletion cascades to private costs');
reset role;
rollback;
