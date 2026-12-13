-- Mirror of DawaMom care-plan items so clinicians see the mother's plan.
-- NOT DEPLOYED. Deploy with the sync-dawa-mom-care-item function, then set
-- DAWA_CLINICIAN_CARE_ITEM_URL on DawaMom (see docs/care-plan-sync.md).
--
-- Read-only for clinicians who can already see the mother
-- (can_access_mother); written only by the service role through
-- apply_dawa_mom_care_item, which is idempotent per event and ignores
-- updates older than the row it holds.
begin;

create table if not exists public.dawa_mom_care_plan_items (
  id uuid primary key default gen_random_uuid(),
  source_care_item_id uuid not null unique,
  mother_id text not null references public.mother(id) on delete cascade,
  care_type text not null,
  title text not null check (length(title) between 1 and 240),
  description text check (description is null or length(description) <= 4000),
  status text not null check (status in (
    'recommended', 'due', 'scheduled', 'completed', 'overdue', 'cancelled', 'dismissed'
  )),
  priority text not null check (priority in ('routine', 'standard', 'high', 'urgent')),
  due_at timestamptz,
  scheduled_at timestamptz,
  completed_at timestamptz,
  source_type text,
  source_appointment_id text,
  source_updated_at timestamptz not null,
  source_deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists dawa_mom_care_plan_items_mother_idx
  on public.dawa_mom_care_plan_items (mother_id, status, due_at)
  where source_deleted_at is null;

alter table public.dawa_mom_care_plan_items enable row level security;
revoke all on table public.dawa_mom_care_plan_items from public, anon, authenticated;
grant select on table public.dawa_mom_care_plan_items to authenticated;
grant all on table public.dawa_mom_care_plan_items to service_role;

drop policy if exists dawa_mom_care_plan_items_clinic_read on public.dawa_mom_care_plan_items;
create policy dawa_mom_care_plan_items_clinic_read on public.dawa_mom_care_plan_items
  for select to authenticated
  using (source_deleted_at is null and public.can_access_mother(mother_id));

create or replace function public.apply_dawa_mom_care_item(
  p_event_id uuid,
  p_event_type text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  previous_result jsonb;
  item_id uuid;
  source_mother text;
  mother_ref text;
  updated_at_in timestamptz;
  is_archive boolean;
  row_id uuid;
  applied boolean := false;
  result jsonb;
begin
  if p_event_id is null or p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception using errcode = '22023', message = 'Care item event is invalid';
  end if;
  if p_event_type not in ('care_item.upsert', 'care_item.archived') then
    raise exception using errcode = '22023', message = 'Unsupported care item event type';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_event_id::text, 0));
  select e.result into previous_result
  from public.integration_processed_events e
  where e.source = 'dawa_mom' and e.event_id = p_event_id;
  if previous_result is not null then
    return previous_result;
  end if;

  begin
    item_id := (p_payload ->> 'source_care_item_id')::uuid;
    updated_at_in := coalesce((p_payload ->> 'source_updated_at')::timestamptz, now());
  exception when others then
    raise exception using errcode = '22023', message = 'Care item identifiers are invalid';
  end;
  source_mother := nullif(trim(p_payload ->> 'source_mother_id'), '');
  if item_id is null or source_mother is null then
    raise exception using errcode = '22023', message = 'Care item identifiers are required';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('dawa-mom-care-item:' || item_id::text, 0));

  is_archive := p_event_type = 'care_item.archived'
    or nullif(p_payload ->> 'source_deleted_at', '') is not null;

  select m.id into mother_ref
  from public.mother m
  where m.source_project = 'dawa_mom'
    and m.source_mother_id = source_mother
    and m.source_deleted_at is null
  limit 1;

  if is_archive then
    update public.dawa_mom_care_plan_items c
    set source_deleted_at = coalesce(c.source_deleted_at, now()),
        source_updated_at = greatest(c.source_updated_at, updated_at_in),
        updated_at = now()
    where c.source_care_item_id = item_id
    returning c.id into row_id;
    applied := row_id is not null;
  else
    if mother_ref is null then
      raise exception using errcode = 'P0002', message = 'Mapped patient was not found';
    end if;
    if length(trim(coalesce(p_payload ->> 'title', ''))) = 0 then
      raise exception using errcode = '22023', message = 'Care item title is required';
    end if;

    insert into public.dawa_mom_care_plan_items as c (
      source_care_item_id, mother_id, care_type, title, description, status,
      priority, due_at, scheduled_at, completed_at, source_type,
      source_appointment_id, source_updated_at
    ) values (
      item_id,
      mother_ref,
      left(coalesce(nullif(p_payload ->> 'care_type', ''), 'other'), 60),
      left(trim(p_payload ->> 'title'), 240),
      left(nullif(p_payload ->> 'description', ''), 4000),
      coalesce(nullif(p_payload ->> 'status', ''), 'recommended'),
      coalesce(nullif(p_payload ->> 'priority', ''), 'routine'),
      nullif(p_payload ->> 'due_at', '')::timestamptz,
      nullif(p_payload ->> 'scheduled_at', '')::timestamptz,
      nullif(p_payload ->> 'completed_at', '')::timestamptz,
      left(nullif(p_payload ->> 'source_type', ''), 60),
      left(nullif(p_payload ->> 'source_appointment_id', ''), 120),
      updated_at_in
    )
    on conflict (source_care_item_id) do update
    set mother_id = excluded.mother_id,
        care_type = excluded.care_type,
        title = excluded.title,
        description = excluded.description,
        status = excluded.status,
        priority = excluded.priority,
        due_at = excluded.due_at,
        scheduled_at = excluded.scheduled_at,
        completed_at = excluded.completed_at,
        source_type = excluded.source_type,
        source_appointment_id = excluded.source_appointment_id,
        source_updated_at = excluded.source_updated_at,
        source_deleted_at = null,
        updated_at = now()
    where c.source_updated_at <= excluded.source_updated_at
    returning c.id into row_id;
    applied := row_id is not null;
    if row_id is null then
      select c.id into row_id from public.dawa_mom_care_plan_items c
      where c.source_care_item_id = item_id;
    end if;
  end if;

  result := jsonb_build_object(
    'ok', true,
    'event_id', p_event_id,
    'care_item_id', row_id,
    'applied', applied
  );

  insert into public.integration_processed_events (
    source, event_id, event_type, aggregate_id, destination_id, result
  ) values (
    'dawa_mom', p_event_id, p_event_type, item_id::text, row_id::text, result
  );
  return result;
end;
$$;

revoke all on function public.apply_dawa_mom_care_item(uuid, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.apply_dawa_mom_care_item(uuid, text, jsonb)
  to service_role;

commit;
