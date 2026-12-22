-- LOCAL ONLY: final-state SYP-only assertions; run only in disposable PostgreSQL databases.
\set ON_ERROR_STOP on
begin;
create schema lvc_syp_test;
create function lvc_syp_test.assert(p_ok boolean,p_label text) returns void language plpgsql as $$
begin if p_ok is distinct from true then raise exception 'ASSERT FAILED: %',p_label; end if; raise notice 'PASS: %',p_label; end $$;
create function lvc_syp_test.expect_error(p_sql text,p_expected text) returns void language plpgsql as $$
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
grant usage on schema lvc_syp_test to anon,authenticated;
grant execute on all functions in schema lvc_syp_test to anon,authenticated;

select lvc_syp_test.assert(to_regclass('public.exchange_rates') is null and to_regclass('public.exchange_rate_history') is null
  and to_regprocedure('public.set_daily_syp_rate(numeric,date)') is null,'FX tables and daily-rate RPC are absent');
select lvc_syp_test.assert(not exists(select 1 from pg_attribute where attrelid='public.products'::regclass and attnum>0 and not attisdropped and attname='currency')
  and not exists(select 1 from pg_attribute where attrelid='public.product_costs'::regclass and attnum>0 and not attisdropped and attname='currency')
  and not exists(select 1 from pg_attribute where attrelid='public.store_settings'::regclass and attnum>0 and not attisdropped and attname in ('delivery_fee_usd','delivery_fee_syp')),
  'FX fields and delivery-fee settings are absent from active tables');
select lvc_syp_test.assert((select accepting_orders from public.store_settings where id=true),
  'order acceptance setting remains available without a delivery-fee setting');
select lvc_syp_test.assert(not has_table_privilege('authenticated','public.orders','INSERT')
  and not has_table_privilege('authenticated','public.order_items','INSERT'),
  'clients cannot create orders or order items directly');
select lvc_syp_test.assert(has_table_privilege('authenticated','public.product_costs','SELECT')
  and not has_table_privilege('anon','public.product_costs','SELECT')
  and not has_table_privilege('authenticated','public.product_costs','INSERT,UPDATE,DELETE'),
  'private product costs remain admin-readable and not client-writable');

insert into auth.users(id,email,email_confirmed_at) values
 ('61000000-0000-0000-0000-000000000001','syp-admin@example.invalid',now()),
 ('61000000-0000-0000-0000-000000000002','syp-customer@example.invalid',now());
update public.profiles set role='admin' where id='61000000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.sub','61000000-0000-0000-0000-000000000001',true);
set local role authenticated;
select lvc_syp_test.assert(public.admin_sales_report(
  (now() at time zone 'Asia/Damascus')::date,(now() at time zone 'Asia/Damascus')::date) is not null,
  'sales report RPC remains callable on the final SYP schema');
select public.admin_save_product('62000000-0000-0000-0000-000000000001',
  jsonb_build_object('category_id',(select id from public.categories where slug='men'),
    'name_ar','ليرة مباشرة','name_en','Direct SYP','price',1000,'sale_price',750,
    'stock_quantity',5,'is_active',true,'cost_price',400),
  '[]'::jsonb,'{}'::text[]);
select lvc_syp_test.assert((select price=1000 and sale_price=750 and stock_quantity=5 from public.products where id='62000000-0000-0000-0000-000000000001'),
  'admin product save stores direct SYP base and sale prices unchanged');
select lvc_syp_test.assert((select cost_price=400 from public.product_costs where product_id='62000000-0000-0000-0000-000000000001'),
  'admin product save stores the private cost directly in SYP');
select lvc_syp_test.expect_error($q$select public.admin_save_product('62000000-0000-0000-0000-000000000002',
  '{"name_en":"Currency key","price":1,"currency":"SYP"}'::jsonb,'[]','{}')$q$,'invalid_input');
reset role;

