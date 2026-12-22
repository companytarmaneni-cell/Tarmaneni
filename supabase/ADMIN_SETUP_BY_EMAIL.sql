-- Run in the Supabase SQL Editor as the project database owner.
-- Replace the placeholder with the email of an EXISTING, verified Auth user.
-- This script changes only public.profiles.role; never put a password or API key here.
-- For upgrades, apply the migration before running this script.

do $lvc_admin_setup$
declare
  v_email text := lower(btrim('REPLACE_WITH_VERIFIED_ADMIN_EMAIL'));
  v_id uuid;
begin
  if v_email in ('', 'replace_with_verified_admin_email')
     or position('@' in v_email) = 0 then
    raise exception 'Replace the email placeholder with an existing verified Auth email';
  end if;

  select u.id into v_id
  from auth.users as u
  where lower(u.email) = v_email
    and (u.email_confirmed_at is not null or u.phone_confirmed_at is not null);

  if v_id is null then
    raise exception 'No existing verified Auth account found for the supplied email';
  end if;

  update public.profiles
  set role = 'admin'
  where id = v_id;

  if not found then
    raise exception 'Profile row not found; apply the schema or migration first';
  end if;

  raise notice 'Admin role assigned to % (user id %)', v_email, v_id;
end
$lvc_admin_setup$;
