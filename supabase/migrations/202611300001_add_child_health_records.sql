-- Child health records: children, routine immunisations and growth
-- measurements recorded by clinicians, plus the two-way Dawa Mom sync.
--
-- Purpose:
--   * clinicians reach a child from the mother's record (no QR in Phase 1)
--   * record immunisations and growth measurements through validated RPCs
--   * correct entries entered in error by voiding with a reason; rows are never
--     hard-deleted and keep who and when
--   * receive children entered by mothers in Dawa Mom (idempotent, using the
--     existing `integration_processed_events` ledger)
--   * send clinician-created children, doses, measurements and voids back to
--     Dawa Mom through the existing `integration_outbox` and
--     `process-dawa-mom-status-outbox` worker (new event types only)
--
-- CLINICAL VERIFICATION REQUIRED BEFORE RELEASE:
--   The schedule seed is identical to Dawa Mom 202611300001 and must be
--   verified against current MoH guidance. R21, IPV 2 and OPV 4 are inactive
--   open questions. MUAC zones and growth flags are computed in the app from
--   configurable thresholds pending Zambia IMAM confirmation.
--
-- RLS impact:
--   Follows the existing clinician scoping used for synced Dawa Mom data
--   (`current_clinician_id() is not null or current_clinician_is_admin()`).
--   Tables are select-only for clients; all writes go through the RPCs below.
--
-- Rollback:
--   Drop the three enqueue triggers and let the outbox drain. Keep the tables:
--   they hold clinical history.

begin;

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------

create table if not exists public.children (
  id uuid primary key default gen_random_uuid(),
  mother_id text not null references public.mother(id) on delete cascade,
  name text not null,
  sex text not null,
  date_of_birth date not null,
  birth_weight_kg numeric(4, 2),
  birth_length_cm numeric(4, 1),
  place_of_birth text,
  source_project text not null default 'clinician',
  source_child_id text,
  source_updated_at timestamptz,
  source_deleted_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint children_name_check check (length(trim(name)) between 1 and 80),
  constraint children_sex_check check (sex in ('female', 'male')),
  constraint children_birth_weight_check check (
    birth_weight_kg is null or birth_weight_kg between 0.3 and 7.0
  ),
  constraint children_birth_length_check check (
    birth_length_cm is null or birth_length_cm between 20 and 65
  ),
  constraint children_source_check check (source_project in ('clinician', 'dawa_mom'))
);

create unique index if not exists children_source_uidx
  on public.children(source_project, source_child_id)
  where source_child_id is not null;
create index if not exists children_mother_idx
  on public.children(mother_id, date_of_birth desc);

create table if not exists public.child_vaccine_schedule (
  id uuid primary key default gen_random_uuid(),
  vaccine_code text not null,
  vaccine_name text not null,
  dose_number integer not null,
  dose_label text not null,
  age_in_days integer,
  display_order integer not null,
  active boolean not null default true,
  clinical_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint child_vaccine_schedule_dose_unique unique (vaccine_code, dose_number),
  constraint child_vaccine_schedule_age_check check (
    age_in_days is null or age_in_days between 0 and 1826
  ),
  constraint child_vaccine_schedule_active_age_check check (
    not active or age_in_days is not null
  )
);

create table if not exists public.child_immunizations (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children(id) on delete cascade,
  vaccine_code text not null,
  dose_number integer not null,
  date_given date not null,
  batch_number text,
  facility_name text,
  clinic_id text,
  recorded_by uuid not null,
  recorded_by_name text,
  status text not null default 'recorded',
  void_reason text,
  voided_by uuid,
  voided_by_name text,
  voided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint child_immunizations_status_check check (status in ('recorded', 'voided')),
  constraint child_immunizations_void_check check (
    (status = 'recorded' and voided_at is null and void_reason is null)
    or (status = 'voided' and voided_at is not null and length(trim(void_reason)) >= 5)
  ),
  constraint child_immunizations_text_check check (
    coalesce(length(batch_number), 0) <= 60
    and coalesce(length(facility_name), 0) <= 160
    and coalesce(length(void_reason), 0) <= 500
  )
);

-- One recorded dose per vaccine and dose number. A correction voids the old
-- row first, so the history keeps both.
create unique index if not exists child_immunizations_active_dose_uidx
  on public.child_immunizations(child_id, vaccine_code, dose_number)
  where status = 'recorded';
