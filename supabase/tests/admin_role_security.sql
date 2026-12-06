-- Verifies 202612060100_secure_clinician_admin_role.sql. Synthetic data only.
-- On a disposable database:
--   1. psql -f supabase/tests/admin_role_seed.sql
--   2. apply supabase/migrations/202612060100_secure_clinician_admin_role.sql
--   3. psql -v ON_ERROR_STOP=1 -f supabase/tests/admin_role_security.sql
-- Everything below rolls back.
begin;

create temporary table verify_result(check_name text) on commit drop;
grant all on verify_result to authenticated, anon;

-- Existing admins were copied into app_metadata; nobody else was.
do $$
begin
  if (select count(*) from auth.users where raw_app_meta_data ->> 'role' = 'admin') <> 2 then
    raise exception 'Expected exactly the two existing admins in app_metadata';
  end if;
  if exists (select 1 from auth.users
             where email in ('synthetic-nurse@example.invalid', 'synthetic-mother@example.invalid')
               and raw_app_meta_data ? 'role') then
    raise exception 'A non-admin was given an app_metadata role';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- A normal clinician cannot escalate or touch other accounts.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-00000000000c', true);
set local role authenticated;
do $$
declare
  changed integer;
begin
  if public.current_clinician_is_admin() then
    raise exception 'A clinician is an admin';
  end if;

  begin
    update public."user" set role = 'admin' where id = 'a0000000-0000-0000-0000-00000000000c';
    raise exception 'A clinician set their own role to admin';
  exception when insufficient_privilege then null;
  end;
  begin
    update public."user" set role = 'Mother' where id = 'a0000000-0000-0000-0000-00000000000c';
    raise exception 'A clinician changed their own role';
  exception when insufficient_privilege then null;
  end;
  begin
    update public."user" set uid = 'a0000000-0000-0000-0000-00000000000a'
    where id = 'a0000000-0000-0000-0000-00000000000c';
    raise exception 'A clinician moved their row to another account';
  exception when insufficient_privilege then null;
  end;

  update public."user" set display_name = 'Changed' where id = 'a0000000-0000-0000-0000-00000000000d';
  get diagnostics changed = row_count;
  if changed <> 0 then raise exception 'A clinician edited another account'; end if;
  update public."user" set role = 'admin' where id <> 'a0000000-0000-0000-0000-00000000000c';
  get diagnostics changed = row_count;
  if changed <> 0 then raise exception 'A clinician changed another account''s role'; end if;

  if (select count(*) from public."user") <> 1 then
    raise exception 'A clinician can read other accounts';
  end if;

  update public."user" set display_name = 'Synthetic Nurse' where id = 'a0000000-0000-0000-0000-00000000000c';
  get diagnostics changed = row_count;
  if changed <> 1 then raise exception 'A clinician cannot edit their own profile'; end if;

  begin
    insert into public."user" (id, uid, role) values ('forged', 'a0000000-0000-0000-0000-00000000000d', 'clinician');
    raise exception 'A clinician created a row for another account';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public."user" (id, uid, role) values ('forged-admin', 'a0000000-0000-0000-0000-00000000000c', 'admin');
    raise exception 'A clinician created an admin row';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public."user" where id = 'a0000000-0000-0000-0000-00000000000c';
    raise exception 'A clinician deleted an account row';
  exception when insufficient_privilege then null;
  end;
  begin
    update auth.users set raw_app_meta_data = '{"role":"admin"}'
    where id = 'a0000000-0000-0000-0000-00000000000c';
    raise exception 'A clinician wrote app_metadata';
  exception when insufficient_privilege then null;
  end;

  -- Admin-only data stays closed.
  if exists (select 1 from public.clinician_services) then
    raise exception 'A clinician can read the admin service catalogue';
  end if;
  if exists (select 1 from public.appointments where id = 'TEST_APPT_OTHER') then
    raise exception 'A clinician can read another clinician''s appointment';
  end if;
  if (select count(*) from public.doctor) <> 1 then
    raise exception 'A clinician can manage other doctors';
  end if;

  -- Clinicians keep Hemonix.
  if not exists (select 1 from public.hemonix_screening_results where record_id = 'TEST_HEMONIX') then
    raise exception 'A clinician lost Hemonix read access';
  end if;
  insert into public.hemonix_screening_results (record_id, patient_id, patient_name, severity)
  values ('TEST_HEMONIX_2', 'TEST_PATIENT', 'Synthetic Patient', 'none');
