-- Transactional verification for 202612120004_sync_clinic_visits_to_dawa_mom.sql.
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/clinic_visit_sync.sql
-- Synthetic data only; everything is rolled back.
begin;

insert into public.clinic (id, name) values ('TEST_VISIT_CLINIC', 'Synthetic Visit Clinic');
insert into public.doctor (id, name, clinic_id) values ('TEST_VISIT_DOC', 'Synthetic Nurse', 'TEST_VISIT_CLINIC');
insert into public.mother (id, name, source_project, source_mother_id)
values ('TEST_VISIT_MOM_APP', 'Synthetic App Mother', 'dawa_mom', '11111111-2222-4333-8444-555555555555');
insert into public.mother (id, name) values ('TEST_VISIT_MOM_CLINIC', 'Synthetic Clinic Mother');

-- Scheduled visit for a DawaMom mother -> one event.
insert into public.encounter (id, mother_id, doctor_id, status, is_instant, date, time)
values ('TEST_VISIT_ENC_1', 'mother/TEST_VISIT_MOM_APP', 'doctor/TEST_VISIT_DOC', 'scheduled', false,
        timestamptz '2027-01-05 07:30:00+00', '09:30');
-- Moved to another day -> second event.
update public.encounter set date = timestamptz '2027-01-06 07:30:00+00' where id = 'TEST_VISIT_ENC_1';
-- Unrelated edit -> nothing.
update public.encounter set comment = 'synthetic' where id = 'TEST_VISIT_ENC_1';
-- Clinic-only mother and walk-in visits -> nothing.
insert into public.encounter (id, mother_id, doctor_id, status, is_instant, date)
values ('TEST_VISIT_ENC_2', 'mother/TEST_VISIT_MOM_CLINIC', 'doctor/TEST_VISIT_DOC', 'scheduled', false, now() + interval '3 days'),
       ('TEST_VISIT_ENC_3', 'mother/TEST_VISIT_MOM_APP', 'doctor/TEST_VISIT_DOC', 'in_progress', true, now());

-- Clinician-booked child clinic appointment -> event; then cancelled -> event.
insert into public.appointments (id, doctor_id, assigned_doctor_id, patient_record_id, mother_id, source_project,
  appointment_type, appointment_date, start_time, status, reason)
values ('00000000-0000-4000-8000-0000000000a1', 'TEST_VISIT_DOC', 'TEST_VISIT_DOC', 'TEST_VISIT_MOM_APP',
  'TEST_VISIT_MOM_APP', 'clinician', 'child_immunization', date '2027-01-08', time '10:00', 'confirmed', 'Child clinic');
update public.appointments set status = 'cancelled' where id = '00000000-0000-4000-8000-0000000000a1';

do $$
declare
  enc jsonb[];
  appt jsonb[];
  others int;
begin
  select array_agg(payload order by created_at, payload ->> 'visit_date') into enc
  from public.integration_outbox where aggregate_id = 'encounter:TEST_VISIT_ENC_1';
  select array_agg(payload order by created_at, payload ->> 'status' desc) into appt
  from public.integration_outbox where aggregate_id = 'appointment:00000000-0000-4000-8000-0000000000a1';
  select count(*) into others from public.integration_outbox
  where aggregate_id in ('encounter:TEST_VISIT_ENC_2', 'encounter:TEST_VISIT_ENC_3');

  if coalesce(array_length(enc, 1), 0) <> 2 then
    raise exception 'Expected 2 encounter events, got %', coalesce(array_length(enc, 1), 0);
  end if;
  if enc[1] ->> 'visit_date' <> '2027-01-05' or enc[1] ->> 'start_time' <> '09:30'
     or enc[1] ->> 'clinic_name' <> 'Synthetic Visit Clinic'
     or enc[1] ->> 'source_mother_id' <> '11111111-2222-4333-8444-555555555555'
     or enc[1] ->> 'status' <> 'scheduled' or enc[2] ->> 'visit_date' <> '2027-01-06' then
    raise exception 'Unexpected encounter payloads: %', enc;
  end if;
  if enc[1] ? 'comment' or enc[1] ? 'clinician_only_notes' then
    raise exception 'Clinical text leaked into the payload';
  end if;
  if coalesce(array_length(appt, 1), 0) <> 2 or appt[1] ->> 'visit_kind' <> 'child_immunization'
     or not (appt[1] ->> 'status' = 'scheduled' and appt[2] ->> 'status' = 'cancelled'
          or appt[2] ->> 'status' = 'scheduled' and appt[1] ->> 'status' = 'cancelled') then
    raise exception 'Unexpected appointment events: %', appt;
  end if;
  if others <> 0 then
    raise exception 'Clinic-only or walk-in visits were queued (%)', others;
  end if;
  raise notice 'clinic_visit_sync: OK (move, cancel, child clinic queued; clinic-only and walk-in skipped)';
end $$;

rollback;
