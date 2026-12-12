-- HIV follow-up for mothers and HIV-exposed infants (HEI). SWITCHED OFF.
-- NOT DEPLOYED. Approved to build by Samuel (12 Dec 2026, Dr Kalisto and the
-- privacy review cleared). See docs/hiv-followup.md.
--
-- Privacy rules enforced here, not only in the app:
--   * Off until an admin sets app_feature_flags('hiv_followup') = true.
--   * Only clinicians holding app_metadata.hiv_care = true, at a clinic
--     linked to the mother (or who registered her). Admin role alone and
--     district officers are NOT enough.
--   * Tables have RLS on and no policies: every read and write goes through
--     the RPCs below, and every read and write is written to hiv_access_log.
--   * Nothing here writes to integration_outbox, notifications or SMS.
begin;

-- Feature flags (server side) ---------------------------------------------
create table if not exists public.app_feature_flags (
  key text primary key,
  enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
alter table public.app_feature_flags enable row level security;
revoke all on table public.app_feature_flags from public, anon, authenticated;
grant select on table public.app_feature_flags to authenticated;
drop policy if exists app_feature_flags_read on public.app_feature_flags;
create policy app_feature_flags_read on public.app_feature_flags
  for select to authenticated using (true);
insert into public.app_feature_flags (key, enabled)
values ('hiv_followup', false)
on conflict (key) do nothing;

create or replace function public.feature_enabled(p_key text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select f.enabled from public.app_feature_flags f where f.key = p_key), false);
$$;
revoke all on function public.feature_enabled(text) from public, anon;
grant execute on function public.feature_enabled(text) to authenticated, service_role;

-- Who may see HIV data ----------------------------------------------------
create or replace function public.current_clinician_has_hiv_care()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select lower(coalesce(au.raw_app_meta_data ->> 'hiv_care', 'false')) = 'true'
    from auth.users au where au.id = auth.uid()
  ), false) and public.current_clinician_id() is not null;
$$;

create or replace function public.can_access_hiv(p_mother_id text)
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null
    and public.feature_enabled('hiv_followup')
    and public.current_clinician_has_hiv_care()
    and exists (
      select 1 from public.mother m
      where m.id = public.ref_id(p_mother_id)
        and (
          m.created_by = auth.uid()
          or exists (
            select 1 from public.mother_clinic_access a
            where a.mother_id = m.id
              and a.clinic_id = public.current_clinician_clinic_id()
          )
        )
    );
$$;
revoke all on function public.current_clinician_has_hiv_care() from public, anon;
revoke all on function public.can_access_hiv(text) from public, anon;
grant execute on function public.current_clinician_has_hiv_care() to authenticated;
grant execute on function public.can_access_hiv(text) to authenticated;

-- Schedule (configuration, admin-editable) --------------------------------
create table if not exists public.hei_schedule (
  key text primary key,
  label text not null,
  kind text not null check (kind in ('test', 'medicine', 'check')),
  age_days integer,
  after_breastfeeding_days integer,
  guidance text not null,
  sort_order integer not null,
  active boolean not null default true,
  check (age_days is not null or after_breastfeeding_days is not null)
);
alter table public.hei_schedule enable row level security;
revoke all on table public.hei_schedule from public, anon, authenticated;
grant select on table public.hei_schedule to authenticated;
drop policy if exists hei_schedule_read on public.hei_schedule;
create policy hei_schedule_read on public.hei_schedule
  for select to authenticated using (public.current_clinician_has_hiv_care());

