-- Shared scan history inside a clinic (READ ONLY).
--
-- NEEDS SAMUEL'S OK BEFORE IT IS DEPLOYED. Written and tested locally only.
--
-- Until now a clinician could read only the cervical, ultrasound and anemia
-- scans they recorded themselves. This adds one extra SELECT policy per scan
-- table: a clinician may also read scans for a patient they can already see
-- under per-clinic access (public.can_access_mother, from
-- 202612070001_clinic_scoped_access.sql).
--
-- Unchanged: INSERT, UPDATE and DELETE stay with the recorder; anon gets
-- nothing; the existing own-row policies stay as they are.

-- Cervical scans are saved under either the mother's row id or her external
-- DawaMom id (mother.mother_id), depending on where the scan was started.
create or replace function public.can_read_patient_scans(p_patient_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and public.ref_id(p_patient_id) is not null
    and (
      public.can_access_mother(p_patient_id)
      or exists (
        select 1 from public.mother m
        where m.mother_id = public.ref_id(p_patient_id)
          and public.can_access_mother(m.id)
      )
    );
$$;
revoke all on function public.can_read_patient_scans(text) from public, anon;
grant execute on function public.can_read_patient_scans(text) to authenticated;

drop policy if exists cacx_clinic_read on public.cacx_screening_results;
create policy cacx_clinic_read on public.cacx_screening_results
  for select to authenticated
  using (public.can_read_patient_scans(patient_id));

drop policy if exists ultrasound_clinic_read on public.ultrasound_scan_records;
create policy ultrasound_clinic_read on public.ultrasound_scan_records
  for select to authenticated
  using (public.can_read_patient_scans(patient_id));

drop policy if exists anemia_clinic_read on public.anemia_screening_records;
create policy anemia_clinic_read on public.anemia_screening_records
  for select to authenticated
  using (public.can_read_patient_scans(patient_id));