create index if not exists child_immunizations_child_idx
  on public.child_immunizations(child_id, date_given desc);

create table if not exists public.child_growth_measurements (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children(id) on delete cascade,
  measured_on date not null,
  weight_kg numeric(5, 2),
  length_height_cm numeric(5, 1),
  measurement_position text,
  muac_cm numeric(4, 1),
  facility_name text,
  clinic_id text,
  recorded_by uuid not null,
  recorded_by_name text,
  status text not null default 'recorded',
  void_reason text,
  voided_by uuid,
  voided_by_name text,
  voided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint child_growth_status_check check (status in ('recorded', 'voided')),
  constraint child_growth_weight_check check (weight_kg is null or weight_kg between 0.5 and 30),
  constraint child_growth_length_check check (
    length_height_cm is null or length_height_cm between 30 and 125
  ),
  constraint child_growth_muac_check check (muac_cm is null or muac_cm between 5 and 25),
  constraint child_growth_position_check check (
    measurement_position is null or measurement_position in ('lying', 'standing')
  ),
  constraint child_growth_has_value_check check (
    weight_kg is not null or length_height_cm is not null or muac_cm is not null
  ),
  constraint child_growth_void_check check (
    (status = 'recorded' and voided_at is null and void_reason is null)
    or (status = 'voided' and voided_at is not null and length(trim(void_reason)) >= 5)
  )
);

-- Blocks an accidental double entry of the same visit (same child, date and
-- values). A genuinely different second measurement on one date is allowed.
create unique index if not exists child_growth_duplicate_uidx
  on public.child_growth_measurements(
    child_id, measured_on, coalesce(weight_kg, -1), coalesce(length_height_cm, -1),
    coalesce(muac_cm, -1)
  )
  where status = 'recorded';
create index if not exists child_growth_child_idx
  on public.child_growth_measurements(child_id, measured_on);

drop trigger if exists set_children_updated_at on public.children;
create trigger set_children_updated_at before update on public.children
  for each row execute function public.set_updated_at();
drop trigger if exists set_child_vaccine_schedule_updated_at on public.child_vaccine_schedule;
create trigger set_child_vaccine_schedule_updated_at before update on public.child_vaccine_schedule
  for each row execute function public.set_updated_at();
drop trigger if exists set_child_immunizations_updated_at on public.child_immunizations;
create trigger set_child_immunizations_updated_at before update on public.child_immunizations
  for each row execute function public.set_updated_at();
drop trigger if exists set_child_growth_updated_at on public.child_growth_measurements;
create trigger set_child_growth_updated_at before update on public.child_growth_measurements
  for each row execute function public.set_updated_at();