-- Seeded from the Zambia Consolidated Guidelines for HIV prevention and
-- treatment (2022) as understood when building; a clinician lead must check
-- each row before the flag is switched on. Admins can edit rows.
insert into public.hei_schedule (key, label, kind, age_days, after_breastfeeding_days, guidance, sort_order) values
  ('prophylaxis_start', 'Infant prophylaxis', 'medicine', 0, null,
   'Start at birth. High-risk: AZT + NVP for 6 weeks, then NVP to 12 weeks. Standard risk: NVP for 6 weeks.', 10),
  ('pcr_birth', 'Birth DNA PCR', 'test', 0, null,
   'At birth where available (point-of-care or DBS).', 20),
  ('pcr_6w', '6-week DNA PCR', 'test', 42, null,
   'DBS at the 6-week visit, with the 6-week vaccines.', 30),
  ('ctx_start', 'Cotrimoxazole start', 'medicine', 42, null,
   'From 6 weeks until HIV is ruled out and breastfeeding has stopped.', 40),
  ('pcr_6m', '6-month DNA PCR', 'test', 182, null,
   'Repeat DNA PCR.', 50),
  ('pcr_12m', '12-month DNA PCR', 'test', 365, null,
   'Repeat DNA PCR.', 60),
  ('ab_18m', '18-month rapid test', 'test', 548, null,
   'Rapid antibody test. Confirm a positive result with DNA PCR.', 70),
  ('final_after_bf', 'Final test after breastfeeding', 'test', null, 42,
   '6 weeks after breastfeeding has fully stopped. Gives the final status.', 80)
on conflict (key) do nothing;

-- Records -----------------------------------------------------------------
create table if not exists public.mother_hiv_status (
  mother_id text primary key references public.mother(id) on delete cascade,
  status text not null check (status in ('positive', 'negative', 'unknown')),
  on_art boolean,
  art_start_date date,
  last_viral_load_date date,
  last_viral_load_suppressed boolean,
  source text not null default 'clinician' check (source in ('clinician', 'dawa_mom_self_report')),
  recorded_by uuid,
  recorded_at timestamptz not null default now()
);

