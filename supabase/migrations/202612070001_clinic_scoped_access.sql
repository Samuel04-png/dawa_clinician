-- Per-clinic access to patient records (MwanaLink feature a).
--
-- Rules agreed with Samuel (2026-12-06):
--   1. A clinician sees a mother, her pregnancy records and her children when
--      the mother is registered at, has an appointment or encounter at, or was
--      referred to the clinician's clinic. Admins see everyone.
--   2. A Child Health ID (QR or typed) lookup links the child's mother to the
--      clinician's clinic, and the lookup is logged.
--   3. Clinics have a district. District officers (assigned by admins only)
--      can read records linked to any clinic in their district.
--
-- A clinician also always sees records they created themselves (created_by),
-- so registration keeps working before the clinic link exists.
--
-- Depends on 202612060100 (admin role from app_metadata) and 202612010002
-- (Child Health ID). Service-role sync functions bypass RLS as before.

begin;

-- ---------------------------------------------------------------------------
-- 1. Helpers
-- ---------------------------------------------------------------------------

-- Firestore-style references are stored as 'mother/<id>'; plain ids too.
create or replace function public.ref_id(p_value text)
returns text
language sql
immutable
set search_path = public
as $$
  select nullif(regexp_replace(trim(coalesce(p_value, '')), '^[A-Za-z_]+/', ''), '');
$$;

create or replace function public.current_clinician_clinic_id()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select d.clinic_id from public.doctor d where d.id = public.current_clinician_id();
$$;
revoke all on function public.current_clinician_clinic_id() from public, anon;
grant execute on function public.current_clinician_clinic_id() to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Districts and district officers
-- ---------------------------------------------------------------------------

alter table public.clinic add column if not exists district text;
alter table public.clinic drop constraint if exists clinic_district_check;
alter table public.clinic add constraint clinic_district_check
  check (district is null or length(trim(district)) between 2 and 80);

create table if not exists public.district_officers (
  user_id uuid primary key references auth.users(id) on delete cascade,
  district text not null check (length(trim(district)) between 2 and 80),
  assigned_by uuid,
  assigned_at timestamptz not null default now()
);
alter table public.district_officers enable row level security;
revoke all on table public.district_officers from public, anon, authenticated;
grant select on table public.district_officers to authenticated;
grant all on table public.district_officers to service_role;
drop policy if exists district_officers_read on public.district_officers;
create policy district_officers_read on public.district_officers
  for select to authenticated
  using (user_id = auth.uid() or public.current_clinician_is_admin());

create or replace function public.current_district_officer_district()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select lower(trim(o.district)) from public.district_officers o where o.user_id = auth.uid();
$$;
revoke all on function public.current_district_officer_district() from public, anon;
grant execute on function public.current_district_officer_district() to authenticated;