insert into public.child_vaccine_schedule (
  vaccine_code, vaccine_name, dose_number, dose_label, age_in_days,
  display_order, active, clinical_note
) values
  ('BCG', 'BCG', 1, 'BCG', 0, 10, true, null),
  ('OPV', 'Polio (OPV)', 0, 'OPV 0', 0, 20, true, null),
  ('OPV', 'Polio (OPV)', 1, 'OPV 1', 42, 30, true, null),
  ('PENTA', 'Pentavalent', 1, 'Penta 1', 42, 40, true, null),
  ('PCV', 'Pneumococcal (PCV)', 1, 'PCV 1', 42, 50, true, null),
  ('ROTA', 'Rotavirus', 1, 'Rota 1', 42, 60, true, null),
  ('OPV', 'Polio (OPV)', 2, 'OPV 2', 70, 70, true, null),
  ('PENTA', 'Pentavalent', 2, 'Penta 2', 70, 80, true, null),
  ('PCV', 'Pneumococcal (PCV)', 2, 'PCV 2', 70, 90, true, null),
  ('ROTA', 'Rotavirus', 2, 'Rota 2', 70, 100, true, null),
  ('OPV', 'Polio (OPV)', 3, 'OPV 3', 98, 110, true, null),
  ('PENTA', 'Pentavalent', 3, 'Penta 3', 98, 120, true, null),
  ('PCV', 'Pneumococcal (PCV)', 3, 'PCV 3', 98, 130, true, null),
  ('ROTA', 'Rotavirus', 3, 'Rota 3', 98, 140, true, null),
  ('IPV', 'Polio (IPV)', 1, 'IPV 1', 98, 150, true, null),
  ('MALARIA', 'Malaria (R21)', 1, 'Malaria 1', 183, 160, false,
    'Open clinical question: confirm R21 is in the national schedule for target districts.'),
  ('MALARIA', 'Malaria (R21)', 2, 'Malaria 2', 213, 170, false,
    'Open clinical question: confirm R21 is in the national schedule for target districts.'),
  ('MALARIA', 'Malaria (R21)', 3, 'Malaria 3', 244, 180, false,
    'Open clinical question: confirm R21 is in the national schedule for target districts.'),
  ('MR', 'Measles-Rubella (MR)', 1, 'MR 1', 274, 190, true, null),
  ('IPV', 'Polio (IPV)', 2, 'IPV 2', 274, 200, false,
    'Open clinical question: confirm IPV dose 2 at 9 months.'),
  ('MR', 'Measles-Rubella (MR)', 2, 'MR 2', 548, 210, true, null),
  ('MALARIA', 'Malaria (R21)', 4, 'Malaria 4', 548, 220, false,
    'Open clinical question: confirm R21 is in the national schedule for target districts.'),
  ('OPV', 'Polio (OPV)', 4, 'OPV 4', null, 230, false,
    'Open clinical question: OPV 4 has no defined due age. Set age_in_days before activating.')
on conflict (vaccine_code, dose_number) do nothing;

-- ---------------------------------------------------------------------------
-- 2. Row level security (read-only for clients)
-- ---------------------------------------------------------------------------

create or replace function public.can_access_child_health()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and (public.current_clinician_id() is not null or public.current_clinician_is_admin());
$$;
revoke all on function public.can_access_child_health() from public, anon;
grant execute on function public.can_access_child_health() to authenticated;

alter table public.children enable row level security;
alter table public.child_vaccine_schedule enable row level security;
alter table public.child_immunizations enable row level security;
alter table public.child_growth_measurements enable row level security;

revoke all on table public.children, public.child_vaccine_schedule,
  public.child_immunizations, public.child_growth_measurements
  from public, anon, authenticated;
grant select on table public.children, public.child_vaccine_schedule,
  public.child_immunizations, public.child_growth_measurements to authenticated;
grant all on table public.children, public.child_vaccine_schedule,
  public.child_immunizations, public.child_growth_measurements to service_role;

drop policy if exists children_select_clinicians on public.children;
create policy children_select_clinicians on public.children
  for select to authenticated using (public.can_access_child_health());

drop policy if exists child_vaccine_schedule_read_active on public.child_vaccine_schedule;
create policy child_vaccine_schedule_read_active on public.child_vaccine_schedule
  for select to authenticated
  using (public.can_access_child_health() and (active or public.current_clinician_is_admin()));

drop policy if exists child_immunizations_select_clinicians on public.child_immunizations;
create policy child_immunizations_select_clinicians on public.child_immunizations
  for select to authenticated using (public.can_access_child_health());

drop policy if exists child_growth_select_clinicians on public.child_growth_measurements;
create policy child_growth_select_clinicians on public.child_growth_measurements
  for select to authenticated using (public.can_access_child_health());

-- ---------------------------------------------------------------------------
-- 3. Clinician RPCs
-- ---------------------------------------------------------------------------

