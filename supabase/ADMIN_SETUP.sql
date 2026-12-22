-- Execute only as postgres in Supabase SQL Editor, never in Flutter.
-- First set session configuration lvc.admin_user_id to an EXISTING auth.users UUID.
-- With no configured ID this script fails safely and changes nothing.
begin;
do $$
declare v_id uuid := nullif(current_setting('lvc.admin_user_id',true),'')::uuid;
begin
  if v_id is null then raise exception 'Set lvc.admin_user_id to the existing administrator auth.users UUID first'; end if;
  if not exists(select 1 from auth.users where id=v_id and (email_confirmed_at is not null or phone_confirmed_at is not null)) then
    raise exception 'Administrator must be an existing verified account';
  end if;
  update public.profiles set role='admin' where id=v_id;
  if not found then raise exception 'Administrator profile not found'; end if;
end $$;
select id,full_name,role from public.profiles where id=nullif(current_setting('lvc.admin_user_id',true),'')::uuid;
commit;