-- Admin only. p_district null removes the role.
create or replace function public.set_district_officer(p_email text, p_district text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target uuid;
  district_text text := nullif(trim(coalesce(p_district, '')), '');
begin
  if not public.current_clinician_is_admin() then
    raise exception using errcode = '42501', message = 'Only admins can assign district officers';
  end if;
  select u.id into target from auth.users u where lower(u.email) = lower(trim(coalesce(p_email, '')));
  if target is null then
    raise exception using errcode = 'P0002', message = 'No account uses this email';
  end if;
  if district_text is null then
    delete from public.district_officers where user_id = target;
    return jsonb_build_object('user_id', target, 'district', null);
  end if;
  if length(district_text) not between 2 and 80 then
    raise exception using errcode = '22023', message = 'Enter a district name';
  end if;
  insert into public.district_officers (user_id, district, assigned_by)
  values (target, district_text, auth.uid())
  on conflict (user_id) do update
    set district = excluded.district, assigned_by = excluded.assigned_by, assigned_at = now();
  return jsonb_build_object('user_id', target, 'district', district_text);
end;
$$;
revoke all on function public.set_district_officer(text, text) from public, anon;
grant execute on function public.set_district_officer(text, text) to authenticated;

create or replace function public.set_clinic_district(p_clinic_id text, p_district text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  district_text text := nullif(trim(coalesce(p_district, '')), '');
begin
  if not public.current_clinician_is_admin() then
    raise exception using errcode = '42501', message = 'Only admins can set a clinic''s district';
  end if;
  update public.clinic set district = district_text where id = p_clinic_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Clinic not found';
  end if;
end;
$$;
revoke all on function public.set_clinic_district(text, text) from public, anon;
grant execute on function public.set_clinic_district(text, text) to authenticated;

create or replace function public.list_district_officers()
returns table (user_id uuid, email text, district text, assigned_at timestamptz)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.current_clinician_is_admin() then
    raise exception using errcode = '42501', message = 'Only admins can see district officers';
  end if;
  return query
  select o.user_id, u.email::text, o.district, o.assigned_at
  from public.district_officers o join auth.users u on u.id = o.user_id
  order by lower(o.district), lower(u.email);
end;
$$;
revoke all on function public.list_district_officers() from public, anon;
grant execute on function public.list_district_officers() to authenticated;

-- Admin only: put a clinician account in a clinic (null removes it).
create or replace function public.set_clinician_clinic(p_doctor_id text, p_clinic_id text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  clinic_row public.clinic%rowtype;
begin
  if not public.current_clinician_is_admin() then
    raise exception using errcode = '42501', message = 'Only admins can change a clinician''s clinic';
  end if;
  if p_clinic_id is not null then
    select * into clinic_row from public.clinic where id = p_clinic_id;
    if clinic_row.id is null then
      raise exception using errcode = 'P0002', message = 'Clinic not found';
    end if;
  end if;
  update public.doctor
  set clinic_id = clinic_row.id,
      clinic_name = coalesce(clinic_row.name, clinic_name)
  where id = p_doctor_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Clinician not found';
  end if;
end;
$$;
revoke all on function public.set_clinician_clinic(text, text) from public, anon;
grant execute on function public.set_clinician_clinic(text, text) to authenticated;

-- Clinic names and districts stay readable to signed-in users (registration
-- picks a clinic); only admins change them.
drop policy if exists "authenticated users can manage clinics" on public.clinic;
drop policy if exists clinic_read on public.clinic;
create policy clinic_read on public.clinic for select to authenticated using (true);
drop policy if exists clinic_admin_write on public.clinic;
create policy clinic_admin_write on public.clinic for all to authenticated
  using (public.current_clinician_is_admin())
  with check (public.current_clinician_is_admin());

-- ---------------------------------------------------------------------------
-- 3. Which clinics may see which mother
-- ---------------------------------------------------------------------------

create table if not exists public.mother_clinic_access (
  mother_id text not null references public.mother(id) on delete cascade,
  clinic_id text not null references public.clinic(id) on delete cascade,
  reason text not null,
  granted_by uuid,
  created_at timestamptz not null default now(),
  primary key (mother_id, clinic_id),
  constraint mother_clinic_access_reason_check check (
    reason in ('registered', 'appointment', 'encounter', 'referral', 'lookup', 'backfill')
  )
);
create index if not exists mother_clinic_access_clinic_idx
  on public.mother_clinic_access (clinic_id);

alter table public.mother_clinic_access enable row level security;
revoke all on table public.mother_clinic_access from public, anon, authenticated;
grant select on table public.mother_clinic_access to authenticated;
grant all on table public.mother_clinic_access to service_role;
drop policy if exists mother_clinic_access_read on public.mother_clinic_access;
create policy mother_clinic_access_read on public.mother_clinic_access
  for select to authenticated
  using (clinic_id = public.current_clinician_clinic_id() or public.current_clinician_is_admin());

create or replace function public.grant_mother_clinic_access(
  p_mother_id text,
  p_clinic_id text,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.mother_clinic_access (mother_id, clinic_id, reason, granted_by)
  select m.id, c.id, p_reason, auth.uid()
  from public.mother m, public.clinic c
  where m.id = public.ref_id(p_mother_id) and c.id = public.ref_id(p_clinic_id)
  on conflict (mother_id, clinic_id) do nothing;
end;
$$;
revoke all on function public.grant_mother_clinic_access(text, text, text)
  from public, anon, authenticated;

alter table public.mother add column if not exists created_by uuid default auth.uid();
alter table public.first_encounter add column if not exists created_by uuid default auth.uid();
alter table public.parity add column if not exists created_by uuid default auth.uid();
alter table public.encounter add column if not exists created_by uuid default auth.uid();

create or replace function public.can_access_mother(p_mother_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  with target as (
    select m.id, m.created_by, m."user_Id" as user_ref
    from public.mother m where m.id = public.ref_id(p_mother_id)
  )
  select auth.uid() is not null and exists (
    select 1 from target t
    where public.current_clinician_is_admin()
      or t.created_by = auth.uid()
      or public.ref_id(t.user_ref) = auth.uid()::text
      or exists (
        select 1 from public.mother_clinic_access a
        where a.mother_id = t.id and a.clinic_id = public.current_clinician_clinic_id()
      )
      or exists (
        select 1 from public.mother_clinic_access a
        join public.clinic c on c.id = a.clinic_id
        where a.mother_id = t.id
          and lower(trim(c.district)) = public.current_district_officer_district()
      )
  );
$$;
revoke all on function public.can_access_mother(text) from public, anon;
grant execute on function public.can_access_mother(text) to authenticated;

create or replace function public.can_access_first_encounter(p_first_encounter_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and exists (
    select 1 from public.first_encounter f
    where f.id = public.ref_id(p_first_encounter_id)
      and (
        f.created_by = auth.uid()
        or public.current_clinician_is_admin()
        or public.can_access_mother(f."mother_Id")
        or exists (
          select 1 from public.mother m
          where public.ref_id(m.first_encounter_id) = f.id and public.can_access_mother(m.id)
        )
      )
  );
$$;
revoke all on function public.can_access_first_encounter(text) from public, anon;
grant execute on function public.can_access_first_encounter(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Links are added automatically
-- ---------------------------------------------------------------------------

create or replace function public.link_mother_clinic_from_row()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  mother_ref text;
  clinic_ref text;
  reason_text text;
begin
  if tg_table_name = 'mother' then
    mother_ref := new.id;
    reason_text := 'registered';
    clinic_ref := public.current_clinician_clinic_id();
    if clinic_ref is null and new.clinic_name is not null then
      select c.id into clinic_ref from public.clinic c
      where lower(trim(c.name)) = lower(trim(new.clinic_name)) limit 1;
    end if;
  elsif tg_table_name = 'appointments' then
    reason_text := 'appointment';
    select m.id into mother_ref from public.mother m
    where m.id in (public.ref_id(new.mother_id), public.ref_id(new."mother_Id"),
                   public.ref_id(new.patient_record_id))
    limit 1;
    select c.id into clinic_ref from public.clinic c where c.id = public.ref_id(new.clinic_record_id);
    if clinic_ref is null then
      select d.clinic_id into clinic_ref from public.doctor d
      where d.id = public.ref_id(coalesce(new.assigned_doctor_id, new.doctor_id));
    end if;
  else
    reason_text := 'encounter';
    mother_ref := new.mother_id;
    select c.id into clinic_ref from public.clinic c where c.id = public.ref_id(new.clinic_id);
    if clinic_ref is null then
      select d.clinic_id into clinic_ref from public.doctor d where d.id = public.ref_id(new.doctor_id);
    end if;
    if clinic_ref is null then
      clinic_ref := public.current_clinician_clinic_id();
    end if;
  end if;
  if mother_ref is not null and clinic_ref is not null then
    perform public.grant_mother_clinic_access(mother_ref, clinic_ref, reason_text);
  end if;
  return new;
end;
$$;
revoke all on function public.link_mother_clinic_from_row() from public, anon, authenticated;

drop trigger if exists link_mother_clinic on public.mother;
create trigger link_mother_clinic after insert on public.mother
  for each row execute function public.link_mother_clinic_from_row();
drop trigger if exists link_mother_clinic on public.appointments;
create trigger link_mother_clinic
  after insert or update of mother_id, "mother_Id", patient_record_id, assigned_doctor_id,
    doctor_id, clinic_record_id
  on public.appointments
  for each row execute function public.link_mother_clinic_from_row();
drop trigger if exists link_mother_clinic on public.encounter;
create trigger link_mother_clinic
  after insert or update of mother_id, clinic_id, doctor_id on public.encounter
  for each row execute function public.link_mother_clinic_from_row();

-- ---------------------------------------------------------------------------
-- 5. Backfill from existing appointments, encounters and clinic names
-- ---------------------------------------------------------------------------

do $$
declare
  clinic_count integer;
  orphan_count integer;
  no_clinic_doctors integer;
  only_clinic text;
begin
  insert into public.mother_clinic_access (mother_id, clinic_id, reason)
  select distinct m.id, coalesce(c.id, d.clinic_id), 'appointment'
  from public.appointments a
  join public.mother m on m.id in (public.ref_id(a.mother_id), public.ref_id(a."mother_Id"),
                                   public.ref_id(a.patient_record_id))
  left join public.clinic c on c.id = public.ref_id(a.clinic_record_id)
  left join public.doctor d on d.id = public.ref_id(coalesce(a.assigned_doctor_id, a.doctor_id))
  where coalesce(c.id, d.clinic_id) is not null
    and exists (select 1 from public.clinic x where x.id = coalesce(c.id, d.clinic_id))
  on conflict do nothing;

  insert into public.mother_clinic_access (mother_id, clinic_id, reason)
  select distinct m.id, coalesce(c.id, d.clinic_id), 'encounter'
  from public.encounter e
  join public.mother m on m.id = public.ref_id(e.mother_id)
  left join public.clinic c on c.id = public.ref_id(e.clinic_id)
  left join public.doctor d on d.id = public.ref_id(e.doctor_id)
  where coalesce(c.id, d.clinic_id) is not null
    and exists (select 1 from public.clinic x where x.id = coalesce(c.id, d.clinic_id))
  on conflict do nothing;

  insert into public.mother_clinic_access (mother_id, clinic_id, reason)
  select m.id, c.id, 'registered'
  from public.mother m
  join public.clinic c on lower(trim(c.name)) = lower(trim(m.clinic_name))
  on conflict do nothing;

  -- With a single clinic every existing patient belongs to it; with several,
  -- unlinked patients stay admin-only until a clinic links them.
  select count(*), min(id) into clinic_count, only_clinic from public.clinic;
  if clinic_count = 1 then
    insert into public.mother_clinic_access (mother_id, clinic_id, reason)
    select m.id, only_clinic, 'backfill' from public.mother m
    on conflict do nothing;
  end if;

  select count(*) into orphan_count from public.mother m
  where not exists (select 1 from public.mother_clinic_access a where a.mother_id = m.id);
  select count(*) into no_clinic_doctors from public.doctor d
  where d.clinic_id is null or not exists (select 1 from public.clinic c where c.id = d.clinic_id);
  raise notice 'Clinic access: % clinic(s), % link(s), % mother(s) with no clinic (admin-only)',
    clinic_count, (select count(*) from public.mother_clinic_access), orphan_count;
  raise notice 'Clinicians with no clinic (see only what they create): %', no_clinic_doctors;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Policies
-- ---------------------------------------------------------------------------

create or replace function public.can_write_patient_records()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
    and (public.current_clinician_id() is not null or public.current_clinician_is_admin());
$$;
revoke all on function public.can_write_patient_records() from public, anon;
grant execute on function public.can_write_patient_records() to authenticated;

revoke all on table public.mother, public.first_encounter, public.parity, public.encounter from anon;
-- TRUNCATE ignores row security; the app never needs it (nor REFERENCES or TRIGGER).
revoke truncate, references, trigger on table public.mother, public.first_encounter,
  public.parity, public.encounter, public.clinic from authenticated, anon;

drop policy if exists "authenticated users can manage mothers" on public.mother;
drop policy if exists mother_select_clinic on public.mother;
drop policy if exists mother_insert_clinician on public.mother;
drop policy if exists mother_update_clinic on public.mother;
drop policy if exists mother_delete_clinic on public.mother;
-- created_by is checked on the row itself so an upsert's proposed row (not
-- yet in the table) is visible to the clinician creating it.
create policy mother_select_clinic on public.mother for select to authenticated
  using (created_by = auth.uid() or public.can_access_mother(id));
create policy mother_insert_clinician on public.mother for insert to authenticated
  with check (public.can_write_patient_records() and coalesce(created_by, auth.uid()) = auth.uid());
create policy mother_update_clinic on public.mother for update to authenticated
  using (public.can_write_patient_records() and public.can_access_mother(id))
  with check (public.can_write_patient_records());
create policy mother_delete_clinic on public.mother for delete to authenticated
  using (public.can_write_patient_records() and public.can_access_mother(id));

drop policy if exists "authenticated users can manage first encounters" on public.first_encounter;
drop policy if exists first_encounter_select_clinic on public.first_encounter;
drop policy if exists first_encounter_insert_clinician on public.first_encounter;
drop policy if exists first_encounter_update_clinic on public.first_encounter;
drop policy if exists first_encounter_delete_clinic on public.first_encounter;
create policy first_encounter_select_clinic on public.first_encounter for select to authenticated
  using (created_by = auth.uid() or public.can_access_first_encounter(id));
create policy first_encounter_insert_clinician on public.first_encounter for insert to authenticated
  with check (public.can_write_patient_records() and coalesce(created_by, auth.uid()) = auth.uid());
create policy first_encounter_update_clinic on public.first_encounter for update to authenticated
  using (public.can_write_patient_records() and public.can_access_first_encounter(id))
  with check (public.can_write_patient_records());
create policy first_encounter_delete_clinic on public.first_encounter for delete to authenticated
  using (public.can_write_patient_records() and public.can_access_first_encounter(id));

drop policy if exists "authenticated users can manage parity" on public.parity;
drop policy if exists parity_select_clinic on public.parity;
drop policy if exists parity_insert_clinician on public.parity;
drop policy if exists parity_update_clinic on public.parity;
drop policy if exists parity_delete_clinic on public.parity;
create policy parity_select_clinic on public.parity for select to authenticated
  using (created_by = auth.uid() or public.can_access_first_encounter(first_encounter_id));
create policy parity_insert_clinician on public.parity for insert to authenticated
  with check (public.can_write_patient_records() and coalesce(created_by, auth.uid()) = auth.uid());
create policy parity_update_clinic on public.parity for update to authenticated
  using (public.can_write_patient_records()
         and (created_by = auth.uid() or public.can_access_first_encounter(first_encounter_id)))
  with check (public.can_write_patient_records());
create policy parity_delete_clinic on public.parity for delete to authenticated
  using (public.can_write_patient_records()
         and (created_by = auth.uid() or public.can_access_first_encounter(first_encounter_id)));

create or replace function public.can_access_encounter(
  p_mother_id text, p_appointment_id text, p_created_by uuid
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (
    p_created_by = auth.uid()
    or public.current_clinician_is_admin()
    or public.can_access_mother(p_mother_id)
    or exists (
      select 1 from public.appointments a
      where a.id = public.ref_id(p_appointment_id)
        and a.assigned_doctor_id = public.current_clinician_id()
    )
  );
$$;
revoke all on function public.can_access_encounter(text, text, uuid) from public, anon;
grant execute on function public.can_access_encounter(text, text, uuid) to authenticated;

drop policy if exists "authenticated users can manage encounters" on public.encounter;
drop policy if exists encounter_select_clinic on public.encounter;
drop policy if exists encounter_insert_clinician on public.encounter;
drop policy if exists encounter_update_clinic on public.encounter;
drop policy if exists encounter_delete_clinic on public.encounter;
create policy encounter_select_clinic on public.encounter for select to authenticated
  using (public.can_access_encounter(mother_id, appointment_id, created_by));
create policy encounter_insert_clinician on public.encounter for insert to authenticated
  with check (public.can_write_patient_records()
              and coalesce(created_by, auth.uid()) = auth.uid()
              and (mother_id is null or public.can_access_mother(mother_id)
                   or exists (select 1 from public.appointments a
                              where a.id = public.ref_id(appointment_id)
                                and a.assigned_doctor_id = public.current_clinician_id())));
create policy encounter_update_clinic on public.encounter for update to authenticated
  using (public.can_write_patient_records()
         and public.can_access_encounter(mother_id, appointment_id, created_by))
  with check (public.can_write_patient_records());
create policy encounter_delete_clinic on public.encounter for delete to authenticated
  using (public.can_write_patient_records()
         and public.can_access_encounter(mother_id, appointment_id, created_by));

-- Children and their records follow the mother.
create or replace function public.can_access_child(p_child_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.children c
    where c.id = p_child_id
      and (public.can_access_child_health() or public.current_district_officer_district() is not null)
      and public.can_access_mother(c.mother_id)
  );
$$;
revoke all on function public.can_access_child(uuid) from public, anon;
grant execute on function public.can_access_child(uuid) to authenticated;

drop policy if exists children_select_clinicians on public.children;
create policy children_select_clinicians on public.children
  for select to authenticated using (public.can_access_child(id));
drop policy if exists child_immunizations_select_clinicians on public.child_immunizations;
create policy child_immunizations_select_clinicians on public.child_immunizations
  for select to authenticated using (public.can_access_child(child_id));
drop policy if exists child_growth_select_clinicians on public.child_growth_measurements;
create policy child_growth_select_clinicians on public.child_growth_measurements
  for select to authenticated using (public.can_access_child(child_id));

-- The child RPCs are security definer, so enforce the clinic rule on the
-- tables they write. Service-role sync (no auth.uid()) is unaffected.
create or replace function public.guard_child_clinic_access()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  mother_ref text;
begin
  if auth.uid() is null
     or coalesce(current_setting('dawa.integration_transition', true), '') = 'allowed'
     or coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
                 nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
                 '') = 'service_role' then
    return new;
  end if;
  if tg_table_name = 'children' then
    mother_ref := new.mother_id;
  else
    select c.mother_id into mother_ref from public.children c where c.id = new.child_id;
  end if;
  if not public.can_access_mother(mother_ref) then
    raise exception using errcode = '42501',
      message = 'This patient is not on your clinic''s records';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_child_clinic_access() from public, anon, authenticated;

drop trigger if exists guard_child_clinic_access on public.children;
create trigger guard_child_clinic_access before insert or update on public.children
  for each row execute function public.guard_child_clinic_access();
drop trigger if exists guard_child_clinic_access on public.child_immunizations;
create trigger guard_child_clinic_access before insert or update on public.child_immunizations
  for each row execute function public.guard_child_clinic_access();
drop trigger if exists guard_child_clinic_access on public.child_growth_measurements;
create trigger guard_child_clinic_access before insert or update on public.child_growth_measurements
  for each row execute function public.guard_child_clinic_access();

-- ---------------------------------------------------------------------------
-- 7. Child Health ID lookup links the clinic and is logged
-- ---------------------------------------------------------------------------

create table if not exists public.child_access_log (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children(id) on delete cascade,
  user_id uuid not null,
  clinic_id text,
  action text not null check (action in ('health_id_lookup')),
  granted_access boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists child_access_log_child_idx on public.child_access_log (child_id, created_at desc);
alter table public.child_access_log enable row level security;
revoke all on table public.child_access_log from public, anon, authenticated;
grant select on table public.child_access_log to authenticated;
grant all on table public.child_access_log to service_role;
drop policy if exists child_access_log_admin_read on public.child_access_log;
create policy child_access_log_admin_read on public.child_access_log
  for select to authenticated using (public.current_clinician_is_admin());

-- Was `stable`; it now writes the link and the log.
drop function if exists public.find_child_by_health_id(text);
create function public.find_child_by_health_id(p_child_health_id text)
returns table (child_id uuid, name text, date_of_birth date, mother_name text)
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  normalized text := public.normalize_child_health_id(p_child_health_id);
  found_child public.children%rowtype;
  my_clinic text := public.current_clinician_clinic_id();
  had_access boolean;
begin
  if not public.can_access_child_health() then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if normalized is null then
    raise exception using errcode = '22023', message = 'Enter a Child Health ID like DWC-7KQM-X3PA';
  end if;
  select * into found_child from public.children c
  where c.child_health_id = normalized and c.source_deleted_at is null;
  if found_child.id is null then
    return;
  end if;

  -- The ID is shown only on the mother's own phone, so presenting it is the
  -- mother's consent for this clinic to see the child's record.
  had_access := public.can_access_mother(found_child.mother_id);
  if not had_access and my_clinic is null then
    -- A clinician with no clinic cannot be given access by a lookup.
    raise exception using errcode = '42501',
      message = 'Your account is not linked to a clinic. Ask an admin to add you to one.';
  end if;
  if not had_access then
    perform public.grant_mother_clinic_access(found_child.mother_id, my_clinic, 'lookup');
  end if;
  insert into public.child_access_log (child_id, user_id, clinic_id, action, granted_access)
  values (found_child.id, auth.uid(), my_clinic, 'health_id_lookup', not had_access);

  return query
  select found_child.id, found_child.name, found_child.date_of_birth, m.name
  from public.mother m where m.id = found_child.mother_id;
  if not found then
    return query select found_child.id, found_child.name, found_child.date_of_birth, null::text;
  end if;
end;
$$;
revoke all on function public.find_child_by_health_id(text) from public, anon;
grant execute on function public.find_child_by_health_id(text) to authenticated;

notify pgrst, 'reload schema';

commit;
