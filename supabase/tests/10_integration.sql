\set ON_ERROR_STOP on
begin;
create schema lvc_test;
create function lvc_test.assert(p_ok boolean,p_label text) returns void language plpgsql as $$
begin if p_ok is distinct from true then raise exception 'ASSERT FAILED: %',p_label; end if; raise notice 'PASS: %',p_label; end $$;
create function lvc_test.expect_error(p_sql text,p_expected text) returns void language plpgsql as $$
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
create function lvc_test.payload(p_name text,p_stock int default 20,p_price numeric default 10,p_sale numeric default 8)
returns jsonb language sql as $$ select jsonb_build_object('category_id',(select id from public.categories where slug='men'),
 'name_ar',p_name,'name_en',p_name,'price',p_price,'sale_price',p_sale,'currency','USD','stock_quantity',p_stock,'is_active',true); $$;
grant usage on schema lvc_test to anon,authenticated;
grant execute on all functions in schema lvc_test to anon,authenticated;

insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values
 ('10000000-0000-0000-0000-000000000001','admin@example.invalid',now(),'{"full_name":"Admin"}'),
 ('10000000-0000-0000-0000-000000000002','a@example.invalid',now(),'{"full_name":"Customer"}'),
 ('10000000-0000-0000-0000-000000000003','b@example.invalid',now(),'{}'),
 ('10000000-0000-0000-0000-000000000004','unverified@example.invalid',null,'{}'),
 ('10000000-0000-0000-0000-000000000005','forged@example.invalid',now(),'{"role":"admin","full_name":"Forged"}');
update public.profiles set role='admin' where id='10000000-0000-0000-0000-000000000001';
select lvc_test.assert((select not is_verified from public.exchange_rates where currency_code='SYP'),'legacy SYP quote is unverified until admin records a daily rate');
select lvc_test.assert((select role='customer' from public.profiles where id='10000000-0000-0000-0000-000000000005'),'metadata cannot create admin');
select lvc_test.assert(not has_table_privilege('authenticated','public.orders','INSERT') and not has_table_privilege('authenticated','public.order_items','UPDATE'),'orders have no direct write grants');
select lvc_test.assert(not has_table_privilege('authenticated','public.exchange_rates','UPDATE') and not has_table_privilege('authenticated','public.exchange_rate_history','INSERT'),'rates are writable only through the audited RPC');
select lvc_test.assert(not has_any_column_privilege('authenticated','public.orders','INSERT'),'stale order column grants removed');
select lvc_test.assert(not has_function_privilege('anon','public.place_order(uuid,jsonb,text,text,text,text,text)','EXECUTE') and not has_function_privilege('anon','public.set_daily_syp_rate(numeric,date)','EXECUTE'),'anon checkout and rate write denied');
select lvc_test.assert(not has_function_privilege('authenticated','public._lvc_release_stock(uuid)','EXECUTE') and not has_function_privilege('anon','public._lvc_order_json(uuid)','EXECUTE'),'helpers not callable');
select lvc_test.assert(not exists(select 1 from pg_policies where schemaname='public' and tablename in ('orders','order_items') and cmd<>'SELECT'),'no order write policies remain');
select lvc_test.assert((select file_size_limit=5242880 and allowed_mime_types=array['image/jpeg','image/png','image/webp'] from storage.buckets where id='product-images'),'bucket limits configured');

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select lvc_test.assert((select count(*)=1 and bool_and(is_published and store_name_ar='متجر ترمانيني' and owner_name_ar is null and phone is null) from public.store_profile),'About page publishes only the provided store name and leaves owner/contact details empty');
set local role anon;
select lvc_test.assert((select count(*)=1 and bool_and(store_name_ar='متجر ترمانيني') from public.store_profile),'anonymous visitors can see the published About-page identity');
select lvc_test.expect_error($q$insert into public.store_contact_links(platform,url) values('instagram','https://www.instagram.com/test')$q$,'42501');
reset role;
savepoint minimal_store_publish;
set local role authenticated;
update public.store_profile set store_name_ar='اسم متجر فقط',is_published=true where id=true;
select lvc_test.assert((select is_published and store_name_ar='اسم متجر فقط' and owner_name_ar is null and phone is null from public.store_profile where id=true),'store profile can publish with store_name_ar alone');
reset role;
rollback to savepoint minimal_store_publish;
set local role authenticated;
update public.store_profile set store_name_ar='متجر تجريبي',owner_name_ar='مالك اختباري',phone='+963 944 123 456',is_published=true where id=true;
insert into public.store_locations(label_ar,address_ar,map_url,is_published)
  values('الفرع التجريبي','عنوان اختباري','https://maps.google.com/?q=33.5,36.3',true);
