-- Transactional verification for 202612070001_clinic_scoped_access.sql.
-- Run as the database owner on a local or disposable database built from the
-- production schema plus all migrations:
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/clinic_scoped_access.sql
-- Synthetic identities only; everything is rolled back.
begin;

insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', v.id::uuid, 'authenticated', 'authenticated', v.email,
       v.meta::jsonb, now(), now()
from (values
  ('a7000000-0000-0000-0000-00000000000a', 'nurse-a@example.invalid', '{}'),
  ('a7000000-0000-0000-0000-00000000000b', 'nurse-b@example.invalid', '{}'),
  ('a7000000-0000-0000-0000-00000000000c', 'nurse-c@example.invalid', '{}'),
  ('a7000000-0000-0000-0000-0000000000ad', 'admin@example.invalid', '{"role":"admin"}'),
  ('a7000000-0000-0000-0000-0000000000d0', 'officer@example.invalid', '{}')
) v(id, email, meta);
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'a7000000-0000-0000-0000-000000000099',
        'authenticated', 'authenticated', 'no-clinic@example.invalid', now(), now());

insert into public.clinic (id, name, district) values
  ('TEST_CLINIC_A', 'Synthetic Clinic A', 'Lusaka'),
  ('TEST_CLINIC_B', 'Synthetic Clinic B', 'Lusaka'),
  ('TEST_CLINIC_C', 'Synthetic Clinic C', 'Kitwe');
insert into public.doctor (id, name, auth_user_id, clinic_id) values
  ('TEST_DOC_A', 'Synthetic Nurse A', 'a7000000-0000-0000-0000-00000000000a', 'TEST_CLINIC_A'),
  ('TEST_DOC_B', 'Synthetic Nurse B', 'a7000000-0000-0000-0000-00000000000b', 'TEST_CLINIC_B'),
  ('TEST_DOC_C', 'Synthetic Nurse C', 'a7000000-0000-0000-0000-00000000000c', 'TEST_CLINIC_C'),
  ('TEST_DOC_N', 'Synthetic Nurse N', 'a7000000-0000-0000-0000-000000000099', null);
insert into public.district_officers (user_id, district)
values ('a7000000-0000-0000-0000-0000000000d0', 'Lusaka');

-- A schema-only restore has no schedule rows; make sure BCG 1 exists.
insert into public.child_vaccine_schedule (vaccine_code, vaccine_name, dose_number, dose_label, age_in_days, display_order, active)
values ('BCG', 'BCG', 1, 'BCG', 0, 10, true)
on conflict (vaccine_code, dose_number) do update set active = true;

create temporary table seen(name text primary key, value text) on commit drop;
grant all on seen to authenticated;

-- ---------------------------------------------------------------------------
-- Nurse A registers a mother the way the app does (upsert ... returning).
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-00000000000a', true);
set local role authenticated;
insert into public.mother (id, name) values ('TEST_MOTHER_1', 'Synthetic Mother One')
  on conflict (id) do update set name = excluded.name returning id;
insert into public.first_encounter (id, "mother_Id") values ('TEST_FE_1', 'mother/TEST_MOTHER_1')
  on conflict (id) do update set "mother_Id" = excluded."mother_Id" returning id;
insert into public.parity (id, first_encounter_id) values ('TEST_PARITY_1', 'first_encounter/TEST_FE_1')
  on conflict (id) do update set first_encounter_id = excluded.first_encounter_id returning id;
