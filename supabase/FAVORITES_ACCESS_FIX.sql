-- Run once in the Supabase SQL Editor as the project owner if the live database
-- has older favorites policies. Every signed-in account can manage only its own
-- favorites. UPDATE is intentionally not granted; the app inserts, not upserts.
begin;

do $$
begin
  if to_regclass('public.favorites') is null then
    raise exception 'public.favorites does not exist; apply the store schema first';
  end if;
end
$$;

alter table public.favorites enable row level security;

-- Remove stale/overlapping policies so an older admin-wide policy cannot expose
-- another customer's favorites. The three replacement policies are owner-only.
do $$
declare
  v_policy record;
begin
  for v_policy in
    select policyname
    from pg_catalog.pg_policies
    where schemaname = 'public' and tablename = 'favorites'
  loop
    execute format('drop policy %I on public.favorites', v_policy.policyname);
  end loop;
end
$$;

revoke all privileges on table public.favorites from public, anon, authenticated;
-- Remove any independently granted column-level permissions as well.
do $$
declare
  v_col text;
begin
  for v_col in
    select a.attname
    from pg_catalog.pg_attribute a
    where a.attrelid = pg_catalog.to_regclass('public.favorites')
      and a.attnum > 0 and not a.attisdropped
  loop
    execute format(
      'revoke select (%1$I), insert (%1$I), update (%1$I), references (%1$I) on public.favorites from public, anon, authenticated',
      v_col
    );
  end loop;
end
$$;

grant usage on schema public to authenticated;
grant select, insert, delete on table public.favorites to authenticated;

create policy lvc_favorites_read on public.favorites
  for select to authenticated
  using (user_id = (select auth.uid()));

create policy lvc_favorites_insert on public.favorites
  for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1
      from public.products p
      join public.categories c on c.id = p.category_id
      where p.id = product_id and p.is_active and c.is_active
    )
  );

create policy lvc_favorites_delete on public.favorites
  for delete to authenticated
  using (user_id = (select auth.uid()));

commit;