insert into public.store_contact_links(platform,url,is_published)
  values('instagram','https://www.instagram.com/test/',true);
select lvc_test.assert((select is_published and owner_name_ar='مالك اختباري' from public.store_profile where id=true),'admin can publish complete store owner/contact details');
insert into public.store_about_sections(profile_id,title_ar,title_en,body_ar,body_en,is_published)
 values(true,'قسم منشور للاختبار','Published test section','محتوى منشور','Published body',true),
       (true,'قسم خاص للاختبار','Private test section','محتوى خاص','Private body',false);
with new_location as (
  insert into public.store_locations(label_ar,address_ar,map_url,is_published)
  values('فرع مخفي للاختبار','عنوان الفرع المخفي','https://maps.google.com/?q=33.6,36.4',false)
  returning id
)
insert into public.store_contact_links(location_id,platform,url,is_published)
select id,'instagram','https://www.instagram.com/hidden-branch-test/',true from new_location;
select lvc_test.assert((select count(*)=2 from public.store_about_sections where title_ar in ('قسم منشور للاختبار','قسم خاص للاختبار')) and
                       (select count(*)=1 from public.store_contact_links where url='https://www.instagram.com/hidden-branch-test/' and location_id is not null),
                       'admin can add published/unpublished sections and a contact link for an unpublished branch');
select public.admin_save_product('20000000-0000-0000-0000-000000000001',lvc_test.payload('Base'), '[]','{}');
select public.admin_save_product('20000000-0000-0000-0000-000000000002',lvc_test.payload('Variant',0,20,null),
 '[{"id":"30000000-0000-0000-0000-000000000001","size":"M","color":"Black","stock_quantity":6,"is_active":true},{"id":"30000000-0000-0000-0000-000000000002","size":"L","color":"White","stock_quantity":4,"is_active":true}]',
 array['20000000-0000-0000-0000-000000000002/old.jpg']);
select public.admin_save_product('20000000-0000-0000-0000-000000000003',lvc_test.payload('Archived')||'{"is_active":false}',
 '[{"id":"30000000-0000-0000-0000-000000000003","stock_quantity":4,"is_active":true}]',array['20000000-0000-0000-0000-000000000003/a.jpg']);
select public.admin_save_product('20000000-0000-0000-0000-000000000004',lvc_test.payload('Hidden category'), '[]',array['20000000-0000-0000-0000-000000000004/a.png']);
select public.admin_save_product('20000000-0000-0000-0000-000000000005',lvc_test.payload('Foreign'),
 '[{"id":"30000000-0000-0000-0000-000000000005","stock_quantity":5,"is_active":true}]','{}');
select public.admin_save_product('20000000-0000-0000-0000-000000000007',lvc_test.payload('Literal 50%_off'), '[]','{}');
select lvc_test.assert((select stock_quantity=10 from public.products where id='20000000-0000-0000-0000-000000000002'),'variant aggregate on save');
select lvc_test.expect_error($q$select public.admin_save_product('20000000-0000-0000-0000-000000000001',lvc_test.payload('Bad',20,1.001,null),'[]','{}')$q$,'invalid_input');
select lvc_test.expect_error($q$select public.admin_save_product('20000000-0000-0000-0000-000000000001',lvc_test.payload('Bad')||'{"currency":"EUR"}','[]','{}')$q$,'invalid_input');
select lvc_test.expect_error($q$select public.admin_save_product('20000000-0000-0000-0000-000000000001',lvc_test.payload('Bad'), '[{"id":"30000000-0000-0000-0000-000000000005","stock_quantity":5,"is_active":true}]','{}')$q$,'variant_unavailable');
select lvc_test.expect_error($q$select public.admin_save_product('20000000-0000-0000-0000-000000000001',lvc_test.payload('Bad'),'[]',array['foreign/a.jpg'])$q$,'invalid_image_path');
select lvc_test.expect_error($q$update public.exchange_rates set rate_from_usd=2 where currency_code='USD'$q$,'42501');
reset role;
select lvc_test.expect_error($q$insert into public.products(id,category_id,name_ar,name_en,price,currency,stock_quantity)
 values('20000000-0000-0000-0000-000000000006',(select id from public.categories where slug='men'),'EUR source','EUR source',9,'EUR',20)$q$,'23514');
