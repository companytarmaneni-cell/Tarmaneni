\set ON_ERROR_STOP on
insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
values('90000000-0000-0000-0000-000000000002','legacy@example.invalid',now(),'{"full_name":"Preserved legacy user"}');
insert into public.products(id,category_id,name_ar,name_en,price,stock_quantity)
values('90000000-0000-0000-0000-000000000001',(select id from public.categories where slug='men'),'منتج قديم','Preserved legacy product',12.50,50);
insert into public.products(id,category_id,name_ar,name_en,price,currency,stock_quantity)
values('90000000-0000-0000-0000-000000000004',(select id from public.categories where slug='men'),'سعر قديم باليورو','Legacy EUR product',9,'EUR',8);
insert into public.orders(id,user_id,customer_name,phone,address,subtotal,total)
values('90000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000002','Legacy','123456','Legacy address',25,25);
insert into public.order_items(order_id,product_id,product_name_ar,product_name_en,unit_price,quantity)
values('90000000-0000-0000-0000-000000000003','90000000-0000-0000-0000-000000000001','منتج قديم','Preserved legacy product',12.50,2);
-- Simulate stale Supabase auto-grants and project policies, not just the original names.
grant all on all tables in schema public to anon,authenticated;
grant insert(customer_name),update(status) on public.orders to authenticated;
create policy stale_permissive_order_write on public.orders for all to authenticated using(true) with check(true);
create policy stale_permissive_image_read on public.product_images for select to anon using(true);
