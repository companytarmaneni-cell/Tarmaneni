-- LOCAL ONLY: runner applies to v1.2.7 before the sales migration.
-- Fresh-install path temporarily disables only the delivery trigger to simulate
-- old rows, then reruns the migration. Never run fixtures in a real project.
\set ON_ERROR_STOP on
insert into auth.users(id,email_confirmed_at) values
 ('91000000-0000-0000-0000-000000000001',now()),
 ('91000000-0000-0000-0000-000000000002',now());
update public.profiles set role='admin' where id='91000000-0000-0000-0000-000000000001';
insert into public.products(id,category_id,name_ar,name_en,price,stock_quantity) values
 ('92000000-0000-0000-0000-000000000001',(select id from public.categories where slug='general'),'الاسم الحالي','Current renamed product',10,50),
 ('92000000-0000-0000-0000-000000000002',(select id from public.categories where slug='general'),'منتج آخر','Other current product',20,10),
 ('92000000-0000-0000-0000-000000000003',(select id from public.categories where slug='general'),'سيحذف','Will be deleted',30,5);
insert into public.product_variants(id,product_id,size,color,stock_quantity)
values('92500000-0000-0000-0000-000000000001','92000000-0000-0000-0000-000000000001','CURRENT-SIZE','CURRENT-COLOR',50);
insert into public.product_costs(product_id,cost_price) values('92000000-0000-0000-0000-000000000001',7.25);
-- The old standard schema declares updated_at NOT NULL, but an older/customized
-- deployment may not. Relax ONLY the isolated test database to exercise fallback.
alter table public.orders alter column updated_at drop not null;
insert into public.orders(id,user_id,status,customer_name,phone,address,subtotal,delivery_fee,total,currency,created_at,updated_at)
select ('93000000-0000-0000-0000-'||lpad(n::text,12,'0'))::uuid,
 '91000000-0000-0000-0000-000000000002',status,'SECRET CUSTOMER','SECRET PHONE','SECRET ADDRESS',12.25,2.75,15,'USD',
 case when n=10 then '2024-02-29 09:00Z'::timestamptz else '2024-01-01 12:00Z'::timestamptz end,stamp
from (values
 (1,'delivered','2024-02-28 21:00:00Z'::timestamptz),
 (2,'delivered','2024-02-29 20:59:59.999999Z'::timestamptz),
 (3,'delivered','2024-02-28 20:59:59.999999Z'::timestamptz),
 (4,'delivered','2024-02-29 21:00:00Z'::timestamptz),
 (5,'cancelled','2024-02-29 10:00Z'::timestamptz),
 (6,'pending','2024-02-29 10:00Z'::timestamptz),
 (7,'confirmed','2024-02-29 10:00Z'::timestamptz),
 (8,'processing','2024-02-29 10:00Z'::timestamptz),
 (9,'shipped','2024-02-29 10:00Z'::timestamptz),
 (10,'delivered',null::timestamptz),
 (11,'delivered','2024-03-03 10:00Z'::timestamptz),
 (12,'delivered','2024-02-01 10:00Z'::timestamptz)
) fixture(n,status,stamp);
insert into public.order_items(order_id,product_id,variant_id,product_name_ar,product_name_en,unit_price,quantity,selected_color,selected_size)
select ('93000000-0000-0000-0000-'||lpad(o::text,12,'0'))::uuid,
 ('92000000-0000-0000-0000-'||lpad(p::text,12,'0'))::uuid,
 case when p=1 then '92500000-0000-0000-0000-000000000001'::uuid else null end,
 ar,en,1,q,color,size
from (values
 (1,1,'قميص','Shirt',2,'Red','M'),
 (1,1,'قميص','Shirt',3,E' \tRed\n ',E' M\t'),
 (1,1,'قميص','Shirt',4,'Red','L'),
 (1,1,'قميص','Shirt',1,'Blue','M'),
 (1,1,'قميص','Shirt',2,null,null),
 (1,1,'قميص','Shirt',3,'',E' \t\n'),
 (1,1,'قميص قديم','Shirt v2',1,'Red','M'),
 (1,1,'قميص','Shirt legacy EN',1,'Red','M'),
 (1,2,'قميص','Shirt',2,'Red','M'),
 (1,3,'محذوف','Deleted snapshot',6,null,null),
 (2,1,'قميص','Shirt',7,'Red','M'),
 (3,1,'قميص','Shirt',100,'Red','M'),
 (4,1,'قميص','Shirt',100,'Red','M'),
 (5,1,'قميص','Shirt',100,'Red','M'),
 (6,1,'قميص','Shirt',100,'Red','M'),
 (7,1,'قميص','Shirt',100,'Red','M'),
 (8,1,'قميص','Shirt',100,'Red','M'),
 (9,1,'قميص','Shirt',100,'Red','M'),
 (10,1,'قميص','Shirt',2,'Red','M'),
 (11,1,'قميص','Shirt',11,'Red','M'),
 (12,1,'قميص','Shirt',13,'Red','M')
) fixture(o,p,ar,en,q,color,size);
delete from public.products where id='92000000-0000-0000-0000-000000000003';