-- A supported SYP-priced legacy product exercises source-rate conversion.
insert into public.products(id,category_id,name_ar,name_en,price,currency,stock_quantity)
 values('20000000-0000-0000-0000-000000000006',(select id from public.categories where slug='men'),'SYP source','SYP source',100000,'SYP',20);
insert into public.categories(id,slug,name_ar,name_en,is_active) values('40000000-0000-0000-0000-000000000001','kids','Hidden','Hidden',false)
 on conflict(slug) do update set is_active=false;
update public.products set category_id=(select id from public.categories where slug='kids') where id='20000000-0000-0000-0000-000000000004';
set local role anon;
select set_config('request.jwt.claim.sub','',true);
select lvc_test.assert(not exists(select 1 from public.exchange_rates where currency_code not in ('USD','SYP')),'public exchange-rate list is USD/SYP only');
select lvc_test.assert((select count(*)=0 from public.products where id in ('20000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000004')),'anon cannot read archived or inactive category');
select lvc_test.assert((select count(*)=0 from public.product_images where product_id in ('20000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000004')),'images obey product/category visibility');
select lvc_test.assert((select count(*)=0 from public.product_variants where id='30000000-0000-0000-0000-000000000003'),'variants obey product visibility');
select lvc_test.assert((select count(*)=1 from public.search_products('%_',null,-4,10000)),'search treats percent/underscore literally');
select lvc_test.assert(has_function_privilege('anon','public.store_collection_product_ids(text,text,integer,integer)','EXECUTE') and not has_table_privilege('anon','public.product_activity','SELECT'),'public collections expose scoped RPC only, not activity rows');
select lvc_test.assert((select count(*)=1 from public.store_profile),'anonymous visitors can read the published store profile');
select lvc_test.assert((select count(*)=1 from public.store_locations where address_ar='عنوان اختباري'),'anonymous visitors can read published store addresses');
select lvc_test.assert((select count(*)=1 from public.store_contact_links where platform='instagram'),'anonymous visitors can read published social links');
select lvc_test.assert((select count(*)=1 and bool_and(title_ar='قسم منشور للاختبار') from public.store_about_sections),'anonymous visitors see only published about sections for the published profile');
select lvc_test.assert(not exists(select 1 from public.store_contact_links where url='https://www.instagram.com/hidden-branch-test/'),'a published contact link for an unpublished branch remains hidden');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
set local role authenticated;
update public.store_about_sections set body_ar='محتوى معدل',body_en='Updated body' where title_ar='قسم منشور للاختبار';
select lvc_test.assert((select body_ar='محتوى معدل' and body_en='Updated body' from public.store_about_sections where title_ar='قسم منشور للاختبار'),'admin can update an about section');
delete from public.store_about_sections where title_ar='قسم خاص للاختبار';
select lvc_test.assert(not exists(select 1 from public.store_about_sections where title_ar='قسم خاص للاختبار'),'admin can delete an about section');
update public.store_locations set is_published=true where label_ar='فرع مخفي للاختبار';
reset role;
select set_config('request.jwt.claim.sub','',true);
set local role anon;
select lvc_test.assert(exists(select 1 from public.store_contact_links where url='https://www.instagram.com/hidden-branch-test/'),'branch contact link becomes visible after the branch is published');
select lvc_test.assert(exists(select 1 from public.store_collection_product_ids('deals','',0,20) as d(product_id) where d.product_id='20000000-0000-0000-0000-000000000001'),'deals include a genuine price reduction');
select lvc_test.assert(not exists(select 1 from public.store_collection_product_ids('deals','',0,100) as d(product_id) join public.products p on p.id=d.product_id where p.sale_price is null or p.sale_price>=p.price),'deals exclude products without a lower sale price');
select lvc_test.assert(not exists(select 1 from public.store_collection_product_ids('deals','',0,100) as d(product_id) where d.product_id in ('20000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000004')),'deals exclude archived products and products in inactive categories');
select lvc_test.assert((select count(*)=1 from public.store_collection_product_ids('deals','',0,1)),'deals support bounded pagination');
select lvc_test.assert(exists(select 1 from public.store_collection_product_ids('deals','%_',0,20) as d(product_id) where d.product_id='20000000-0000-0000-0000-000000000007'),'collection search treats wildcard characters literally');
select lvc_test.expect_error($q$select * from public.store_collection_product_ids('private','',0,20)$q$,'invalid_input');
select lvc_test.expect_error('select * from public.orders','42501');
select lvc_test.expect_error('select * from public.store_settings','42501');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[]','Name','123456','Address')$q$,'42501');
reset role;