update public.mother set first_encounter_id = 'first_encounter/TEST_FE_1' where id = 'TEST_MOTHER_1';
insert into public.encounter (id, mother_id, doctor_id) values ('TEST_ENC_1', 'mother/TEST_MOTHER_1', 'doctor/TEST_DOC_A');
insert into seen select 'child', public.create_child_for_patient('TEST_MOTHER_1', 'Synthetic Baby', 'female', current_date - 70)::text;
do $$
begin
  if (select count(*) from public.mother where id = 'TEST_MOTHER_1') <> 1
     or (select count(*) from public.first_encounter where id = 'TEST_FE_1') <> 1
     or (select count(*) from public.parity where id = 'TEST_PARITY_1') <> 1
     or (select count(*) from public.encounter where id = 'TEST_ENC_1') <> 1
     or (select count(*) from public.children where mother_id = 'TEST_MOTHER_1') <> 1 then
    raise exception 'Nurse A cannot see the records she created';
  end if;
  perform public.record_child_immunization((select value::uuid from seen where name = 'child'), 'BCG', 1, current_date - 69);
  begin
    update public.clinic set name = 'Renamed' where id = 'TEST_CLINIC_A';
    if found then raise exception 'A nurse renamed a clinic'; end if;
  end;
  if (select count(*) from public.clinic where id like 'TEST_CLINIC_%') <> 3 then
    raise exception 'Clinics are not readable';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (select 1 from public.mother_clinic_access
                 where mother_id = 'TEST_MOTHER_1' and clinic_id = 'TEST_CLINIC_A' and reason = 'registered') then
    raise exception 'Registration did not link the mother to clinic A';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Nurse B (same district, other clinic) sees nothing until an appointment.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-00000000000b', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.mother where id = 'TEST_MOTHER_1')
     or exists (select 1 from public.first_encounter where id = 'TEST_FE_1')
     or exists (select 1 from public.parity where id = 'TEST_PARITY_1')
     or exists (select 1 from public.encounter where id = 'TEST_ENC_1')
     or exists (select 1 from public.children where mother_id = 'TEST_MOTHER_1')
     or exists (select 1 from public.child_immunizations) and exists (
       select 1 from public.child_immunizations i join seen s on s.name = 'child' and i.child_id = s.value::uuid) then
    raise exception 'Nurse B can see clinic A''s patient';
  end if;
  update public.mother set name = 'Changed by B' where id = 'TEST_MOTHER_1';
  update public.first_encounter set hiv_status = 'changed' where id = 'TEST_FE_1';
  delete from public.encounter where id = 'TEST_ENC_1';
  begin
    insert into public.encounter (id, mother_id) values ('TEST_ENC_B', 'mother/TEST_MOTHER_1');
    raise exception 'Nurse B added an encounter for clinic A''s patient';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.record_child_growth_measurement(
      (select value::uuid from seen where name = 'child'), current_date, 5.0, null, null, null, null);
    raise exception 'Nurse B recorded a measurement for clinic A''s child';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
do $$
begin
  if (select name from public.mother where id = 'TEST_MOTHER_1') <> 'Synthetic Mother One'
     or (select hiv_status from public.first_encounter where id = 'TEST_FE_1') is not null
     or not exists (select 1 from public.encounter where id = 'TEST_ENC_1') then
    raise exception 'Nurse B changed clinic A''s records';
  end if;
end;
$$;

insert into seen select 'health_id', c.child_health_id
from public.children c join seen s on s.name = 'child' and c.id = s.value::uuid;

-- An appointment at clinic B links the mother there.
insert into public.appointments (id, mother_id, assigned_doctor_id, source_project)
values ('TEST_APPT_B', 'TEST_MOTHER_1', 'TEST_DOC_B', 'clinician');
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-00000000000b', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.mother where id = 'TEST_MOTHER_1')
     or not exists (select 1 from public.first_encounter where id = 'TEST_FE_1')
     or not exists (select 1 from public.parity where id = 'TEST_PARITY_1')
     or not exists (select 1 from public.encounter where id = 'TEST_ENC_1')
     or not exists (select 1 from public.children where mother_id = 'TEST_MOTHER_1') then
    raise exception 'Nurse B cannot see the patient after an appointment at clinic B';
  end if;
end;
$$;
reset role;

