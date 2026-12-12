-- Clinician-booked visits reach the mother's DawaMom app.
--
-- NOT DEPLOYED: needs Samuel's OK. Deploy order: DawaMom migration
-- 202612120001_clinic_visits_from_clinician.sql and the updated
-- receive-dawa-clinician-appointment-status function first, then this
-- migration and process-dawa-mom-status-outbox.
--
-- When a clinician schedules a visit for a mother who came from DawaMom
-- (an encounter with status 'scheduled', or a clinician-created child clinic
-- appointment), or later moves, cancels or completes it, one
-- 'clinic_visit.upsert' event goes into integration_outbox. The existing
-- worker delivers it to DawaMom's appointment receiver.
--
-- The payload is deliberately small: visit id, DawaMom mother id, date,
-- time, clinic name, kind and status. No clinical notes or findings.
-- Mothers registered only in the clinic are skipped.

begin;

-- 1. Allow the new event and aggregate types (keeps every existing value).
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
     from (select distinct v from unnest(values_found || array['clinic_visit.upsert']) v) d)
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
     from (select distinct v from unnest(values_found || array['clinic_visit']) v) d)
  );
end $$;

-- 2. Queue one visit event (no-op for clinic-only mothers).
create or replace function public.enqueue_dawa_mom_clinic_visit(
  p_visit_id text,
  p_visit_kind text,
  p_mother_ref text,
  p_doctor_ref text,
  p_visit_date date,
  p_start_time time,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  dawa_mom_mother text;
  clinic_label text;
  normalized_status text;
  event uuid := gen_random_uuid();
begin
  if p_visit_id is null or p_visit_date is null then
    return;
  end if;

  select m.source_mother_id into dawa_mom_mother
  from public.mother m
  where m.id = public.ref_id(p_mother_ref)
    and m.source_project = 'dawa_mom'
    and nullif(trim(m.source_mother_id), '') is not null;
  if dawa_mom_mother is null then
    return;
  end if;

  select coalesce(nullif(trim(c.name), ''), nullif(trim(d.clinic_name), ''))
    into clinic_label
  from public.doctor d
  left join public.clinic c on c.id = d.clinic_id
  where d.id = public.ref_id(p_doctor_ref);

  normalized_status := case
    when lower(coalesce(p_status, '')) in ('cancelled', 'canceled', 'declined', 'missed') then 'cancelled'
    when lower(coalesce(p_status, '')) in ('completed', 'complete', 'done', 'attended') then 'completed'
    else 'scheduled'
  end;

  insert into public.integration_outbox (event_id, event_type, aggregate_type, aggregate_id, payload)
  values (
    event,
    'clinic_visit.upsert',
    'clinic_visit',
    p_visit_id,
    jsonb_strip_nulls(jsonb_build_object(
      'event_id', event,
      'event_type', 'clinic_visit.upsert',
      'source', 'dawa_clinician',
      'visit_id', p_visit_id,
      'source_mother_id', dawa_mom_mother,
      'visit_kind', p_visit_kind,
      'visit_date', p_visit_date,
      'start_time', to_char(p_start_time, 'HH24:MI'),
      'clinic_name', left(clinic_label, 120),
      'status', normalized_status,
      'source_updated_at', now()
    ))
  );
end;
$$;
revoke all on function public.enqueue_dawa_mom_clinic_visit(text, text, text, text, date, time, text)
  from public, anon, authenticated;

-- 3. Scheduled encounters (the "Schedule appointment" dialog).
create or replace function public.queue_encounter_visit_for_dawa_mom()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(new.is_instant, false) then
    return new;
  end if;
  if tg_op = 'INSERT' and lower(coalesce(new.status, '')) <> 'scheduled' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.date is not distinct from old.date
     and new.time is not distinct from old.time
     and new.status is not distinct from old.status then
    return new;
  end if;
  -- Never block the clinic's own write because of the DawaMom sync.
  begin
    perform public.enqueue_dawa_mom_clinic_visit(
      'encounter:' || new.id,
      'clinic_visit',
      new.mother_id,
      new.doctor_id,
      (new.date at time zone 'Africa/Lusaka')::date,
      (new.date at time zone 'Africa/Lusaka')::time,
      new.status
    );
  exception when others then
    raise warning 'DawaMom visit sync was not queued: %', sqlerrm;
  end;
  return new;
end;
$$;

drop trigger if exists queue_encounter_visit_for_dawa_mom on public.encounter;
create trigger queue_encounter_visit_for_dawa_mom
  after insert or update of date, time, status on public.encounter
  for each row execute function public.queue_encounter_visit_for_dawa_mom();

-- 4. Clinician-created appointments (child clinic visits). Appointments the
-- mother booked in DawaMom already sync through appointment.status.changed.
create or replace function public.queue_appointment_visit_for_dawa_mom()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(new.source_project, '') <> 'clinician' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and new.appointment_date is not distinct from old.appointment_date
     and new.start_time is not distinct from old.start_time
     and new.status is not distinct from old.status then
    return new;
  end if;
  -- Never block the clinic's own write because of the DawaMom sync.
  begin
    perform public.enqueue_dawa_mom_clinic_visit(
      'appointment:' || new.id,
      case when new.appointment_type = 'child_immunization' then 'child_immunization' else 'clinic_visit' end,
      coalesce(new.patient_record_id, new.mother_id, new."mother_Id"),
      coalesce(new.assigned_doctor_id, new.doctor_id),
      coalesce(new.appointment_date, (new.date at time zone 'Africa/Lusaka')::date),
      coalesce(new.start_time, (new.date at time zone 'Africa/Lusaka')::time),
      new.status
    );
  exception when others then
    raise warning 'DawaMom visit sync was not queued: %', sqlerrm;
  end;
  return new;
end;
$$;

drop trigger if exists queue_appointment_visit_for_dawa_mom on public.appointments;
create trigger queue_appointment_visit_for_dawa_mom
  after insert or update of appointment_date, start_time, status on public.appointments
  for each row execute function public.queue_appointment_visit_for_dawa_mom();

commit;