select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
set local role authenticated;
select lvc_test.assert((select count(*)=1 from public.profiles),'customer profile isolation');
with changed as (update public.store_profile set store_name_ar='غير مصرح' where id=true returning 1)
  select lvc_test.assert((select count(*)=0 from changed),'customers cannot edit the public store profile');
select lvc_test.expect_error($q$insert into public.store_locations(label_ar,address_ar) values('موقع غير مصرح','عنوان')$q$,'42501');
select lvc_test.expect_error($q$insert into public.store_about_sections(profile_id,title_ar,body_ar) values(true,'قسم غير مصرح','محتوى')$q$,'42501');
select lvc_test.expect_error($q$insert into public.store_contact_links(platform,url) values('instagram','https://www.instagram.com/customer-forbidden/')$q$,'42501');
with changed as (update public.store_about_sections set body_ar='كتابة العميل' where title_ar='قسم منشور للاختبار' returning 1)
  select lvc_test.assert((select count(*)=0 from changed),'customers cannot update about sections');
with removed as (delete from public.store_about_sections where title_ar='قسم منشور للاختبار' returning 1)
  select lvc_test.assert((select count(*)=0 from removed),'customers cannot delete about sections');
with changed as (update public.store_contact_links set url='https://www.instagram.com/customer-forbidden/' where url='https://www.instagram.com/test/' returning 1)
  select lvc_test.assert((select count(*)=0 from changed),'customers cannot update contact links');
with removed as (delete from public.store_contact_links where url='https://www.instagram.com/test/' returning 1)
  select lvc_test.assert((select count(*)=0 from removed),'customers cannot delete contact links');
select lvc_test.expect_error($q$insert into public.store_contact_links(location_id,platform,url) values((select id from public.store_locations where label_ar='فرع مخفي للاختبار'),'instagram','https://www.instagram.com/customer-forbidden-branch/')$q$,'42501');
with changed as (update public.store_locations set label_ar='تعديل العميل' where label_ar='فرع مخفي للاختبار' returning 1)
  select lvc_test.assert((select count(*)=0 from changed),'customers cannot update store branches');
with removed as (delete from public.store_locations where label_ar='فرع مخفي للاختبار' returning 1)
  select lvc_test.assert((select count(*)=0 from removed),'customers cannot delete store branches');
