-- Head circumference on growth measurements (MwanaLink growth charts).
--
-- Adds an optional head circumference (cm) to clinician-recorded growth, so the
-- app can chart head circumference-for-age (WHO Child Growth Standards) and
-- sync the value to DawaMom. Additive only: existing rows keep a null value.
-- Depends on 202612010002_add_child_health_id.sql (the sync trigger below is
-- that migration's version plus the new field).

alter table public.child_growth_measurements
  add column if not exists head_circumference_cm numeric(4, 1);

alter table public.child_growth_measurements
  drop constraint if exists child_growth_head_check;
alter table public.child_growth_measurements
  add constraint child_growth_head_check check (
    head_circumference_cm is null or head_circumference_cm between 20 and 60
  );

alter table public.child_growth_measurements
  drop constraint if exists child_growth_has_value_check;
alter table public.child_growth_measurements
  add constraint child_growth_has_value_check check (
    weight_kg is not null or length_height_cm is not null or muac_cm is not null
    or head_circumference_cm is not null
  );

drop index if exists public.child_growth_duplicate_uidx;
create unique index if not exists child_growth_duplicate_uidx
  on public.child_growth_measurements(
    child_id, measured_on, coalesce(weight_kg, -1), coalesce(length_height_cm, -1),
    coalesce(muac_cm, -1), coalesce(head_circumference_cm, -1)
  )
  where status = 'recorded';

comment on column public.child_growth_measurements.head_circumference_cm is
  'Occipitofrontal head circumference in cm, optional. Charted against WHO head circumference-for-age.';

-- The RPC gains a trailing optional parameter; the old signature is replaced.
drop function if exists public.record_child_growth_measurement(
  uuid, date, numeric, numeric, text, numeric, text);

create or replace function public.record_child_growth_measurement(
  p_child_id uuid,
  p_measured_on date,
  p_weight_kg numeric default null,
  p_length_height_cm numeric default null,
  p_measurement_position text default null,
  p_muac_cm numeric default null,
  p_facility_name text default null,
  p_head_circumference_cm numeric default null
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
  if p_weight_kg is null and p_length_height_cm is null and p_muac_cm is null
     and p_head_circumference_cm is null then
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
  if p_head_circumference_cm is not null and p_head_circumference_cm not between 20 and 60 then
    raise exception using errcode = '22023', message = 'Head circumference must be between 20 and 60 cm';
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
      and g.head_circumference_cm is not distinct from p_head_circumference_cm
  ) then
    raise exception using errcode = '23505', message = 'This measurement is already recorded for that date';
  end if;

  select * into ctx from public.child_health_clinician_context();
  insert into public.child_growth_measurements (
    child_id, measured_on, weight_kg, length_height_cm, measurement_position,
    muac_cm, head_circumference_cm, facility_name, clinic_id, recorded_by, recorded_by_name
  ) values (
    p_child_id, p_measured_on, p_weight_kg, p_length_height_cm, position_value,
    p_muac_cm, p_head_circumference_cm,
    left(coalesce(nullif(trim(coalesce(p_facility_name, '')), ''), ctx.clinic_name), 160),
    ctx.clinic_id, auth.uid(), ctx.clinician_name
  ) returning id into new_id;
  return new_id;
end;
$$;

revoke all on function public.record_child_growth_measurement(
  uuid, date, numeric, numeric, text, numeric, text, numeric) from public, anon;
grant execute on function public.record_child_growth_measurement(
  uuid, date, numeric, numeric, text, numeric, text, numeric) to authenticated;

-- Growth events now carry head circumference to DawaMom.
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
        'place_of_birth', new.place_of_birth, 'source_updated_at', new.updated_at,
        'child_health_id', new.child_health_id));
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
        'head_circumference_cm', new.head_circumference_cm,
        'facility_name', new.facility_name, 'recorded_by_name', new.recorded_by_name,
        'void_reason', new.void_reason, 'voided_at', new.voided_at,
        'voided_by_name', new.voided_by_name, 'source_updated_at', new.updated_at));
  end if;
  return new;
end;
$$;

revoke all on function public.enqueue_child_record_sync() from public;

drop trigger if exists enqueue_child_record_sync on public.child_growth_measurements;
create trigger enqueue_child_record_sync
  after insert or update of status, measured_on, weight_kg, length_height_cm,
    measurement_position, muac_cm, head_circumference_cm
  on public.child_growth_measurements
  for each row execute function public.enqueue_child_record_sync();
