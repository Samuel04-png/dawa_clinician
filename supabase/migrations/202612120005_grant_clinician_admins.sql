-- Grant DawaClinician admin to three existing accounts, as Samuel asked on
-- 12 Dec 2026. Accounts are matched by auth user id; nothing is created,
-- deleted or reset, and passwords are untouched. Admin comes only from
-- app_metadata.role (see 202612060100_secure_clinician_admin_role.sql).
-- public."user".role is kept in step for screens that still read it.
begin;

do $$
declare
  ids uuid[] := array[
    'fe2ce7a9-346f-4e50-a747-d5431569327c',
    '303c7390-dd1a-4e0f-a910-21b30bec10ca',
    '3ea566eb-5464-46a6-aa25-50dd575a2088'
  ]::uuid[];
  found_count int;
begin
  select count(*) into found_count from auth.users where id = any(ids);
  if found_count <> 3 then
    raise exception 'Expected 3 existing accounts, found %', found_count;
  end if;

  update auth.users
  set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"role": "admin"}'::jsonb,
      updated_at = now()
  where id = any(ids);

  update public."user" u
  set role = 'admin'
  where (u.id = any(array(select i::text from unnest(ids) i))
         or u.uid = any(array(select i::text from unnest(ids) i)))
    and lower(coalesce(u.role, '')) <> 'admin';
end $$;

commit;