create table if not exists public.child_hiv_exposure (
  child_id uuid primary key references public.children(id) on delete cascade,
  mother_id text not null references public.mother(id) on delete cascade,
  risk_group text not null check (risk_group in ('high', 'standard')),
  feeding text check (feeding in ('exclusive_breastfeeding', 'replacement', 'mixed', 'stopped')),
  breastfeeding_stopped_on date,
  outcome text check (outcome in ('negative_final', 'positive_on_art', 'transferred_out', 'lost_to_follow_up', 'died')),
  outcome_date date,
  art_start_date date,
  enrolled_by uuid not null,
  enrolled_clinic_id text,
  enrolled_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.child_hiv_events (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.child_hiv_exposure(child_id) on delete cascade,
  schedule_key text references public.hei_schedule(key),
  kind text not null check (kind in ('pcr', 'rapid_test', 'prophylaxis_start', 'prophylaxis_stop', 'ctx_start', 'ctx_stop')),
  event_date date not null,
  result text check (result in ('negative', 'positive', 'indeterminate', 'pending')),
  result_date date,
  entered_by uuid not null,
  clinic_id text,
  created_at timestamptz not null default now(),
  voided_at timestamptz,
  voided_by uuid,
  void_reason text,
  check (event_date <= current_date + 1)
);
create index if not exists child_hiv_events_child_idx on public.child_hiv_events (child_id, event_date);

create table if not exists public.hiv_access_log (
  id bigint generated always as identity primary key,
  user_id uuid,  -- null for server-to-server sync
  clinic_id text,
  mother_id text,
  child_id uuid,
  action text not null,
  created_at timestamptz not null default now()
);

do $$
declare t text;
begin
  foreach t in array array['mother_hiv_status', 'child_hiv_exposure', 'child_hiv_events', 'hiv_access_log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from public, anon, authenticated', t);
    execute format('grant all on table public.%I to service_role', t);
  end loop;
end $$;

-- Append-only audit: nobody (not even the RPC owner path) updates or deletes.
create or replace function public.hiv_access_log_append_only()
returns trigger language plpgsql as $$
begin
  raise exception using errcode = '42501', message = 'The HIV access log is append-only';
end;
$$;
drop trigger if exists hiv_access_log_no_change on public.hiv_access_log;
create trigger hiv_access_log_no_change before update or delete on public.hiv_access_log
  for each row execute function public.hiv_access_log_append_only();

create or replace function public.hiv_log(p_action text, p_mother_id text, p_child_id uuid)
returns void language sql security definer set search_path = public as $$
  insert into public.hiv_access_log (user_id, clinic_id, mother_id, child_id, action)
  values (auth.uid(), public.current_clinician_clinic_id(), public.ref_id(p_mother_id), p_child_id, p_action);
$$;
revoke all on function public.hiv_log(text, text, uuid) from public, anon, authenticated;

create or replace function public.hiv_require(p_mother_id text)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_access_hiv(p_mother_id) then
    raise exception using errcode = '42501', message = 'Not allowed';
  end if;
end;
$$;
revoke all on function public.hiv_require(text) from public, anon, authenticated;

-- RPCs --------------------------------------------------------------------
-- Can this clinician use HIV follow-up at all? (No mother id: for showing
-- the section. Returns false while the flag is off.)
create or replace function public.hiv_followup_available()
returns boolean language sql stable security definer set search_path = public as $$
  select public.feature_enabled('hiv_followup') and public.current_clinician_has_hiv_care();
$$;

create or replace function public.hiv_get_record(p_mother_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  mid text := public.ref_id(p_mother_id);
  result jsonb;
begin
  perform public.hiv_require(mid);
  perform public.hiv_log('view', mid, null);
  select jsonb_build_object(
    'mother', (select to_jsonb(s) - 'recorded_by' from public.mother_hiv_status s where s.mother_id = mid),
    'schedule', coalesce((select jsonb_agg(to_jsonb(h) order by h.sort_order)
                          from public.hei_schedule h where h.active), '[]'::jsonb),
    'children', coalesce((
      select jsonb_agg(jsonb_build_object(
        'child_id', c.id,
        'name', c.name,
        'date_of_birth', c.date_of_birth,
        'exposure', (select to_jsonb(e) - 'enrolled_by' from public.child_hiv_exposure e where e.child_id = c.id),
        'events', coalesce((select jsonb_agg(to_jsonb(ev) - 'entered_by' - 'voided_by' order by ev.event_date)
                            from public.child_hiv_events ev
                            where ev.child_id = c.id and ev.voided_at is null), '[]'::jsonb)
      ) order by c.date_of_birth desc)
      from public.children c
      where c.mother_id in (mid, 'mother/' || mid) and c.source_deleted_at is null
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;

create or replace function public.hiv_set_mother_status(
  p_mother_id text, p_status text, p_on_art boolean default null,
  p_art_start_date date default null, p_last_viral_load_date date default null,
  p_last_viral_load_suppressed boolean default null)
returns void language plpgsql security definer set search_path = public as $$
declare mid text := public.ref_id(p_mother_id);
begin
  perform public.hiv_require(mid);
  if p_status not in ('positive', 'negative', 'unknown') then
    raise exception using errcode = '22023', message = 'Unsupported status';
  end if;
  insert into public.mother_hiv_status as s (mother_id, status, on_art, art_start_date,
    last_viral_load_date, last_viral_load_suppressed, source, recorded_by, recorded_at)
  values (mid, p_status, p_on_art, p_art_start_date, p_last_viral_load_date,
    p_last_viral_load_suppressed, 'clinician', auth.uid(), now())
  on conflict (mother_id) do update set
    status = excluded.status, on_art = excluded.on_art, art_start_date = excluded.art_start_date,
    last_viral_load_date = excluded.last_viral_load_date,
    last_viral_load_suppressed = excluded.last_viral_load_suppressed,
    source = 'clinician', recorded_by = auth.uid(), recorded_at = now();
  perform public.hiv_log('set_mother_status', mid, null);
end;
$$;

create or replace function public.hiv_enrol_child(p_child_id uuid, p_risk_group text, p_feeding text default null)
returns void language plpgsql security definer set search_path = public as $$
declare mid text;
begin
  select public.ref_id(c.mother_id) into mid from public.children c where c.id = p_child_id;
  if mid is null then raise exception using errcode = 'P0002', message = 'Child not found'; end if;
  perform public.hiv_require(mid);
  insert into public.child_hiv_exposure as e (child_id, mother_id, risk_group, feeding, enrolled_by, enrolled_clinic_id)
  values (p_child_id, mid, p_risk_group, p_feeding, auth.uid(), public.current_clinician_clinic_id())
  on conflict (child_id) do update set risk_group = excluded.risk_group,
    feeding = coalesce(excluded.feeding, e.feeding), updated_at = now();
  perform public.hiv_log('enrol_child', mid, p_child_id);
end;
$$;

create or replace function public.hiv_record_event(
  p_child_id uuid, p_kind text, p_event_date date,
  p_result text default null, p_result_date date default null, p_schedule_key text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare mid text; new_id uuid;
begin
  select e.mother_id into mid from public.child_hiv_exposure e where e.child_id = p_child_id;
  if mid is null then raise exception using errcode = 'P0002', message = 'Child is not enrolled'; end if;
  perform public.hiv_require(mid);
  insert into public.child_hiv_events (child_id, schedule_key, kind, event_date, result, result_date, entered_by, clinic_id)
  values (p_child_id, p_schedule_key, p_kind, p_event_date, p_result, p_result_date, auth.uid(), public.current_clinician_clinic_id())
  returning id into new_id;
  perform public.hiv_log('record_event', mid, p_child_id);
  return new_id;
end;
$$;

create or replace function public.hiv_void_event(p_event_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare mid text; cid uuid;
begin
  select e.mother_id, e.child_id into mid, cid
  from public.child_hiv_events ev join public.child_hiv_exposure e on e.child_id = ev.child_id
  where ev.id = p_event_id;
  if mid is null then raise exception using errcode = 'P0002', message = 'Event not found'; end if;
  perform public.hiv_require(mid);
  if length(trim(coalesce(p_reason, ''))) < 3 then
    raise exception using errcode = '22023', message = 'A reason is required';
  end if;
  update public.child_hiv_events set voided_at = now(), voided_by = auth.uid(), void_reason = left(trim(p_reason), 300)
  where id = p_event_id and voided_at is null;
  perform public.hiv_log('void_event', mid, cid);
end;
$$;

create or replace function public.hiv_update_child(
  p_child_id uuid, p_feeding text default null, p_breastfeeding_stopped_on date default null,
  p_outcome text default null, p_outcome_date date default null, p_art_start_date date default null)
returns void language plpgsql security definer set search_path = public as $$
declare mid text;
begin
  select e.mother_id into mid from public.child_hiv_exposure e where e.child_id = p_child_id;
  if mid is null then raise exception using errcode = 'P0002', message = 'Child is not enrolled'; end if;
  perform public.hiv_require(mid);
  update public.child_hiv_exposure set
    feeding = coalesce(p_feeding, feeding),
    breastfeeding_stopped_on = coalesce(p_breastfeeding_stopped_on, breastfeeding_stopped_on),
    outcome = coalesce(p_outcome, outcome),
    outcome_date = coalesce(p_outcome_date, outcome_date),
    art_start_date = coalesce(p_art_start_date, art_start_date),
    updated_at = now()
  where child_id = p_child_id;
  perform public.hiv_log('update_child', mid, p_child_id);
end;
$$;

do $$
declare f text;
begin
  foreach f in array array[
    'hiv_followup_available()',
    'hiv_get_record(text)',
    'hiv_set_mother_status(text, text, boolean, date, date, boolean)',
    'hiv_enrol_child(uuid, text, text)',
    'hiv_record_event(uuid, text, date, text, date, text)',
    'hiv_void_event(uuid, text)',
    'hiv_update_child(uuid, text, date, text, date, date)'
  ] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

commit;