end;
$$;
reset role;

-- ---------------------------------------------------------------------------
-- A new mother account sets its own role once at sign-up, and no further.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-00000000000e', true);
set local role authenticated;
do $$
begin
  update public."user" set role = 'Mother' where id = 'a0000000-0000-0000-0000-00000000000e';
  if (select role from public."user" where id = 'a0000000-0000-0000-0000-00000000000e') <> 'Mother' then
    raise exception 'Patient creation can no longer set role Mother';
  end if;
  begin
    update public."user" set role = 'clinician' where id = 'a0000000-0000-0000-0000-00000000000e';
    raise exception 'A mother changed her role';
  exception when insufficient_privilege then null;
  end;
  -- Not a clinician: no Hemonix.
  if exists (select 1 from public.hemonix_screening_results) then
    raise exception 'A non-clinician account can read Hemonix results';
  end if;
  begin
    insert into public.hemonix_screening_results (record_id, patient_id, patient_name, severity)
    values ('TEST_HEMONIX_3', 'TEST_PATIENT', 'Synthetic Patient', 'none');
    raise exception 'A non-clinician account wrote a Hemonix result';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Existing admins keep their admin flows (matched by id and by legacy uid).
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-00000000000b', true);
set local role authenticated;
do $$
begin
  if not public.current_clinician_is_admin() then
    raise exception 'A legacy-format admin lost admin access';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-00000000000a', true);
set local role authenticated;
do $$
declare
  changed integer;
begin
  if not public.current_clinician_is_admin() then
    raise exception 'An existing admin lost admin access';
  end if;
  if (select count(*) from public."user") < 5 then
    raise exception 'An admin cannot read account rows';
  end if;
  if not exists (select 1 from public.clinician_services where external_service_id = 'TEST_SERVICE') then
    raise exception 'An admin cannot read the service catalogue';
  end if;
  update public.clinician_services set name = 'Synthetic service (edited)'
  where external_service_id = 'TEST_SERVICE';
  get diagnostics changed = row_count;
  if changed <> 1 then raise exception 'An admin cannot manage the service catalogue'; end if;
  if not exists (select 1 from public.appointments where id = 'TEST_APPT_OTHER') then
    raise exception 'An admin cannot see appointments';
  end if;
  update public.doctor set name = 'Synthetic Other (edited)' where id = 'TEST_DOC_OTHER';
  get diagnostics changed = row_count;
  if changed <> 1 then raise exception 'An admin cannot manage doctors'; end if;
  if not exists (select 1 from public.hemonix_screening_results) then
    raise exception 'An admin cannot read Hemonix results';
  end if;
  -- Even an admin cannot hand out admin through public."user".
  begin
    update public."user" set role = 'admin' where id = 'a0000000-0000-0000-0000-00000000000a';
    update public."user" set role = 'admin' where id = 'a0000000-0000-0000-0000-00000000000c';
    get diagnostics changed = row_count;
    if changed <> 0 then raise exception 'An admin changed another account''s role row'; end if;
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Anonymous callers get nothing.
set local role anon;
do $$
begin
  begin
    perform 1 from public."user";
    raise exception 'anon can read accounts';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.hemonix_screening_results;
    raise exception 'anon can read Hemonix results';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.hemonix_screening_results (record_id, patient_id, patient_name, severity)
    values ('TEST_HEMONIX_4', 'TEST_PATIENT', 'Synthetic Patient', 'none');
    raise exception 'anon can write Hemonix results';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.current_clinician_is_admin();
    raise exception 'anon can call the admin check';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- The service role can still manage roles (dashboard / admin tooling).
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
update public."user" set role = 'admin' where id = 'a0000000-0000-0000-0000-00000000000d';
reset role;

select 'admin_role_security verification passed' as result;
rollback;
