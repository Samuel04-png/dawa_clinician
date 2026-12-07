-- Schedule admin: admins switch child schedule doses on or off and change due
-- ages without a release. Every change needs a reason, is kept in an
-- append-only audit table, and is sent to DawaMom through the existing outbox
-- so mothers' cards and reminders follow the same schedule.
--
-- Deploy AFTER 202612060100_secure_clinician_admin_role.sql: this RPC trusts
-- current_clinician_is_admin(), which that migration moves to auth
-- app_metadata.

begin;

create table if not exists public.child_vaccine_schedule_changes (
  id uuid primary key default gen_random_uuid(),
  vaccine_code text not null,
  dose_number integer not null,
  dose_label text not null,
  old_active boolean not null,
  new_active boolean not null,
  old_age_in_days integer,
  new_age_in_days integer,
  old_max_age_in_days integer,
  new_max_age_in_days integer,
  reason text not null,
  changed_by uuid not null,
  changed_by_name text,
  changed_at timestamptz not null default now(),
  constraint child_vaccine_schedule_changes_reason_check
    check (length(trim(reason)) between 5 and 500),
  constraint child_vaccine_schedule_changes_dose_fk
    foreign key (vaccine_code, dose_number)
    references public.child_vaccine_schedule (vaccine_code, dose_number)
);

create index if not exists child_vaccine_schedule_changes_recent_idx
  on public.child_vaccine_schedule_changes (changed_at desc);

comment on table public.child_vaccine_schedule_changes is
  'Append-only audit of admin changes to child_vaccine_schedule. Written only by update_child_vaccine_schedule.';

alter table public.child_vaccine_schedule_changes enable row level security;
revoke all on table public.child_vaccine_schedule_changes from public, anon, authenticated;
grant select on table public.child_vaccine_schedule_changes to authenticated;
grant all on table public.child_vaccine_schedule_changes to service_role;

drop policy if exists child_vaccine_schedule_changes_admin_read
  on public.child_vaccine_schedule_changes;
create policy child_vaccine_schedule_changes_admin_read
  on public.child_vaccine_schedule_changes
  for select to authenticated
  using (public.current_clinician_is_admin());

-- Outbox vocabulary: append to whatever the live constraints allow.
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
     from (select distinct v from unnest(values_found || array['child_schedule.upsert']) v) d)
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
     from (select distinct v from unnest(values_found || array['child_schedule']) v) d)
  );
end $$;

create or replace function public.update_child_vaccine_schedule(
  p_vaccine_code text,
  p_dose_number integer,
  p_active boolean,
  p_age_in_days integer,
  p_max_age_in_days integer,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  current_row public.child_vaccine_schedule%rowtype;
  updated_row public.child_vaccine_schedule%rowtype;
  reason_text text := trim(coalesce(p_reason, ''));
  admin_name text;
  change_id uuid;
  new_event_id uuid := gen_random_uuid();
begin
  if not public.current_clinician_is_admin() then
    raise exception using errcode = '42501', message = 'Only admins can change the schedule';
  end if;

  select * into current_row from public.child_vaccine_schedule
  where vaccine_code = upper(trim(coalesce(p_vaccine_code, '')))
    and dose_number = p_dose_number
  for update;
  if current_row.id is null then
    raise exception using errcode = 'P0002', message = 'This dose is not in the schedule';
  end if;

  if p_active is null then
    raise exception using errcode = '22023', message = 'Choose whether the dose is on or off';
  end if;
  if p_age_in_days is not null and p_age_in_days not between 0 and 1826 then
    raise exception using errcode = '22023', message = 'Due age must be between 0 and 1826 days (5 years)';
  end if;
  if p_active and p_age_in_days is null then
    raise exception using errcode = '22023', message = 'Set a due age before switching the dose on';
  end if;
  if p_max_age_in_days is not null and (
    p_age_in_days is null or p_max_age_in_days < p_age_in_days or p_max_age_in_days > 1826
  ) then
    raise exception using errcode = '22023', message = 'Latest age must be on or after the due age, and within 5 years';
  end if;
  if length(reason_text) not between 5 and 500 then
    raise exception using errcode = '22023', message = 'Give a reason of at least 5 characters';
  end if;
  if current_row.active = p_active
     and current_row.age_in_days is not distinct from p_age_in_days
     and current_row.max_age_in_days is not distinct from p_max_age_in_days then
    raise exception using errcode = '22023', message = 'Nothing has changed';
  end if;

  select nullif(trim(d.name), '') into admin_name
  from public.doctor d where d.id = public.current_clinician_id();
  if admin_name is null then
    select nullif(trim(u.display_name), '') into admin_name
    from public."user" u
    where u.id = auth.uid()::text or u.uid = auth.uid()::text
    limit 1;
  end if;

  update public.child_vaccine_schedule
  set active = p_active,
      age_in_days = p_age_in_days,
      max_age_in_days = p_max_age_in_days
  where id = current_row.id
  returning * into updated_row;

  insert into public.child_vaccine_schedule_changes (
    vaccine_code, dose_number, dose_label, old_active, new_active,
    old_age_in_days, new_age_in_days, old_max_age_in_days, new_max_age_in_days,
    reason, changed_by, changed_by_name
  ) values (
    updated_row.vaccine_code, updated_row.dose_number, updated_row.dose_label,
    current_row.active, updated_row.active,
    current_row.age_in_days, updated_row.age_in_days,
    current_row.max_age_in_days, updated_row.max_age_in_days,
    reason_text, auth.uid(), left(admin_name, 160)
  ) returning id into change_id;

  -- One aggregate per dose keeps changes to the same dose in order. The
  -- reason and admin name stay in DawaClinician.
  insert into public.integration_outbox (
    event_id, event_type, aggregate_type, aggregate_id, payload
  ) values (
    new_event_id, 'child_schedule.upsert', 'child_schedule',
    updated_row.vaccine_code || ':' || updated_row.dose_number,
    jsonb_build_object(
      'event_id', new_event_id,
      'event_type', 'child_schedule.upsert',
      'source', 'dawa_clinician',
      'vaccine_code', updated_row.vaccine_code,
      'dose_number', updated_row.dose_number,
      'active', updated_row.active,
      'age_in_days', updated_row.age_in_days,
      'max_age_in_days', updated_row.max_age_in_days,
      'source_updated_at', updated_row.updated_at
    )
  );

  return jsonb_build_object(
    'change_id', change_id,
    'vaccine_code', updated_row.vaccine_code,
    'dose_number', updated_row.dose_number,
    'active', updated_row.active,
    'age_in_days', updated_row.age_in_days,
    'max_age_in_days', updated_row.max_age_in_days
  );
end;
$$;

revoke all on function public.update_child_vaccine_schedule(text, integer, boolean, integer, integer, text)
  from public, anon;
grant execute on function public.update_child_vaccine_schedule(text, integer, boolean, integer, integer, text)
  to authenticated;

notify pgrst, 'reload schema';

commit;