create or replace function public.child_health_clinician_context(
  out clinician_name text,
  out clinic_id text,
  out clinic_name text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_doctor_id text := public.current_clinician_id();
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  select nullif(trim(d.name), ''), d.clinic_id, coalesce(nullif(trim(c.name), ''), nullif(trim(d.clinic_name), ''))
  into clinician_name, clinic_id, clinic_name
  from public.doctor d
  left join public.clinic c on c.id = d.clinic_id
  where d.id = v_doctor_id;
  if clinician_name is null then
    select nullif(trim(u.display_name), '') into clinician_name
    from public."user" u
    where u.id = auth.uid()::text or u.uid = auth.uid()::text
    limit 1;
  end if;
end;
$$;
revoke all on function public.child_health_clinician_context() from public, anon;

create or replace function public.create_child_for_patient(
  p_mother_id text,
  p_name text,
  p_sex text,
  p_date_of_birth date,
  p_birth_weight_kg numeric default null,
  p_birth_length_cm numeric default null,
  p_place_of_birth text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  new_id uuid;
  existing_id uuid;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if not exists (
    select 1 from public.mother m where m.id = p_mother_id and m.source_deleted_at is null
  ) then
    raise exception using errcode = 'P0002', message = 'Patient was not found';
  end if;
  if length(trim(coalesce(p_name, ''))) not between 1 and 80 then
    raise exception using errcode = '22023', message = 'Enter the child''s name';
  end if;
  if p_sex not in ('female', 'male') then
    raise exception using errcode = '22023', message = 'Choose the child''s sex';
  end if;
  if p_date_of_birth is null or p_date_of_birth > current_date
     or p_date_of_birth < (current_date - interval '60 months')::date then
    raise exception using errcode = '22023', message = 'Date of birth must be within the last 5 years and not in the future';
  end if;
  if p_birth_weight_kg is not null and p_birth_weight_kg not between 0.3 and 7.0 then
    raise exception using errcode = '22023', message = 'Birth weight must be between 0.3 and 7 kg';
  end if;
  if p_birth_length_cm is not null and p_birth_length_cm not between 20 and 65 then
    raise exception using errcode = '22023', message = 'Birth length must be between 20 and 65 cm';
  end if;

  -- Avoid a second record for the same child (name and date of birth).
  select id into existing_id from public.children
  where mother_id = p_mother_id and source_deleted_at is null
    and date_of_birth = p_date_of_birth and lower(trim(name)) = lower(trim(p_name))
  limit 1;
  if existing_id is not null then
    raise exception using errcode = '23505', message = 'This child is already on the mother''s record';
  end if;

  insert into public.children (
    mother_id, name, sex, date_of_birth, birth_weight_kg, birth_length_cm,
    place_of_birth, source_project, created_by, source_updated_at
  ) values (
    p_mother_id, trim(p_name), p_sex, p_date_of_birth, p_birth_weight_kg,
    p_birth_length_cm, nullif(trim(coalesce(p_place_of_birth, '')), ''),
    'clinician', auth.uid(), now()
  ) returning id into new_id;
  return new_id;
end;
$$;

create or replace function public.record_child_immunization(
  p_child_id uuid,
  p_vaccine_code text,
  p_dose_number integer,
  p_date_given date,
  p_batch_number text default null,
  p_facility_name text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  child_row public.children%rowtype;
  ctx record;
  new_id uuid;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  select * into child_row from public.children
  where id = p_child_id and source_deleted_at is null;
  if child_row.id is null then
    raise exception using errcode = 'P0002', message = 'Child was not found';
  end if;
  if p_date_given is null or p_date_given > current_date then
    raise exception using errcode = '22023', message = 'The date given cannot be in the future';
  end if;
  if p_date_given < child_row.date_of_birth then
    raise exception using errcode = '22023', message = 'The date given cannot be before the date of birth';
  end if;
  if not exists (
    select 1 from public.child_vaccine_schedule s
    where s.vaccine_code = upper(p_vaccine_code) and s.dose_number = p_dose_number and s.active
  ) then
    raise exception using errcode = '22023', message = 'Choose a vaccine dose from the active schedule';
  end if;
  if exists (
    select 1 from public.child_immunizations i
    where i.child_id = p_child_id and i.vaccine_code = upper(p_vaccine_code)
      and i.dose_number = p_dose_number and i.status = 'recorded'
  ) then
    raise exception using errcode = '23505', message = 'This dose is already recorded. Void the earlier entry to correct it.';
  end if;

  select * into ctx from public.child_health_clinician_context();
  insert into public.child_immunizations (
    child_id, vaccine_code, dose_number, date_given, batch_number,
    facility_name, clinic_id, recorded_by, recorded_by_name
  ) values (
    p_child_id, upper(p_vaccine_code), p_dose_number, p_date_given,
    left(nullif(trim(coalesce(p_batch_number, '')), ''), 60),
    left(coalesce(nullif(trim(coalesce(p_facility_name, '')), ''), ctx.clinic_name), 160),
    ctx.clinic_id, auth.uid(), ctx.clinician_name
  ) returning id into new_id;
  return new_id;
end;
$$;

create or replace function public.record_child_growth_measurement(
  p_child_id uuid,
  p_measured_on date,
  p_weight_kg numeric default null,
  p_length_height_cm numeric default null,
  p_measurement_position text default null,
  p_muac_cm numeric default null,
  p_facility_name text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  child_row public.children%rowtype;
  ctx record;
  position_value text := lower(nullif(trim(coalesce(p_measurement_position, '')), ''));
  new_id uuid;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  select * into child_row from public.children
  where id = p_child_id and source_deleted_at is null;
  if child_row.id is null then
    raise exception using errcode = 'P0002', message = 'Child was not found';
  end if;
  if p_measured_on is null or p_measured_on > current_date then
    raise exception using errcode = '22023', message = 'The measurement date cannot be in the future';
  end if;
  if p_measured_on < child_row.date_of_birth then
    raise exception using errcode = '22023', message = 'The measurement date cannot be before the date of birth';
  end if;
  if p_weight_kg is null and p_length_height_cm is null and p_muac_cm is null then
    raise exception using errcode = '22023', message = 'Enter at least one measurement';
  end if;
  if p_weight_kg is not null and p_weight_kg not between 0.5 and 30 then
    raise exception using errcode = '22023', message = 'Weight must be between 0.5 and 30 kg';
  end if;
  if p_length_height_cm is not null and p_length_height_cm not between 30 and 125 then
    raise exception using errcode = '22023', message = 'Length or height must be between 30 and 125 cm';
  end if;
  if p_muac_cm is not null and p_muac_cm not between 5 and 25 then
    raise exception using errcode = '22023', message = 'MUAC must be between 5 and 25 cm';
  end if;
  if position_value is not null and position_value not in ('lying', 'standing') then
    raise exception using errcode = '22023', message = 'Position must be lying or standing';
  end if;
  -- WHO convention: length lying under 24 months, height standing from 24.
  if p_length_height_cm is not null and position_value is null then
    position_value := case
      when p_measured_on < (child_row.date_of_birth + interval '24 months')::date then 'lying'
      else 'standing'
    end;
  end if;
  if exists (
    select 1 from public.child_growth_measurements g
    where g.child_id = p_child_id and g.status = 'recorded' and g.measured_on = p_measured_on
      and g.weight_kg is not distinct from p_weight_kg
      and g.length_height_cm is not distinct from p_length_height_cm
      and g.muac_cm is not distinct from p_muac_cm
  ) then
    raise exception using errcode = '23505', message = 'This measurement is already recorded for that date';
  end if;

  select * into ctx from public.child_health_clinician_context();
  insert into public.child_growth_measurements (
    child_id, measured_on, weight_kg, length_height_cm, measurement_position,
    muac_cm, facility_name, clinic_id, recorded_by, recorded_by_name
  ) values (
    p_child_id, p_measured_on, p_weight_kg, p_length_height_cm, position_value,
    p_muac_cm,
    left(coalesce(nullif(trim(coalesce(p_facility_name, '')), ''), ctx.clinic_name), 160),
    ctx.clinic_id, auth.uid(), ctx.clinician_name
  ) returning id into new_id;
  return new_id;
end;
$$;

-- Corrections never delete: the row keeps its values and gains who, when and
-- why it was voided.
create or replace function public.void_child_health_record(
  p_kind text,
  p_record_id uuid,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  ctx record;
  reason text := trim(coalesce(p_reason, ''));
  changed integer;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if length(reason) < 5 or length(reason) > 500 then
    raise exception using errcode = '22023', message = 'Give a reason of at least 5 characters';
  end if;
  select * into ctx from public.child_health_clinician_context();
  if p_kind = 'immunization' then
    update public.child_immunizations
    set status = 'voided', void_reason = reason, voided_by = auth.uid(),
        voided_by_name = ctx.clinician_name, voided_at = now()
    where id = p_record_id and status = 'recorded';
  elsif p_kind = 'growth' then
    update public.child_growth_measurements
    set status = 'voided', void_reason = reason, voided_by = auth.uid(),
        voided_by_name = ctx.clinician_name, voided_at = now()
    where id = p_record_id and status = 'recorded';
  else
    raise exception using errcode = '22023', message = 'Unknown record type';
  end if;
  get diagnostics changed = row_count;
  if changed = 0 then
    raise exception using errcode = 'P0002', message = 'Record was not found or is already voided';
  end if;
end;
$$;

revoke all on function public.create_child_for_patient(text, text, text, date, numeric, numeric, text) from public, anon;
revoke all on function public.record_child_immunization(uuid, text, integer, date, text, text) from public, anon;
revoke all on function public.record_child_growth_measurement(uuid, date, numeric, numeric, text, numeric, text) from public, anon;
revoke all on function public.void_child_health_record(text, uuid, text) from public, anon;
grant execute on function public.create_child_for_patient(text, text, text, date, numeric, numeric, text) to authenticated;
grant execute on function public.record_child_immunization(uuid, text, integer, date, text, text) to authenticated;
grant execute on function public.record_child_growth_measurement(uuid, date, numeric, numeric, text, numeric, text) to authenticated;
grant execute on function public.void_child_health_record(text, uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Outbound events to Dawa Mom (existing outbox, new vocabulary)
-- ---------------------------------------------------------------------------

-- The live constraint may already allow more values than the checked-in
-- migrations show, so the new values are appended to whatever exists.
do $$
declare
  def text;
  values_found text[];
begin
  select pg_get_constraintdef(oid) into def from pg_constraint
  where conname = 'clinician_integration_outbox_event_type_check'
    and conrelid = 'public.integration_outbox'::regclass;
  values_found := array(select (regexp_matches(coalesce(def, ''), '''([^'']+)''', 'g'))[1]);
  alter table public.integration_outbox
    drop constraint if exists clinician_integration_outbox_event_type_check;
  execute format(
    'alter table public.integration_outbox add constraint clinician_integration_outbox_event_type_check check (event_type in (%s))',
    (select string_agg(quote_literal(v), ', ' order by v)
     from (select distinct v from unnest(values_found || array[
       'appointment.status.changed', 'child.upsert', 'child_immunization.upsert',
       'child_immunization.voided', 'child_growth.upsert', 'child_growth.voided'
     ]) v) d)
  );

  select pg_get_constraintdef(oid) into def from pg_constraint
  where conname = 'clinician_integration_outbox_aggregate_type_check'
    and conrelid = 'public.integration_outbox'::regclass;
  values_found := array(select (regexp_matches(coalesce(def, ''), '''([^'']+)''', 'g'))[1]);
  alter table public.integration_outbox
    drop constraint if exists clinician_integration_outbox_aggregate_type_check;
  execute format(
    'alter table public.integration_outbox add constraint clinician_integration_outbox_aggregate_type_check check (aggregate_type in (%s))',
    (select string_agg(quote_literal(v), ', ' order by v)
     from (select distinct v from unnest(values_found || array['appointment', 'child']) v) d)
  );
end $$;

-- Every child-related event uses aggregate `child` with the child id, so the
-- existing per-aggregate ordering in claim_dawa_mom_status_events delivers a
-- child before its doses and measurements.
create or replace function public.enqueue_dawa_mom_child_health_event(
  p_child_id uuid,
  p_event_type text,
  p_record jsonb
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  child_row public.children%rowtype;
  mother_row public.mother%rowtype;
  new_event_id uuid := gen_random_uuid();
begin
  select * into child_row from public.children where id = p_child_id;
  if child_row.id is null then return; end if;
  select * into mother_row from public.mother where id = child_row.mother_id;
  -- Only mothers who came from Dawa Mom have an app to receive the record.
  if mother_row.id is null or coalesce(mother_row.source_project, '') <> 'dawa_mom'
     or mother_row.source_mother_id is null then
    return;
  end if;
  insert into public.integration_outbox (
    event_id, event_type, aggregate_type, aggregate_id, payload
  ) values (
    new_event_id, p_event_type, 'child', child_row.id::text,
    jsonb_build_object(
      'event_id', new_event_id,
      'event_type', p_event_type,
      'source', 'dawa_clinician',
      'clinician_child_id', child_row.id,
      'source_child_id', case when child_row.source_project = 'dawa_mom'
        then child_row.source_child_id end,
      'source_mother_id', mother_row.source_mother_id
    ) || coalesce(p_record, '{}'::jsonb)
  );
end;
$$;
revoke all on function public.enqueue_dawa_mom_child_health_event(uuid, text, jsonb)
  from public, anon, authenticated;

create or replace function public.enqueue_child_record_sync()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(current_setting('dawa.integration_transition', true), '') = 'allowed' then
    return new;
  end if;
  if tg_table_name = 'children' then
    -- Children entered by the mother already exist in Dawa Mom.
    if new.source_project <> 'clinician' then return new; end if;
    perform public.enqueue_dawa_mom_child_health_event(new.id, 'child.upsert',
      jsonb_build_object(
        'name', new.name, 'sex', new.sex, 'date_of_birth', new.date_of_birth,
        'birth_weight_kg', new.birth_weight_kg, 'birth_length_cm', new.birth_length_cm,
        'place_of_birth', new.place_of_birth, 'source_updated_at', new.updated_at));
  elsif tg_table_name = 'child_immunizations' then
    perform public.enqueue_dawa_mom_child_health_event(new.child_id,
      case when new.status = 'voided' then 'child_immunization.voided'
        else 'child_immunization.upsert' end,
      jsonb_build_object(
        'record_id', new.id, 'vaccine_code', new.vaccine_code,
        'dose_number', new.dose_number, 'date_given', new.date_given,
        'batch_number', new.batch_number, 'facility_name', new.facility_name,
        'recorded_by_name', new.recorded_by_name, 'void_reason', new.void_reason,
        'voided_at', new.voided_at, 'voided_by_name', new.voided_by_name,
        'source_updated_at', new.updated_at));
  else
    perform public.enqueue_dawa_mom_child_health_event(new.child_id,
      case when new.status = 'voided' then 'child_growth.voided'
        else 'child_growth.upsert' end,
      jsonb_build_object(
        'record_id', new.id, 'measured_on', new.measured_on,
        'weight_kg', new.weight_kg, 'length_height_cm', new.length_height_cm,
        'measurement_position', new.measurement_position, 'muac_cm', new.muac_cm,
        'facility_name', new.facility_name, 'recorded_by_name', new.recorded_by_name,
        'void_reason', new.void_reason, 'voided_at', new.voided_at,
        'voided_by_name', new.voided_by_name, 'source_updated_at', new.updated_at));
  end if;
  return new;
end;
$$;
revoke all on function public.enqueue_child_record_sync() from public;

drop trigger if exists enqueue_child_record_sync on public.children;
create trigger enqueue_child_record_sync
  after insert or update of name, sex, date_of_birth, birth_weight_kg,
    birth_length_cm, place_of_birth
  on public.children
  for each row execute function public.enqueue_child_record_sync();

drop trigger if exists enqueue_child_record_sync on public.child_immunizations;
create trigger enqueue_child_record_sync
  after insert or update of status, date_given, batch_number, facility_name
  on public.child_immunizations
  for each row execute function public.enqueue_child_record_sync();

drop trigger if exists enqueue_child_record_sync on public.child_growth_measurements;
create trigger enqueue_child_record_sync
  after insert or update of status, measured_on, weight_kg, length_height_cm,
    measurement_position, muac_cm
  on public.child_growth_measurements
  for each row execute function public.enqueue_child_record_sync();

-- ---------------------------------------------------------------------------
-- 5. Inbound children from Dawa Mom (idempotent)
-- ---------------------------------------------------------------------------

create or replace function public.apply_dawa_mom_child(
  p_event_id uuid,
  p_event_type text,
  p_record jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  previous_result jsonb;
  normalized_event text := lower(trim(coalesce(p_event_type, '')));
  source_child text := nullif(trim(p_record ->> 'source_child_id'), '');
  source_mother text := nullif(trim(p_record ->> 'source_mother_id'), '');
  incoming_updated_at timestamptz := coalesce(
    nullif(p_record ->> 'source_updated_at', '')::timestamptz, now());
  mother_row public.mother%rowtype;
  existing public.children%rowtype;
  dob date;
  sex_value text;
  destination uuid;
  action text;
  result_payload jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_event_id::text, 0));
  perform set_config('dawa.integration_transition', 'allowed', true);

  select e.result into previous_result from public.integration_processed_events e
  where e.source = 'dawa_mom' and e.event_id = p_event_id;
  if previous_result is not null then
    return previous_result;
  end if;

  if normalized_event not in ('child.upsert', 'child.archived') then
    raise exception using errcode = '22023', message = 'Unsupported child event';
  end if;
  if source_child is null then
    raise exception using errcode = '22023', message = 'Source child id is required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('dawa-mom-child:' || source_child, 0));

  select * into existing from public.children
  where source_project = 'dawa_mom' and source_child_id = source_child
  for update;

  if normalized_event = 'child.archived' then
    if existing.id is null then
      action := 'missing';
    else
      update public.children
      set source_deleted_at = coalesce(nullif(p_record ->> 'source_deleted_at', '')::timestamptz, now()),
          source_updated_at = incoming_updated_at
      where id = existing.id;
      destination := existing.id;
      action := 'archived';
    end if;
  else
    dob := nullif(p_record ->> 'date_of_birth', '')::date;
    sex_value := lower(nullif(trim(p_record ->> 'sex'), ''));
    if dob is null or dob > current_date or sex_value not in ('female', 'male')
       or length(trim(coalesce(p_record ->> 'name', ''))) not between 1 and 80 then
      raise exception using errcode = '22023', message = 'Invalid child details';
    end if;

    select * into mother_row from public.mother m
    where m.source_project = 'dawa_mom' and m.source_mother_id = source_mother
      and m.source_deleted_at is null
    limit 1;
    if mother_row.id is null then
      raise exception using errcode = 'P0002', message = 'Mapped patient was not found';
    end if;

    if existing.id is null then
      insert into public.children (
        mother_id, name, sex, date_of_birth, birth_weight_kg, birth_length_cm,
        place_of_birth, source_project, source_child_id, source_updated_at
      ) values (
        mother_row.id, trim(p_record ->> 'name'), sex_value, dob,
        nullif(p_record ->> 'birth_weight_kg', '')::numeric,
        nullif(p_record ->> 'birth_length_cm', '')::numeric,
        nullif(trim(coalesce(p_record ->> 'place_of_birth', '')), ''),
        'dawa_mom', source_child, incoming_updated_at
      ) returning id into destination;
      action := 'inserted';
    elsif existing.source_updated_at is not null and incoming_updated_at <= existing.source_updated_at then
      destination := existing.id;
      action := 'stale_noop';
    else
      update public.children
      set mother_id = mother_row.id,
          name = trim(p_record ->> 'name'),
          sex = sex_value,
          date_of_birth = dob,
          birth_weight_kg = nullif(p_record ->> 'birth_weight_kg', '')::numeric,
          birth_length_cm = nullif(p_record ->> 'birth_length_cm', '')::numeric,
          place_of_birth = nullif(trim(coalesce(p_record ->> 'place_of_birth', '')), ''),
          source_updated_at = incoming_updated_at,
          source_deleted_at = null
      where id = existing.id;
      destination := existing.id;
      action := 'updated';
    end if;
  end if;

  result_payload := jsonb_build_object(
    'ok', true, 'event_id', p_event_id, 'event_type', normalized_event,
    'action', action, 'child_id', destination);
  insert into public.integration_processed_events (
    source, event_id, event_type, aggregate_id, destination_id, result
  ) values (
    'dawa_mom', p_event_id, normalized_event, source_child, destination::text, result_payload
  ) on conflict (source, event_id) do nothing;
  return result_payload;
end;
$$;
revoke all on function public.apply_dawa_mom_child(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.apply_dawa_mom_child(uuid, text, jsonb) to service_role;

comment on table public.children is
  'Children followed from a mother''s record. Mother-entered children arrive from Dawa Mom; clinician-created children sync back to Dawa Mom.';
comment on table public.child_immunizations is
  'Clinician-recorded immunisations. Never hard-deleted: corrections void the row with a reason.';
comment on table public.child_growth_measurements is
  'Clinician-recorded growth measurements. Never hard-deleted: corrections void the row with a reason.';
comment on table public.child_vaccine_schedule is
  'Routine immunisation schedule (Zambia EPI defaults), identical to the Dawa Mom seed. MUST be verified against current MoH guidance before release.';

notify pgrst, 'reload schema';

commit;