select lvc_test.assert((select count(*)=0 from public.exchange_rate_history),'daily rate history is hidden from customers');
update public.profiles set full_name='Safe update' where id='10000000-0000-0000-0000-000000000002';
select lvc_test.expect_error($q$update public.profiles set role='admin' where id='10000000-0000-0000-0000-000000000002'$q$,'42501');
select lvc_test.expect_error($q$select public.admin_delete_product('20000000-0000-0000-0000-000000000001')$q$,'forbidden');
select lvc_test.expect_error($q$insert into public.orders(user_id,customer_name,phone,address) values('10000000-0000-0000-0000-000000000002','Forged','12345','Address')$q$,'42501');
select lvc_test.expect_error($q$select public._lvc_order_json(gen_random_uuid())$q$,'42501');
insert into public.favorites(user_id,product_id) values('10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001');
select lvc_test.expect_error($q$update public.favorites set created_at=created_at where user_id='10000000-0000-0000-0000-000000000002' and product_id='20000000-0000-0000-0000-000000000001'$q$,'42501');
select lvc_test.expect_error($q$insert into public.favorites(user_id,product_id) values('10000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000003')$q$,'42501');
select lvc_test.expect_error($q$insert into public.favorites(user_id,product_id) values('10000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001')$q$,'42501');
delete from public.favorites where user_id='10000000-0000-0000-0000-000000000002' and product_id='20000000-0000-0000-0000-000000000001';
select lvc_test.assert(not exists(select 1 from public.favorites where user_id='10000000-0000-0000-0000-000000000002' and product_id='20000000-0000-0000-0000-000000000001'),'customer can remove own favorite');
select lvc_test.expect_error($q$insert into storage.objects(bucket_id,name) values('product-images','20000000-0000-0000-0000-000000000001/a.jpg')$q$,'42501');
select lvc_test.assert((select count(*)=0 from public.storage_cleanup_queue),'cleanup admin only');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"bad","quantity":1}]','Customer','123456','Address')$q$,'invalid_items');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1.5}]','Customer','123456','Address')$q$,'invalid_items');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1,"unit_price":0}]','Customer','123456','Address')$q$,'invalid_items');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),(select jsonb_agg(jsonb_build_object('product_id','20000000-0000-0000-0000-000000000001','quantity',1)) from generate_series(1,101)),'Customer','123456','Address')$q$,'invalid_items');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1},{"product_id":"20000000-0000-0000-0000-000000000001","variant_id":null,"quantity":1}]','Customer','123456','Address')$q$,'duplicate_items');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000002","quantity":1}]','Customer','123456','Address')$q$,'variant_required');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","variant_id":"30000000-0000-0000-0000-000000000005","quantity":1}]','Customer','123456','Address')$q$,'variant_unavailable');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000003","quantity":1}]','Customer','123456','Address')$q$,'product_unavailable');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000006","quantity":1}]','Customer','123456','Address')$q$,'currency_unavailable');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address','','EUR')$q$,'currency_unavailable');
select public.place_order('50000000-0000-0000-0000-000000000001','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":2},{"product_id":"20000000-0000-0000-0000-000000000002","variant_id":"30000000-0000-0000-0000-000000000001","quantity":3}]','Customer','123456','Address');
select lvc_test.assert((select total=76 and subtotal=76 and delivery_fee=0 and exchange_rate=1 and payment_method='cod' and status='pending' from public.orders where request_id='50000000-0000-0000-0000-000000000001'),'server prices, totals and COD');
select lvc_test.assert((select stock_quantity=18 from public.products where id='20000000-0000-0000-0000-000000000001') and (select stock_quantity=7 from public.products where id='20000000-0000-0000-0000-000000000002'),'atomic stock decrement and aggregate');
select lvc_test.assert(public.place_order('50000000-0000-0000-0000-000000000001','[{"product_id":"20000000-0000-0000-0000-000000000002","variant_id":"30000000-0000-0000-0000-000000000001","quantity":3},{"product_id":"20000000-0000-0000-0000-000000000001","variant_id":null,"quantity":2}]','Customer','123456','Address')->>'id'=(select id::text from public.orders where request_id='50000000-0000-0000-0000-000000000001'),'reordered idempotent retry returns same full order');
select lvc_test.expect_error($q$select public.place_order('50000000-0000-0000-0000-000000000001','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":3}]','Customer','123456','Address')$q$,'request_conflict');
select lvc_test.expect_error($q$select public.place_order('50000000-0000-0000-0000-000000000002','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1},{"product_id":"20000000-0000-0000-0000-000000000002","variant_id":"30000000-0000-0000-0000-000000000001","quantity":999}]','Customer','123456','Address')$q$,'insufficient_stock');
select lvc_test.assert((select stock_quantity=18 from public.products where id='20000000-0000-0000-0000-000000000001') and not exists(select 1 from public.orders where request_id='50000000-0000-0000-0000-000000000002'),'failed multiline checkout rolls back all writes');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
select lvc_test.assert((select count(*)=0 from public.orders) and (select count(*)=0 from public.order_items) and (select count(*)=0 from public.favorites),'customer B cannot read customer A data');
select lvc_test.expect_error($q$select public.cancel_order((public.place_order('50000000-0000-0000-0000-000000000001','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":21}]','Customer','123456','Address')->>'id')::uuid)$q$,'insufficient_stock');
-- Capture A order via postgres, then use B identity to test cancellation without leaking it.
reset role;
do $$ declare v_id uuid; begin
 select id into v_id from public.orders where request_id='50000000-0000-0000-0000-000000000001';
 perform set_config('lvc_test.order_id',v_id::text,true);