select set_config('request.jwt.claim.sub','61000000-0000-0000-0000-000000000002',true);
set local role authenticated;
select lvc_syp_test.assert(not exists(select 1 from public.product_costs where product_id='62000000-0000-0000-0000-000000000001'),
  'customer RLS cannot read product costs');
select lvc_syp_test.expect_error($q$insert into public.product_costs(product_id,cost_price) values('62000000-0000-0000-0000-000000000001',2)$q$,'42501');
select lvc_syp_test.expect_error($q$select public.admin_save_product('62000000-0000-0000-0000-000000000003','{"name_en":"No","price":1}'::jsonb,'[]','{}')$q$,'forbidden');
select lvc_syp_test.expect_error($q$insert into public.orders(user_id,customer_name,phone,address) values('61000000-0000-0000-0000-000000000002','Forged','123456','Some address')$q$,'42501');
select lvc_syp_test.expect_error($q$select public.place_order('63000000-0000-0000-0000-000000000001',
  '[{"product_id":"62000000-0000-0000-0000-000000000001","quantity":1}]','Customer','123456','Test address','','USD')$q$,'currency_unavailable');
select public.place_order('63000000-0000-0000-0000-000000000002',
  '[{"product_id":"62000000-0000-0000-0000-000000000001","quantity":2}]','Customer','123456','Test address');
select lvc_syp_test.assert((select currency='SYP' and exchange_rate=1 and subtotal=1500 and delivery_fee=0 and total=1500
  and payment_method='cod' and inventory_managed and status='pending'
  from public.orders where request_id='63000000-0000-0000-0000-000000000002'),
  'checkout accepts without fee configuration; SYP total contains products only and delivery is zero');
select lvc_syp_test.assert((select source_currency='SYP' and source_exchange_rate=1 and unit_price=750 and quantity=2
  from public.order_items where order_id=(select id from public.orders where request_id='63000000-0000-0000-0000-000000000002')),
  'new order item stores direct SYP unit-price and identity-rate snapshots');
select lvc_syp_test.assert((select stock_quantity=3 from public.products where id='62000000-0000-0000-0000-000000000001'),
  'successful SYP checkout deducts stock once');
select public.place_order('63000000-0000-0000-0000-000000000002',
  '[{"product_id":"62000000-0000-0000-0000-000000000001","quantity":2}]','Customer','123456','Test address');
select lvc_syp_test.assert((select stock_quantity=3 from public.products where id='62000000-0000-0000-0000-000000000001')
  and (select count(*)=1 and min(source_currency)='SYP' and min(source_exchange_rate)=1
    from public.order_items where order_id=(select id from public.orders where request_id='63000000-0000-0000-0000-000000000002')),
  'idempotent retry leaves inventory and snapshots unchanged');
select lvc_syp_test.expect_error($q$select public.place_order('63000000-0000-0000-0000-000000000003',
  '[{"product_id":"62000000-0000-0000-0000-000000000001","quantity":4}]','Customer','123456','Test address')$q$,'insufficient_stock');
select lvc_syp_test.assert(not exists(select 1 from public.orders where request_id='63000000-0000-0000-0000-000000000003')
  and (select stock_quantity=3 from public.products where id='62000000-0000-0000-0000-000000000001'),
  'insufficient stock rejects atomically without an order or stock change');
reset role;

select set_config('request.jwt.claim.sub','61000000-0000-0000-0000-000000000001',true);
set local role authenticated;
select lvc_syp_test.assert((select count(*)=1 from public.product_costs where product_id='62000000-0000-0000-0000-000000000001'),
  'admin RLS can read private product cost');
reset role;
select lvc_syp_test.expect_error($q$insert into public.orders(id,user_id,customer_name,phone,address,currency,exchange_rate)
  values(gen_random_uuid(),'61000000-0000-0000-0000-000000000001','Direct','123456','Test address','USD',1)$q$,'currency_unavailable');
rollback;