-- ---------------------------------------------------------------------------
-- District officer for Lusaka reads but cannot write; Kitwe nurse sees nothing.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-0000000000d0', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.mother where id = 'TEST_MOTHER_1')
     or not exists (select 1 from public.children where mother_id = 'TEST_MOTHER_1') then
    raise exception 'The Lusaka district officer cannot see a Lusaka patient';
  end if;
  update public.mother set name = 'Officer edit' where id = 'TEST_MOTHER_1';
  if found then raise exception 'A district officer edited a patient'; end if;
  begin
    insert into public.mother (id, name) values ('TEST_MOTHER_OFFICER', 'Officer Mother');
    raise exception 'A district officer created a patient';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_district_officer('nurse-c@example.invalid', 'Kitwe');
    raise exception 'A district officer assigned a district officer';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_clinician_clinic('TEST_DOC_N', 'TEST_CLINIC_A');
    raise exception 'A district officer moved a clinician';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.list_district_officers();
    raise exception 'A district officer listed district officers';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-00000000000c', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.mother where id = 'TEST_MOTHER_1')
     or exists (select 1 from public.children where mother_id = 'TEST_MOTHER_1') then
    raise exception 'Kitwe nurse can see a Lusaka patient';
  end if;
end;
$$;

-- A Child Health ID lookup links the child to clinic C and is logged.
do $$
declare
  found_rows integer;
  health_id text := (select value from seen where name = 'health_id');
begin
  select count(*) into found_rows from public.find_child_by_health_id(health_id);
  if found_rows <> 1 then raise exception 'Lookup did not return the child'; end if;
  if not exists (select 1 from public.children where mother_id = 'TEST_MOTHER_1')
     or not exists (select 1 from public.mother where id = 'TEST_MOTHER_1') then
    raise exception 'The lookup did not give clinic C access';
  end if;
  perform public.record_child_growth_measurement(
    (select value::uuid from seen where name = 'child'), current_date, 5.2, null, null, null, null);
  begin
    perform 1 from public.child_access_log;
    if found then raise exception 'A nurse can read the access log'; end if;
  end;
end;
$$;
reset role;
do $$
begin
  if not exists (select 1 from public.mother_clinic_access
                 where mother_id = 'TEST_MOTHER_1' and clinic_id = 'TEST_CLINIC_C' and reason = 'lookup')
     or not exists (select 1 from public.child_access_log
                    where clinic_id = 'TEST_CLINIC_C' and granted_access) then
    raise exception 'The lookup was not linked and logged';
  end if;
end;
$$;

-- A clinician with no clinic cannot gain access by lookup.
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-000000000099', true);
set local role authenticated;
do $$
declare
  health_id text := (select value from seen where name = 'health_id');
begin
  begin
    perform public.find_child_by_health_id(health_id);
    raise exception 'A clinician with no clinic got a child by lookup';
  exception when insufficient_privilege then null;
  end;
  if exists (select 1 from public.mother where id = 'TEST_MOTHER_1') then
    raise exception 'A clinician with no clinic can see the patient';
  end if;
end;
$$;
reset role;

-- ---------------------------------------------------------------------------
-- Admin sees everything and manages districts; anon sees nothing.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'a7000000-0000-0000-0000-0000000000ad', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.mother where id = 'TEST_MOTHER_1')
     or (select count(*) from public.mother_clinic_access where mother_id = 'TEST_MOTHER_1') <> 3
     or not exists (select 1 from public.child_access_log) then
    raise exception 'Admin cannot see all records';
  end if;
  perform public.set_district_officer('nurse-c@example.invalid', 'Kitwe');
  perform public.set_clinic_district('TEST_CLINIC_C', 'Copperbelt - Kitwe');
  if (select count(*) from public.list_district_officers() where email = 'nurse-c@example.invalid' and district = 'Kitwe') <> 1 then
    raise exception 'The new district officer is not listed';
  end if;
  perform public.set_district_officer('nurse-c@example.invalid', null);
  perform public.set_clinician_clinic('TEST_DOC_N', 'TEST_CLINIC_C');
  if (select clinic_id from public.doctor where id = 'TEST_DOC_N') <> 'TEST_CLINIC_C' then
    raise exception 'The clinician was not moved to clinic C';
  end if;
end;
$$;
reset role;

set local role anon;
do $$
begin
  begin
    perform 1 from public.mother;
    raise exception 'anon can query mothers';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'clinic scoped access checks passed' as result;

rollback;
