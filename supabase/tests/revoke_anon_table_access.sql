-- Run after 202612120006 on a disposable/local database. Rolled back.
begin;
do $$
declare n int;
begin
  select count(*) into n
  from information_schema.role_table_grants
  where grantee = 'anon' and table_schema = 'public';
  if n > 0 then raise exception 'anon still has % table grants in public', n; end if;
  if has_function_privilege('anon', 'public.claim_service_catalog_sync_jobs(integer, text)', 'execute')
     or has_function_privilege('authenticated', 'public.claim_service_catalog_sync_jobs(integer, text)', 'execute') then
    raise exception 'claim_service_catalog_sync_jobs is still callable by app users';
  end if;
  if not has_function_privilege('service_role', 'public.claim_service_catalog_sync_jobs(integer, text)', 'execute') then
    raise exception 'the worker lost claim_service_catalog_sync_jobs';
  end if;
  if not has_table_privilege('authenticated', 'public.mother', 'select') then
    raise exception 'signed-in clinicians lost access to mother';
  end if;
end $$;
set local role anon;
do $$
begin
  perform 1 from public.mother limit 1;
  raise exception 'anon could query mother';
exception when insufficient_privilege then null;
end $$;
reset role;
select 'revoke_anon_table_access: ok';
rollback;
