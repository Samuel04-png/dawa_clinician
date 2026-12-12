-- Correct a child's birth details after they were saved, with a reason and an
-- audit trail.
--
-- Clinic-recorded children (source_project = 'clinician') are corrected here;
-- the existing enqueue_child_record_sync trigger sends the change to DawaMom.
-- Details a mother entered in DawaMom stay hers: she corrects them in the app,
-- so this function refuses them with a message saying so.
--
-- Depends on 202612070001_clinic_scoped_access.sql (can_access_child).

create table if not exists public.child_birth_corrections (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children(id) on delete cascade,
  reason text not null,
  previous jsonb not null,
  corrected jsonb not null,
  corrected_by uuid not null,
  corrected_by_name text,
  created_at timestamptz not null default now(),
  constraint child_birth_corrections_reason_check
    check (length(trim(reason)) between 5 and 500)
);

create index if not exists child_birth_corrections_child_idx
  on public.child_birth_corrections (child_id, created_at desc);

comment on table public.child_birth_corrections is
  'Audit trail of birth-detail corrections. Written only by correct_child_birth_details; never updated or deleted by clients.';

alter table public.child_birth_corrections enable row level security;

-- Read: whoever may see the child. No insert, update or delete policy: rows
-- come only from the security definer function below.
drop policy if exists child_birth_corrections_select on public.child_birth_corrections;
create policy child_birth_corrections_select on public.child_birth_corrections
  for select to authenticated using (public.can_access_child(child_id));

revoke all on public.child_birth_corrections from anon;
revoke insert, update, delete, truncate on public.child_birth_corrections from authenticated;
grant select on public.child_birth_corrections to authenticated;
grant all on public.child_birth_corrections to service_role;

create or replace function public.correct_child_birth_details(
  p_child_id uuid,
  p_name text,
  p_sex text,
  p_date_of_birth date,
  p_birth_weight_kg numeric,
  p_birth_length_cm numeric,
  p_place_of_birth text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  child_row public.children%rowtype;
  ctx record;
  reason text := trim(coalesce(p_reason, ''));
  new_name text := trim(coalesce(p_name, ''));
  new_place text := nullif(trim(coalesce(p_place_of_birth, '')), '');
  earliest_record date;
  before_row jsonb;
  after_row jsonb;
  correction_id uuid;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if length(reason) < 5 or length(reason) > 500 then
    raise exception using errcode = '22023', message = 'Give a reason of at least 5 characters';
  end if;
  if length(new_name) not between 1 and 80 then
    raise exception using errcode = '22023', message = 'Enter the child''s name';
  end if;
  if p_sex not in ('female', 'male') then
    raise exception using errcode = '22023', message = 'Choose girl or boy';
  end if;
  if p_date_of_birth is null or p_date_of_birth > current_date then
    raise exception using errcode = '22023', message = 'Date of birth cannot be in the future';
  end if;
  if p_date_of_birth < current_date - interval '6 years' then
    raise exception using errcode = '22023', message = 'This record is for children under five';
  end if;
  if p_birth_weight_kg is not null and p_birth_weight_kg not between 0.3 and 7.0 then
    raise exception using errcode = '22023', message = 'Birth weight must be between 0.3 and 7 kg';
  end if;
  if p_birth_length_cm is not null and p_birth_length_cm not between 20 and 65 then
    raise exception using errcode = '22023', message = 'Birth length must be between 20 and 65 cm';
  end if;

  select * into child_row
  from public.children c
  where c.id = p_child_id
    and c.source_deleted_at is null
  for update;
  if child_row.id is null or not public.can_access_child(p_child_id) then
    raise exception using errcode = 'P0002', message = 'Child was not found';
  end if;
  if child_row.source_project <> 'clinician' then
    raise exception using
      errcode = '42501',
      message = 'The mother entered these details in DawaMom. Ask her to correct them in the app (Track, Baby, Birth details).';
  end if;

  select least(
    (select min(date_given) from public.child_immunizations
      where child_id = p_child_id and status = 'recorded'),
    (select min(measured_on) from public.child_growth_measurements
      where child_id = p_child_id and status = 'recorded')
  ) into earliest_record;
  if earliest_record is not null and p_date_of_birth > earliest_record then
    raise exception using
      errcode = '22023',
      message = 'Date of birth cannot be after a recorded vaccine or measurement';
  end if;

  before_row := jsonb_build_object(
    'name', child_row.name, 'sex', child_row.sex,
    'date_of_birth', child_row.date_of_birth,
    'birth_weight_kg', child_row.birth_weight_kg,
    'birth_length_cm', child_row.birth_length_cm,
    'place_of_birth', child_row.place_of_birth);
  after_row := jsonb_build_object(
    'name', new_name, 'sex', p_sex,
    'date_of_birth', p_date_of_birth,
    'birth_weight_kg', p_birth_weight_kg,
    'birth_length_cm', p_birth_length_cm,
    'place_of_birth', new_place);
  if before_row = after_row then
    raise exception using errcode = '22023', message = 'Nothing was changed';
  end if;

  select * into ctx from public.child_health_clinician_context();

  update public.children
  set name = new_name,
      sex = p_sex,
      date_of_birth = p_date_of_birth,
      birth_weight_kg = p_birth_weight_kg,
      birth_length_cm = p_birth_length_cm,
      place_of_birth = new_place
  where id = p_child_id;

  insert into public.child_birth_corrections (
    child_id, reason, previous, corrected, corrected_by, corrected_by_name
  ) values (
    p_child_id, reason, before_row, after_row, auth.uid(), ctx.clinician_name
  )
  returning id into correction_id;

  return correction_id;
end;
$$;

revoke all on function public.correct_child_birth_details(uuid, text, text, date, numeric, numeric, text, text)
  from public, anon;
grant execute on function public.correct_child_birth_details(uuid, text, text, date, numeric, numeric, text, text)
  to authenticated;
