-- LVC TARMANI: USD/SYP-only currency support with administrator-entered daily SYP rates.
-- Apply after 202612010001_market_analytics.sql on an existing database.
-- Preserves historic orders and product prices; unsupported legacy products are archived for review.
begin;

alter table public.exchange_rates
  add column if not exists rate_date date;
update public.exchange_rates
set rate_date = (updated_at at time zone 'Asia/Damascus')::date
where rate_date is null;
alter table public.exchange_rates alter column rate_date
  set default ((now() at time zone 'Asia/Damascus')::date);
alter table public.exchange_rates alter column rate_date set not null;

-- Keep legacy quote rows for historical foreign keys, but remove unsupported rates from the store.
update public.exchange_rates
set is_active = false, is_verified = false
where currency_code not in ('USD','SYP');
update public.exchange_rates
set rate_from_usd = 1, is_active = true, is_verified = true,
    rate_date = (now() at time zone 'Asia/Damascus')::date
where currency_code = 'USD';
insert into public.exchange_rates
  (currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol,is_active,is_verified,rate_date)
values ('SYP','ليرة سورية','Syrian Pound',1,'ل.س',true,false,
        (now() at time zone 'Asia/Damascus')::date)
on conflict (currency_code) do nothing;
update public.exchange_rates set is_active = true where currency_code = 'SYP';

-- Existing product prices and historical orders are not re-denominated.
-- Hide products priced in retired currencies until the administrator reviews and reprices them.
update public.products
set is_active = false, updated_at = now()
where currency not in ('USD','SYP') and is_active;
do $$ begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.products'::regclass
      and conname = 'products_supported_currency'
  ) then
    alter table public.products add constraint products_supported_currency
      check (currency in ('USD','SYP')) not valid;
  end if;
end $$;

-- Preferences are not financial records: reset only unsupported saved preferences to USD.
update public.profiles
set preferred_currency = 'USD'
where upper(btrim(preferred_currency)) not in ('USD','SYP');
do $$ begin
  if not exists (
    select 1 from pg_catalog.pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_supported_currency'
  ) then
    alter table public.profiles add constraint profiles_supported_currency
      check (preferred_currency in ('USD','SYP')) not valid;
  end if;
end $$;

create table if not exists public.exchange_rate_history (
  currency_code text not null default 'SYP' check (currency_code = 'SYP'),
  rate_date date not null,
  rate_from_usd numeric(18,8) not null check (rate_from_usd > 0),
  recorded_by uuid references public.profiles(id) on delete set null,
  recorded_at timestamptz not null default now(),
  primary key (currency_code, rate_date)
);
alter table public.exchange_rate_history owner to postgres;
alter table public.exchange_rate_history enable row level security;
revoke all privileges on table public.exchange_rate_history from public,anon,authenticated;
grant select on public.exchange_rate_history to authenticated;
drop policy if exists lvc_exchange_rate_history_admin_read on public.exchange_rate_history;
create policy lvc_exchange_rate_history_admin_read
  on public.exchange_rate_history for select to authenticated
  using ((select public.is_admin()));

-- Do not trust a legacy SYP quote until it is represented in the admin-entered daily history.
update public.exchange_rates r
set is_verified = false
where r.currency_code = 'SYP'
  and not exists (
    select 1 from public.exchange_rate_history h
    where h.currency_code = 'SYP'
      and h.rate_date = r.rate_date
      and h.rate_from_usd = r.rate_from_usd
      and h.rate_date <= (now() at time zone 'Asia/Damascus')::date
  );

-- The only client write path records a dated history row and updates the active quote atomically.
create or replace function public.set_daily_syp_rate(p_rate_from_usd numeric,p_rate_date date)
returns void language plpgsql security definer set search_path=''
as $$
declare
  v_today date := (now() at time zone 'Asia/Damascus')::date;
  v_live_rate numeric(18,8);
  v_live_date date;
begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  if p_rate_from_usd is null or p_rate_from_usd <= 0
     or p_rate_from_usd > 9999999999.99
     or p_rate_date is null or p_rate_date > v_today then
    raise exception 'invalid_input';
  end if;

  insert into public.exchange_rate_history
    (currency_code,rate_date,rate_from_usd,recorded_by,recorded_at)
  values ('SYP',p_rate_date,round(p_rate_from_usd,8),auth.uid(),now())
  on conflict (currency_code,rate_date) do update
    set rate_from_usd = excluded.rate_from_usd,
        recorded_by = excluded.recorded_by,
        recorded_at = excluded.recorded_at;

  select h.rate_from_usd,h.rate_date into v_live_rate,v_live_date
  from public.exchange_rate_history h
  where h.currency_code = 'SYP' and h.rate_date <= v_today
  order by h.rate_date desc limit 1;
  if v_live_rate is null then raise exception 'currency_unavailable'; end if;

  update public.exchange_rates
  set rate_from_usd = v_live_rate,
      rate_date = v_live_date,
      is_active = true,
      is_verified = true,
      updated_at = now()
  where currency_code = 'SYP';
  if not found then
    insert into public.exchange_rates
      (currency_code,currency_name_ar,currency_name_en,rate_from_usd,symbol,
       is_active,is_verified,updated_at,rate_date)
    values ('SYP','ليرة سورية','Syrian Pound',v_live_rate,'ل.س',true,true,now(),v_live_date);
  end if;
end $$;
alter function public.set_daily_syp_rate(numeric,date) owner to postgres;
revoke all privileges on function public.set_daily_syp_rate(numeric,date) from public,anon,authenticated;
grant execute on function public.set_daily_syp_rate(numeric,date) to authenticated;

-- Keep quote writes on the audited RPC only. RLS protects reads; the table is not directly writable by clients.
drop policy if exists lvc_rates_admin on public.exchange_rates;
revoke insert,update,delete on public.exchange_rates from public,anon,authenticated;

-- Runs inside place_order's transaction before insertion. It also validates SYP source-price products.
create or replace function public._lvc_require_supported_order_currency()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  v_today date := (now() at time zone 'Asia/Damascus')::date;
  v_needs_syp boolean := false;
  v_source_currency text;
  v_rate_active boolean;
  v_rate_verified boolean;
  v_rate_amount numeric;
  v_rate_updated_at timestamptz;
  v_rate_date date;
begin
  if new.currency not in ('USD','SYP') then raise exception 'currency_unavailable'; end if;
  v_needs_syp := new.currency = 'SYP';

  if new.request_payload is not null
     and pg_catalog.jsonb_typeof(new.request_payload->'items') = 'array' then
    for v_source_currency in
      select distinct p.currency
      from pg_catalog.jsonb_array_elements(new.request_payload->'items') as items(item)
      join public.products p on p.id = (items.item->>'product_id')::uuid
    loop
      if v_source_currency not in ('USD','SYP') then
        raise exception 'currency_unavailable';
      end if;
      if v_source_currency = 'SYP' then v_needs_syp := true; end if;
    end loop;
  end if;

  if v_needs_syp then
    select r.is_active,r.is_verified,r.rate_from_usd,r.updated_at,r.rate_date
      into v_rate_active,v_rate_verified,v_rate_amount,v_rate_updated_at,v_rate_date
    from public.exchange_rates r
    where r.currency_code = 'SYP'
    for share;
    if not found or v_rate_active is distinct from true
       or v_rate_verified is distinct from true or v_rate_amount is null
       or v_rate_amount <= 0 or v_rate_date is distinct from v_today
       or v_rate_updated_at is null
       or v_rate_updated_at < now() - interval '24 hours'
       or v_rate_updated_at > now() then
      raise exception 'currency_unavailable';
    end if;
  end if;
  return new;
end $$;
alter function public._lvc_require_supported_order_currency() owner to postgres;
revoke all privileges on function public._lvc_require_supported_order_currency() from public,anon,authenticated;
drop trigger if exists lvc_supported_order_currency on public.orders;
create trigger lvc_supported_order_currency
  before insert on public.orders
  for each row execute function public._lvc_require_supported_order_currency();

comment on column public.exchange_rates.rate_date is 'Market-effective date in Asia/Damascus; SYP checkout requires today’s verified rate.';
comment on table public.exchange_rate_history is 'Admin-entered daily SYP rate history; edits replace only that date and never rewrite historic orders.';
comment on function public.set_daily_syp_rate(numeric,date) is 'Admin-only atomic RPC that records a dated SYP quote and refreshes the current quote.';

commit;
