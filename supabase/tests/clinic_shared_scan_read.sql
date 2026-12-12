-- Transactional verification for 202612120002_clinic_shared_scan_read.sql.
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/clinic_shared_scan_read.sql
-- Synthetic identities only; everything is rolled back.
begin;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', v.id::uuid, 'authenticated', 'authenticated', v.email, now(), now()
from (values
  ('a8000000-0000-0000-0000-00000000000a', 'scan-nurse-a@example.invalid'),
  ('a8000000-0000-0000-0000-0000000000a2', 'scan-nurse-a2@example.invalid'),
  ('a8000000-0000-0000-0000-00000000000b', 'scan-nurse-b@example.invalid')
) v(id, email);

insert into public.clinic (id, name, district) values
  ('TEST_SCAN_CLINIC_A', 'Synthetic Scan Clinic A', 'Lusaka'),
  ('TEST_SCAN_CLINIC_B', 'Synthetic Scan Clinic B', 'Kitwe');
insert into public.doctor (id, name, auth_user_id, clinic_id) values
  ('TEST_SCAN_DOC_A', 'Synthetic Nurse A', 'a8000000-0000-0000-0000-00000000000a', 'TEST_SCAN_CLINIC_A'),
  ('TEST_SCAN_DOC_A2', 'Synthetic Nurse A2', 'a8000000-0000-0000-0000-0000000000a2', 'TEST_SCAN_CLINIC_A'),
  ('TEST_SCAN_DOC_B', 'Synthetic Nurse B', 'a8000000-0000-0000-0000-00000000000b', 'TEST_SCAN_CLINIC_B');

insert into public.mother (id, name, mother_id) values
  ('TEST_SCAN_MOTHER', 'Synthetic Scan Mother', 'test-scan-external-id');
insert into public.mother_clinic_access (mother_id, clinic_id, reason)
values ('TEST_SCAN_MOTHER', 'TEST_SCAN_CLINIC_A', 'registered');

-- Nurse A records one scan of each type (cervical under the external id).
insert into public.cacx_screening_results (patient_id, user_id, primary_source, primary_result, risk_level)
values ('test-scan-external-id', 'a8000000-0000-0000-0000-00000000000a', 'arduino_device', 'VIA negative (synthetic)', 'low');
insert into public.ultrasound_scan_records (patient_id, user_id, examination_id, workflow, analysis_provider,
  model_id, model_version, device_id, overall_assessment, overall_level, recommendation)
values ('TEST_SCAN_MOTHER', 'a8000000-0000-0000-0000-00000000000a', 'test-scan-us', 'manual', 'edgeDevice',
  'ultrasound', 'synthetic', 'synthetic', 'Synthetic', 'normal', 'Synthetic');

create temporary table counts(who text, cacx int, us int) on commit drop;
grant all on counts to authenticated, anon;

-- Same-clinic colleague A2 sees both.
select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-0000000000a2', true);
set local role authenticated;
insert into counts select 'a2',
  (select count(*) from public.cacx_screening_results where patient_id = 'test-scan-external-id'),
  (select count(*) from public.ultrasound_scan_records where patient_id = 'TEST_SCAN_MOTHER');
-- ...but cannot change them.
update public.cacx_screening_results set primary_result = 'tampered' where patient_id = 'test-scan-external-id';
update public.ultrasound_scan_records set overall_assessment = 'tampered' where patient_id = 'TEST_SCAN_MOTHER';
delete from public.cacx_screening_results where patient_id = 'test-scan-external-id';
reset role;

-- Another clinic's nurse sees nothing.
select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-00000000000b', true);
set local role authenticated;
insert into counts select 'b',
  (select count(*) from public.cacx_screening_results where patient_id = 'test-scan-external-id'),
  (select count(*) from public.ultrasound_scan_records where patient_id = 'TEST_SCAN_MOTHER');
reset role;

-- Anonymous sees nothing.
select set_config('request.jwt.claim.sub', '', true);
set local role anon;
do $$
begin
  begin
    insert into counts select 'anon',
      (select count(*) from public.cacx_screening_results),
      (select count(*) from public.ultrasound_scan_records);
  exception when insufficient_privilege then
    insert into counts values ('anon', 0, 0);
  end;
end $$;
reset role;

do $$
declare a2 counts; b counts; an counts;
begin
  select * into a2 from counts where who = 'a2';
  select * into b from counts where who = 'b';
  select * into an from counts where who = 'anon';
  if a2.cacx <> 1 or a2.us <> 1 then
    raise exception 'Same-clinic colleague should see the scans (cacx %, us %)', a2.cacx, a2.us;
  end if;
  if b.cacx <> 0 or b.us <> 0 then
    raise exception 'Another clinic must not see the scans (cacx %, us %)', b.cacx, b.us;
  end if;
  if an.cacx <> 0 or an.us <> 0 then
    raise exception 'anon must not see scans';
  end if;
  if exists (select 1 from public.cacx_screening_results where primary_result = 'tampered')
     or exists (select 1 from public.ultrasound_scan_records where overall_assessment = 'tampered')
     or not exists (select 1 from public.cacx_screening_results where patient_id = 'test-scan-external-id') then
    raise exception 'A colleague changed a scan they did not record';
  end if;
  raise notice 'clinic_shared_scan_read: OK (colleague sees 1+1, other clinic 0, anon 0, writes blocked)';
end $$;

rollback;