end $$;
set local role authenticated;
select lvc_test.expect_error('select public.cancel_order('||quote_literal(current_setting('lvc_test.order_id'))||'::uuid)','order_not_found');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select public.cancel_order(current_setting('lvc_test.order_id')::uuid);
select lvc_test.assert((select stock_quantity=20 from public.products where id='20000000-0000-0000-0000-000000000001') and (select stock_quantity=10 from public.products where id='20000000-0000-0000-0000-000000000002'),'cancel restores each original stock target once');
select lvc_test.expect_error('select public.cancel_order('||quote_literal(current_setting('lvc_test.order_id'))||'::uuid)','invalid_transition');
select lvc_test.assert((select stock_quantity=20 from public.products where id='20000000-0000-0000-0000-000000000001'),'second cancellation cannot restore twice');
select public.place_order('50000000-0000-0000-0000-000000000003','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":2}]','Customer','123456','Address');
select set_config('lvc_test.next_id',(select id::text from public.orders where request_id='50000000-0000-0000-0000-000000000003'),true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select public.admin_transition_order(current_setting('lvc_test.next_id')::uuid,'confirmed');
select lvc_test.expect_error('select public.admin_transition_order('||quote_literal(current_setting('lvc_test.next_id'))||'::uuid,''pending'')','invalid_transition');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select lvc_test.expect_error('select public.cancel_order('||quote_literal(current_setting('lvc_test.next_id'))||'::uuid)','invalid_transition');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select public.admin_transition_order(current_setting('lvc_test.next_id')::uuid,'processing');
select public.admin_transition_order(current_setting('lvc_test.next_id')::uuid,'shipped');
select lvc_test.expect_error('select public.admin_transition_order('||quote_literal(current_setting('lvc_test.next_id'))||'::uuid,''cancelled'')','invalid_transition');
select public.admin_transition_order(current_setting('lvc_test.next_id')::uuid,'delivered');
select lvc_test.expect_error('select public.admin_transition_order('||quote_literal(current_setting('lvc_test.next_id'))||'::uuid,''cancelled'')','invalid_transition');
select lvc_test.assert((select stock_quantity=18 from public.products where id='20000000-0000-0000-0000-000000000001'),'delivery does not restore stock');

-- Archive an ordered variant; cancellation must still restore the archived row.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select public.place_order('50000000-0000-0000-0000-000000000004','[{"product_id":"20000000-0000-0000-0000-000000000002","variant_id":"30000000-0000-0000-0000-000000000001","quantity":2}]','Customer','123456','Address');
select set_config('lvc_test.variant_order',(select id::text from public.orders where request_id='50000000-0000-0000-0000-000000000004'),true);
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select lvc_test.expect_error($q$select public.admin_delete_product('20000000-0000-0000-0000-000000000002')$q$,'product_has_unsettled_orders');
insert into storage.objects(bucket_id,name) values('product-images','20000000-0000-0000-0000-000000000002/old.jpg');
with deleted as (delete from storage.objects where name='20000000-0000-0000-0000-000000000002/old.jpg' returning *)
 select lvc_test.assert((select count(*)=0 from deleted),'referenced image cannot be removed');
select public.admin_save_product('20000000-0000-0000-0000-000000000002',lvc_test.payload('Renamed',5,20,null),'[]',array['20000000-0000-0000-0000-000000000002/new.png']);
select lvc_test.assert((select not is_active and stock_quantity=4 from public.product_variants where id='30000000-0000-0000-0000-000000000001'),'omitted variant archived, not deleted');
select lvc_test.assert(exists(select 1 from public.storage_cleanup_queue where path='20000000-0000-0000-0000-000000000002/old.jpg'),'removed image enqueued atomically');
with deleted as (delete from storage.objects where name='20000000-0000-0000-0000-000000000002/old.jpg' returning *)
 select lvc_test.assert((select count(*)=1 from deleted),'unreferenced image removal allowed');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select public.cancel_order(current_setting('lvc_test.variant_order')::uuid);
select lvc_test.assert((select product_name_en='Variant' and selected_size='M' and selected_color='Black' from public.order_items where order_id=current_setting('lvc_test.variant_order')::uuid),'ordered name/size/color snapshots immutable');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select lvc_test.assert((select stock_quantity=6 from public.product_variants where id='30000000-0000-0000-0000-000000000001'),'archived variant stock restored');
select lvc_test.assert(public.admin_delete_product('20000000-0000-0000-0000-000000000002')=array['20000000-0000-0000-0000-000000000002/new.png'],'delete returns paths and queues cleanup');
select lvc_test.assert((select product_id is null and variant_id is null and product_name_en='Variant' from public.order_items where order_id=current_setting('lvc_test.variant_order')::uuid),'settled deletion retains snapshots and clears FKs');

update public.store_settings set accepting_orders=false where id=true;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address')$q$,'orders_closed');
select lvc_test.assert(public.place_order('50000000-0000-0000-0000-000000000003','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":2}]','Customer','123456','Address')->>'status'='delivered','closed store still permits idempotent result');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
update public.store_settings set accepting_orders=true,delivery_fee_usd=2.5 where id=true;
select lvc_test.expect_error($q$select public.set_daily_syp_rate(0,(now() at time zone 'Asia/Damascus')::date)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.set_daily_syp_rate(10000,(now() at time zone 'Asia/Damascus')::date+1)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.set_daily_syp_rate(10000000000,(now() at time zone 'Asia/Damascus')::date)$q$,'invalid_input');
select public.set_daily_syp_rate(9999999999.99,(now() at time zone 'Asia/Damascus')::date-1);
select public.set_daily_syp_rate(9000,(now() at time zone 'Asia/Damascus')::date-1);
select lvc_test.assert((select rate_date=(now() at time zone 'Asia/Damascus')::date-1 and is_verified from public.exchange_rates where currency_code='SYP'),'historical quote stored but not current');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address','','EUR')$q$,'currency_unavailable');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000006","quantity":1}]','Customer','123456','Address')$q$,'currency_unavailable');
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address','','SYP')$q$,'currency_unavailable');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
select public.set_daily_syp_rate(10000,(now() at time zone 'Asia/Damascus')::date);
select lvc_test.assert((select count(*)=2 from public.exchange_rate_history where currency_code='SYP'),'each dated rate is retained in history');
select lvc_test.assert((select rate_date=(now() at time zone 'Asia/Damascus')::date and is_verified and rate_from_usd=10000 from public.exchange_rates where currency_code='SYP'),'today rate becomes the active verified quote');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select lvc_test.expect_error($q$select public.set_daily_syp_rate(11000,(now() at time zone 'Asia/Damascus')::date)$q$,'forbidden');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
select lvc_test.assert((public.place_order('50000000-0000-0000-0000-000000000005','[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address','','SYP')->>'total')::numeric=105000,'SYP conversion includes discounted unit price and USD delivery fee');
select lvc_test.assert((select exchange_rate=10000 and currency='SYP' from public.orders where request_id='50000000-0000-0000-0000-000000000005'),'order stores the exact SYP rate snapshot');
select lvc_test.assert((public.place_order('50000000-0000-0000-0000-000000000006','[{"product_id":"20000000-0000-0000-0000-000000000006","quantity":1}]','Customer','123456','Address')->>'subtotal')::numeric=10,'today SYP source rate converts to USD');
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000004',true);
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address')$q$,'account_unverified');
select set_config('request.jwt.claim.sub','',true);
select lvc_test.expect_error($q$select public.place_order(gen_random_uuid(),'[{"product_id":"20000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Address')$q$,'auth_required');
reset role;

