-- Minimal two-way sync for confidential (HIV) follow-up. SWITCHED OFF.
-- NOT DEPLOYED. Depends on 202612120009. Nothing is queued or applied while
-- app_feature_flags('hiv_followup') is false.
--
-- To DawaMom ('confidential_followup.upsert'), only:
--   mother_followup (bool), and per DawaMom child: followup_active (bool),
--   next_step_key (a hei_schedule key) and next_visit_on (date).
--   No status, results, risk group, feeding or outcome ever leave Clinician.
-- From DawaMom: the mother's own opt-in self-report (positive / negative /
--   removed). It never overwrites a clinician-recorded status.
-- Every send and receive is written to hiv_access_log (user_id null).
begin;

do $$
declare
  def text;
  values_found text[];
begin
  select pg_get_constraintdef(oid) into def from pg_constraint
  where conname = 'clinician_integration_outbox_event_type_check'
    and conrelid = 'public.integration_outbox'::regclass;
  if def is not null then
    values_found := array(select (regexp_matches(def, '''([^'']+)''', 'g'))[1]);
    alter table public.integration_outbox
      drop constraint clinician_integration_outbox_event_type_check;
    execute format(
      'alter table public.integration_outbox add constraint clinician_integration_outbox_event_type_check check (event_type in (%s))',
      (select string_agg(quote_literal(v), ', ' order by v)
       from (select distinct v from unnest(values_found || array['confidential_followup.upsert']) v) d));
  end if;

  select pg_get_constraintdef(oid) into def from pg_constraint
  where conname = 'clinician_integration_outbox_aggregate_type_check'
    and conrelid = 'public.integration_outbox'::regclass;
  if def is not null then
    values_found := array(select (regexp_matches(def, '''([^'']+)''', 'g'))[1]);
    alter table public.integration_outbox
      drop constraint clinician_integration_outbox_aggregate_type_check;
    execute format(
      'alter table public.integration_outbox add constraint clinician_integration_outbox_aggregate_type_check check (aggregate_type in (%s))',
      (select string_agg(quote_literal(v), ', ' order by v)
       from (select distinct v from unnest(values_found || array['confidential_followup']) v) d));
  end if;
end $$;

-- The next schedule step not yet recorded, for a child.
create or replace function public.hei_next_step(p_child_id uuid)
returns table (step_key text, due_on date)
language sql stable security definer set search_path = public as $$
  select h.key,
         case when h.after_breastfeeding_days is not null
              then e.breastfeeding_stopped_on + h.after_breastfeeding_days
              else c.date_of_birth + coalesce(h.age_days, 0) end
  from public.child_hiv_exposure e
  join public.children c on c.id = e.child_id
  join public.hei_schedule h on h.active
  where e.child_id = p_child_id
    and e.outcome is null
    and (h.after_breastfeeding_days is null or e.breastfeeding_stopped_on is not null)
    and not exists (
      select 1 from public.child_hiv_events ev
      where ev.child_id = e.child_id and ev.schedule_key = h.key and ev.voided_at is null)
  order by 2, h.sort_order
  limit 1;
$$;
revoke all on function public.hei_next_step(uuid) from public, anon, authenticated;

create or replace function public.enqueue_confidential_followup(p_mother_id text)
returns void language plpgsql security definer set search_path = public as $$
declare
  mid text := public.ref_id(p_mother_id);
  dawa_mom_mother text;
  event uuid := gen_random_uuid();
  kids jsonb;
begin
  if not public.feature_enabled('hiv_followup') then return; end if;
  select m.source_mother_id into dawa_mom_mother from public.mother m
  where m.id = mid and m.source_project = 'dawa_mom'
    and nullif(trim(m.source_mother_id), '') is not null;
  if dawa_mom_mother is null then return; end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'source_child_id', c.source_child_id,
           'followup_active', e.child_id is not null and e.outcome is null,
           'next_step_key', n.step_key,
           'next_visit_on', n.due_on)), '[]'::jsonb)
    into kids
  from public.children c
  left join public.child_hiv_exposure e on e.child_id = c.id
  left join lateral public.hei_next_step(c.id) n on true
  where c.mother_id in (mid, 'mother/' || mid)
    and c.source_project = 'dawa_mom'
    and nullif(trim(c.source_child_id), '') is not null
    and c.source_deleted_at is null;

  insert into public.integration_outbox (event_id, event_type, aggregate_type, aggregate_id, payload)
  values (event, 'confidential_followup.upsert', 'confidential_followup', mid,
    jsonb_build_object(
      'event_id', event,
      'event_type', 'confidential_followup.upsert',
      'source_mother_id', dawa_mom_mother,
      'mother_followup', exists (select 1 from public.mother_hiv_status s
                                 where s.mother_id = mid and s.status = 'positive'),
      'children', kids,
      'source_updated_at', now()));
  insert into public.hiv_access_log (user_id, mother_id, action)
  values (auth.uid(), mid, 'sync_to_dawa_mom');
