-- Child Health ID and QR lookup (feature/child-qr-lookup).
--
-- Existing-data impact: every existing child gets a new random ID. Children
-- from DawaMom keep DawaMom's ID (carried in child.upsert); clinician-created
-- children send theirs to DawaMom.

begin;

-- Child Health ID: random and opaque (no name, date or phone), e.g. DWC-7KQM-X3PA.
-- The alphabet leaves out 0/O and 1/I/L so the ID can be read out at the clinic.
create or replace function public.generate_child_health_id()
returns text
language plpgsql
volatile
set search_path = public
as $$
declare
  alphabet constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  hex text := replace(gen_random_uuid()::text, '-', '');
  code text := '';
  i integer;
begin
  for i in 0..7 loop
    code := code || substr(alphabet, (('x' || substr(hex, i * 2 + 1, 2))::bit(8)::integer % 31) + 1, 1);
  end loop;
  return 'DWC-' || substr(code, 1, 4) || '-' || substr(code, 5, 4);
end;
$$;

-- Accepts "dwc7kqmx3pa", "DWC-7KQM-X3PA" or a scanned "dawa-child:DWC-7KQM-X3PA".
create or replace function public.normalize_child_health_id(p_value text)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when length(c) = 11 and left(c, 3) = 'DWC'
      then 'DWC-' || substr(c, 4, 4) || '-' || substr(c, 8, 4)
    else null
  end
  from (
    select upper(regexp_replace(regexp_replace(coalesce(p_value, ''), '^dawa-child:', '', 'i'), '[^A-Za-z0-9]', '', 'g')) as c
  ) normalized;
$$;

alter table public.children add column if not exists child_health_id text;
update public.children set child_health_id = public.generate_child_health_id()
where child_health_id is null;
alter table public.children alter column child_health_id set default public.generate_child_health_id();
alter table public.children alter column child_health_id set not null;
alter table public.children drop constraint if exists children_child_health_id_format_check;
alter table public.children add constraint children_child_health_id_format_check
  check (child_health_id ~ '^DWC-[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$');
create unique index if not exists children_child_health_id_uidx on public.children(child_health_id);

comment on column public.children.child_health_id is
  'Opaque Child Health ID shown as a QR code to mothers and used by clinicians to find the child. Carries no personal data. Shared across DawaMom and DawaClinician through child sync.';

-- Keep DawaMom's ID for mother-entered children (202611300001 body; only the
-- insert changes).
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
        place_of_birth, source_project, source_child_id, source_updated_at,
        child_health_id
      ) values (
        mother_row.id, trim(p_record ->> 'name'), sex_value, dob,
        nullif(p_record ->> 'birth_weight_kg', '')::numeric,
        nullif(p_record ->> 'birth_length_cm', '')::numeric,
        nullif(trim(coalesce(p_record ->> 'place_of_birth', '')), ''),
        'dawa_mom', source_child, incoming_updated_at,
        coalesce(
          public.normalize_child_health_id(p_record ->> 'child_health_id'),
          public.generate_child_health_id()
        )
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

-- Clinician-created children send their ID to DawaMom.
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
        'facility_name', new.facility_name, 'recorded_by_name', new.recorded_by_name,
        'void_reason', new.void_reason, 'voided_at', new.voided_at,
        'voided_by_name', new.voided_by_name, 'source_updated_at', new.updated_at));
  end if;
  return new;
end;
$$;

revoke all on function public.enqueue_child_record_sync() from public;

-- Finds a child by Child Health ID (typed or scanned). Same access rule as
-- the child record itself; returns only what the lookup screen shows.
create or replace function public.find_child_by_health_id(p_child_health_id text)
returns table (child_id uuid, name text, date_of_birth date, mother_name text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  normalized text := public.normalize_child_health_id(p_child_health_id);
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if normalized is null then
    raise exception using errcode = '22023', message = 'Enter a Child Health ID like DWC-7KQM-X3PA';
  end if;
  return query
  select c.id, c.name, c.date_of_birth, m.name
  from public.children c
  left join public.mother m on m.id = c.mother_id
  where c.child_health_id = normalized
    and c.source_deleted_at is null;
end;
$$;

revoke all on function public.find_child_by_health_id(text) from public, anon;
grant execute on function public.find_child_by_health_id(text) to authenticated;

notify pgrst, 'reload schema';

commit;