-- Existing-user/order preservation test, only present in the migration database.
do $$ declare v_order uuid; begin
  if exists(select 1 from public.products where id='90000000-0000-0000-0000-000000000001') then
    perform lvc_test.assert((select stock_quantity=50 and name_en='Preserved legacy product' from public.products where id='90000000-0000-0000-0000-000000000001'),'migration preserves legacy product');
    perform lvc_test.assert((select role='customer' and full_name='Preserved legacy user' from public.profiles where id='90000000-0000-0000-0000-000000000002'),'migration preserves legacy profile');
    perform set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
    select id into v_order from public.orders where user_id='90000000-0000-0000-0000-000000000002';
    perform public.cancel_order(v_order);
    perform lvc_test.assert((select stock_quantity=50 from public.products where id='90000000-0000-0000-0000-000000000001'),'legacy cancellation does not invent stock restoration');
  end if;
end $$;

-- Market analytics: users can submit minimal events; only admins can read the aggregate/feed.
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
set local role authenticated;
select public.track_product_activity('20000000-0000-0000-0000-000000000001','view',1);
select public.track_product_activity('20000000-0000-0000-0000-000000000001','cart_added',2);
select lvc_test.assert(exists(select 1 from public.store_collection_product_ids('trending','',0,20) as t(product_id) where t.product_id='20000000-0000-0000-0000-000000000001'),'trending ranks a product with recent activity');
select lvc_test.assert(not exists(select 1 from public.store_collection_product_ids('trending','',0,100) as t(product_id) where t.product_id in ('20000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000004')),'trending excludes archived products and inactive categories');
select lvc_test.expect_error($q$select public.track_product_activity('20000000-0000-0000-0000-000000000001','favorite_added',1)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.track_product_activity(null::uuid,'view',1)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.track_product_activity('20000000-0000-0000-0000-000000000001',null::text,1)$q$,'invalid_input');
select lvc_test.expect_error($q$select * from public.product_activity$q$,'42501');
select lvc_test.expect_error($q$select public.admin_market_insights(30,0,40)$q$,'forbidden');
reset role;
select set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
set local role authenticated;
select lvc_test.assert((select count(*)=2 from public.exchange_rate_history),'administrator can read dated SYP history');
select lvc_test.assert((public.admin_market_insights(0,0,50)->'summary'->>'views')::int=1,'admin sees product views');
select lvc_test.assert((public.admin_market_insights(0,0,50)->'summary'->>'cart_adds')::int=2,'admin sees cart quantity');
select lvc_test.assert((public.admin_market_insights(0,0,50)->'summary'->>'likes')::int>=1,'favorite insert trigger records likes');
select lvc_test.assert((public.admin_market_insights(0,0,50)->'summary'->>'orders')::int>=1,'admin sees purchase requests');
select lvc_test.assert(exists(select 1 from jsonb_array_elements(public.admin_market_insights(0,0,50)->'activity') as x(event) where x.event->>'event_type'='order_placed'),'activity feed includes historical purchase requests');
select lvc_test.assert(not exists(select 1 from jsonb_array_elements(public.admin_market_insights(0,0,50)->'activity') as x(event) where x.event ? 'user_id' or x.event ? 'phone' or x.event ? 'address'),'activity feed excludes personal data');
select lvc_test.assert(jsonb_array_length(public.admin_market_insights(0,0,1)->'activity')=1 and (public.admin_market_insights(0,0,1)->>'has_more')::boolean,'activity feed is paginated');
select lvc_test.expect_error($q$select public.admin_market_insights(14,0,40)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.admin_market_insights(null,0,40)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.admin_market_insights(30,null,40)$q$,'invalid_input');
select lvc_test.expect_error($q$select public.admin_market_insights(30,0,null)$q$,'invalid_input');
reset role;
rollback;