end;
$$;
revoke all on function public.enqueue_confidential_followup(text) from public, anon, authenticated;

create or replace function public.queue_confidential_followup()
returns trigger language plpgsql security definer set search_path = public as $$
declare mid text;
begin
  if tg_table_name = 'child_hiv_events' then
    select e.mother_id into mid from public.child_hiv_exposure e
    where e.child_id = coalesce(new.child_id, old.child_id);
  else
    mid := coalesce(new.mother_id, old.mother_id);
  end if;
  if mid is not null then perform public.enqueue_confidential_followup(mid); end if;
  return coalesce(new, old);
end;
$$;
revoke all on function public.queue_confidential_followup() from public, anon, authenticated;

drop trigger if exists mother_hiv_status_sync on public.mother_hiv_status;
create trigger mother_hiv_status_sync after insert or update or delete on public.mother_hiv_status
  for each row execute function public.queue_confidential_followup();
drop trigger if exists child_hiv_exposure_sync on public.child_hiv_exposure;
create trigger child_hiv_exposure_sync after insert or update or delete on public.child_hiv_exposure
  for each row execute function public.queue_confidential_followup();
drop trigger if exists child_hiv_events_sync on public.child_hiv_events;
create trigger child_hiv_events_sync after insert or update on public.child_hiv_events
  for each row execute function public.queue_confidential_followup();

-- From DawaMom: her own answer. Service role only. Idempotent per event.
create or replace function public.apply_dawa_mom_self_report(
  p_event_id uuid, p_source_mother_id uuid, p_self_status text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  mid text;
  existing text;
  outcome jsonb;
begin
  if p_event_id is null or p_source_mother_id is null
     or (p_self_status is not null and p_self_status not in ('positive', 'negative')) then
    raise exception using errcode = '22023', message = 'Invalid self-report';
  end if;
  if not public.feature_enabled('hiv_followup') then
    return jsonb_build_object('ok', true, 'applied', false, 'reason', 'disabled');
  end if;
  select m.id into mid from public.mother m
  where m.source_project = 'dawa_mom' and m.source_mother_id = p_source_mother_id::text;
  if mid is null then
    raise exception using errcode = 'P0002', message = 'Mapped patient was not found';
  end if;
  perform pg_advisory_xact_lock(hashtext('hiv_self_report:' || mid));
  select result into outcome from public.integration_processed_events
  where source = 'dawa_mom' and event_id = p_event_id;
  if outcome is not null then return outcome; end if;

  select source into existing from public.mother_hiv_status where mother_id = mid;
  if existing = 'clinician' then
    outcome := jsonb_build_object('ok', true, 'applied', false, 'reason', 'clinician_record_kept');
  elsif p_self_status is null then
    delete from public.mother_hiv_status where mother_id = mid and source = 'dawa_mom_self_report';
    outcome := jsonb_build_object('ok', true, 'applied', true);
  else
    insert into public.mother_hiv_status (mother_id, status, source, recorded_at)
    values (mid, p_self_status, 'dawa_mom_self_report', now())
    on conflict (mother_id) do update set status = excluded.status, recorded_at = now()
      where public.mother_hiv_status.source = 'dawa_mom_self_report';
    outcome := jsonb_build_object('ok', true, 'applied', true);
  end if;

  insert into public.integration_processed_events (source, event_id, event_type, aggregate_id, result)
  values ('dawa_mom', p_event_id, 'confidential_followup.self_report', mid, outcome);
  insert into public.hiv_access_log (user_id, mother_id, action)
  values (null, mid, 'sync_from_dawa_mom');
  return outcome;
end;
$$;
revoke all on function public.apply_dawa_mom_self_report(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.apply_dawa_mom_self_report(uuid, uuid, text) to service_role;

commit;
