-- Synthetic accounts for verifying 202612060100_secure_clinician_admin_role.sql.
-- Run on a disposable database BEFORE that migration, then run the migration,
-- then supabase/tests/admin_role_security.sql. No real people or data.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, raw_app_meta_data)
values
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', 'synthetic-admin@example.invalid', now(), now(), '{"provider":"email"}'),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000b', 'authenticated', 'authenticated', 'synthetic-admin-uid@example.invalid', now(), now(), '{"provider":"email"}'),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000c', 'authenticated', 'authenticated', 'synthetic-nurse@example.invalid', now(), now(), '{"provider":"email"}'),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000d', 'authenticated', 'authenticated', 'synthetic-other@example.invalid', now(), now(), '{"provider":"email"}'),
  ('00000000-0000-0000-0000-000000000000', 'a0000000-0000-0000-0000-00000000000e', 'authenticated', 'authenticated', 'synthetic-mother@example.invalid', now(), now(), '{"provider":"email"}');

-- Admin matched by id, admin matched by uid (legacy id format), a nurse, another
-- clinician, and a mother whose role is not set yet.
insert into public."user" (id, uid, email, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'a0000000-0000-0000-0000-00000000000a', 'synthetic-admin@example.invalid', 'admin'),
  ('user/a0000000-0000-0000-0000-00000000000b', 'a0000000-0000-0000-0000-00000000000b', 'synthetic-admin-uid@example.invalid', 'Admin'),
  ('a0000000-0000-0000-0000-00000000000c', 'a0000000-0000-0000-0000-00000000000c', 'synthetic-nurse@example.invalid', 'clinician'),
  ('a0000000-0000-0000-0000-00000000000d', 'a0000000-0000-0000-0000-00000000000d', 'synthetic-other@example.invalid', 'clinician'),
  ('a0000000-0000-0000-0000-00000000000e', 'a0000000-0000-0000-0000-00000000000e', 'synthetic-mother@example.invalid', null),
  -- An admin row with no auth account: reported by the migration, not promoted.
  ('orphan-admin', 'f0000000-0000-0000-0000-00000000000f', 'synthetic-orphan@example.invalid', 'admin');

insert into public.clinic (id, name) values ('TEST_ADMIN_CLINIC', 'Synthetic Clinic');
insert into public.doctor (id, name, auth_user_id, clinic_id) values
  ('TEST_DOC_NURSE', 'Synthetic Nurse', 'a0000000-0000-0000-0000-00000000000c', 'TEST_ADMIN_CLINIC'),
  ('TEST_DOC_OTHER', 'Synthetic Other', 'a0000000-0000-0000-0000-00000000000d', 'TEST_ADMIN_CLINIC');
insert into public.appointments (id, assigned_doctor_id, doctor_id, source_project)
values ('TEST_APPT_OTHER', 'TEST_DOC_OTHER', 'TEST_DOC_OTHER', 'clinician');
insert into public.clinician_services (external_service_id, name) values ('TEST_SERVICE', 'Synthetic service');
insert into public.hemonix_screening_results (record_id, patient_id, patient_name, severity)
values ('TEST_HEMONIX', 'TEST_PATIENT', 'Synthetic Patient', 'mild');
