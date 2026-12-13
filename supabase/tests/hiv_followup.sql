-- Transactional verification for 202612120009 + 202612120010 (HIV follow-up).
-- Synthetic data only; everything is rolled back.
begin;

insert into public.clinic (id, name) values ('TEST_HIV_A', 'Synthetic Clinic A'), ('TEST_HIV_B', 'Synthetic Clinic B');
insert into auth.users (id, aud, role, email, raw_app_meta_data) values
  ('00000000-0000-4000-8000-00000000a001', 'authenticated', 'authenticated', 'hiv-a@example.test', '{"hiv_care": true}'),
  ('00000000-0000-4000-8000-00000000a002', 'authenticated', 'authenticated', 'plain-a@example.test', '{}'),
  ('00000000-0000-4000-8000-00000000b001', 'authenticated', 'authenticated', 'hiv-b@example.test', '{"hiv_care": true}'),
  ('00000000-0000-4000-8000-00000000ad01', 'authenticated', 'authenticated', 'admin@example.test', '{"role": "admin"}');
insert into public.doctor (id, name, clinic_id, auth_user_id) values
  ('TEST_HIV_DOC_A', 'Synthetic HIV nurse A', 'TEST_HIV_A', '00000000-0000-4000-8000-00000000a001'),
  ('TEST_HIV_DOC_PLAIN', 'Synthetic nurse A', 'TEST_HIV_A', '00000000-0000-4000-8000-00000000a002'),
  ('TEST_HIV_DOC_B', 'Synthetic HIV nurse B', 'TEST_HIV_B', '00000000-0000-4000-8000-00000000b001');
insert into public.mother (id, name, source_project, source_mother_id)
values ('TEST_HIV_MOM', 'Synthetic Mother', 'dawa_mom', '44444444-3333-4444-8555-666666666666');
insert into public.mother_clinic_access (mother_id, clinic_id, reason) values ('TEST_HIV_MOM', 'TEST_HIV_A', 'registered');
insert into public.children (id, mother_id, name, sex, date_of_birth, source_project, source_child_id)
values ('55555555-0000-4000-8000-000000000001', 'TEST_HIV_MOM', 'Synthetic Baby', 'female',
        current_date - 50, 'dawa_mom', '66666666-0000-4000-8000-000000000001');

create temp table who (label text, uid uuid);
insert into who values ('hiv_a', '00000000-0000-4000-8000-00000000a001'),
  ('plain_a', '00000000-0000-4000-8000-00000000a002'),
  ('hiv_b', '00000000-0000-4000-8000-00000000b001'),
  ('admin', '00000000-0000-4000-8000-00000000ad01');
grant select on who to authenticated;

create or replace function pg_temp.act_as(p_label text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select uid from who where label = p_label), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

-- 1. Flag off: nobody gets anything, nothing is queued.
select pg_temp.act_as('hiv_a');
do $$ begin
  if public.hiv_followup_available() then raise exception 'available while flag is off'; end if;
  begin
    perform public.hiv_get_record('TEST_HIV_MOM');
    raise exception 'read allowed while flag is off';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

update public.app_feature_flags set enabled = true where key = 'hiv_followup';

-- 2. HIV-care clinician at the linked clinic can record and read.
select pg_temp.act_as('hiv_a');
do $$
declare r jsonb;
begin
  if not public.hiv_followup_available() then raise exception 'not available to permitted clinician'; end if;
  perform public.hiv_set_mother_status('TEST_HIV_MOM', 'positive', true, current_date - 400);
  perform public.hiv_enrol_child('55555555-0000-4000-8000-000000000001', 'high', 'exclusive_breastfeeding');
  perform public.hiv_record_event('55555555-0000-4000-8000-000000000001', 'pcr', current_date - 50, 'negative', current_date - 45, 'pcr_birth');
  r := public.hiv_get_record('TEST_HIV_MOM');
  if r -> 'mother' ->> 'status' <> 'positive' then raise exception 'mother status not saved'; end if;
  if jsonb_array_length(r -> 'children' -> 0 -> 'events') <> 1 then raise exception 'event not saved'; end if;
  if r::text like '%recorded_by%' or r::text like '%entered_by%' then raise exception 'staff ids leaked'; end if;
end $$;
reset role;

-- 3. Same clinic without hiv_care, other clinic with hiv_care, and admin: refused.
do $$
declare l text;
begin
  foreach l in array array['plain_a', 'hiv_b', 'admin'] loop
    perform pg_temp.act_as(l);
    begin
      perform public.hiv_get_record('TEST_HIV_MOM');
      raise exception '% could read HIV follow-up', l;
    exception when insufficient_privilege then null; end;
    begin
      perform public.hiv_set_mother_status('TEST_HIV_MOM', 'negative');
      raise exception '% could write HIV follow-up', l;
    exception when insufficient_privilege then null; end;
    reset role;
  end loop;
end $$;

-- 4. Tables are closed to app users; log is append-only.
select pg_temp.act_as('hiv_a');
do $$ begin
  begin
    perform 1 from public.mother_hiv_status;
    raise exception 'direct table read allowed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare n int;
begin
  select count(*) into n from public.hiv_access_log where mother_id = 'TEST_HIV_MOM';
  if n < 4 then raise exception 'access not logged (% rows)', n; end if;
  begin
    delete from public.hiv_access_log where mother_id = 'TEST_HIV_MOM';
    raise exception 'log rows could be deleted';
  exception when insufficient_privilege then null; end;
end $$;

-- 5. Sync to DawaMom is minimal and neutral.
do $$
declare p jsonb; c jsonb;
begin
  select payload into p from public.integration_outbox
  where event_type = 'confidential_followup.upsert' and aggregate_id = 'TEST_HIV_MOM'
  order by created_at desc, id desc limit 1;
  if p is null then raise exception 'nothing queued for DawaMom'; end if;
  if (p ->> 'mother_followup')::boolean is not true then raise exception 'mother follow-up not sent'; end if;
  c := p -> 'children' -> 0;
  if c ->> 'next_step_key' <> 'prophylaxis_start' and c ->> 'next_step_key' <> 'pcr_6w' then
    raise exception 'unexpected next step %', c ->> 'next_step_key';
  end if;
  if p::text ~* '(positive|negative|risk|feeding|result|outcome|hiv)' then
    raise exception 'payload carries clinical detail: %', p;
  end if;
end $$;

-- 6. Self-report from DawaMom never overwrites the clinician record; removal
--    deletes only a self-report; replay is idempotent.
do $$
declare r jsonb; s text;
begin
  r := public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000001', '44444444-3333-4444-8555-666666666666', 'negative');
  select status into s from public.mother_hiv_status where mother_id = 'TEST_HIV_MOM';
  if s <> 'positive' then raise exception 'self-report overwrote clinician record'; end if;

  delete from public.mother_hiv_status where mother_id = 'TEST_HIV_MOM';
  perform public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000002', '44444444-3333-4444-8555-666666666666', 'positive');
  select status into s from public.mother_hiv_status where mother_id = 'TEST_HIV_MOM' and source = 'dawa_mom_self_report';
  if s is distinct from 'positive' then raise exception 'self-report not stored'; end if;
  perform public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000003', '44444444-3333-4444-8555-666666666666', null);
  if exists (select 1 from public.mother_hiv_status where mother_id = 'TEST_HIV_MOM') then
    raise exception 'removal not applied';
  end if;
  r := public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000002', '44444444-3333-4444-8555-666666666666', 'positive');
  if exists (select 1 from public.mother_hiv_status where mother_id = 'TEST_HIV_MOM') then
    raise exception 'replayed event re-applied';
  end if;
  begin
    perform public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000004', '99999999-3333-4444-8555-666666666666', 'positive');
    raise exception 'unknown mother accepted';
  exception when sqlstate 'P0002' then null; end;
  if has_function_privilege('authenticated', 'public.apply_dawa_mom_self_report(uuid, uuid, text)', 'execute') then
    raise exception 'app users can call the sync receiver';
  end if;
end $$;

-- 7. Flag off again: nothing more is queued or applied.
update public.app_feature_flags set enabled = false where key = 'hiv_followup';
do $$
declare before int; after int; r jsonb;
begin
  select count(*) into before from public.integration_outbox where event_type = 'confidential_followup.upsert';
  update public.child_hiv_exposure set feeding = 'mixed' where child_id = '55555555-0000-4000-8000-000000000001';
  select count(*) into after from public.integration_outbox where event_type = 'confidential_followup.upsert';
  if after <> before then raise exception 'queued while switched off'; end if;
  r := public.apply_dawa_mom_self_report('70000000-0000-4000-8000-000000000005', '44444444-3333-4444-8555-666666666666', 'positive');
  if (r ->> 'applied')::boolean then raise exception 'applied while switched off'; end if;
end $$;

-- 8. Signed-out (anon): no table or RPC access at all.
do $$
declare t text; f text;
begin
  foreach t in array array['mother_hiv_status','child_hiv_exposure','child_hiv_events','hiv_access_log','hei_schedule','app_feature_flags'] loop
    if has_table_privilege('anon', 'public.' || t, 'select') then raise exception 'anon can read %', t; end if;
  end loop;
  foreach f in array array['public.hiv_get_record(text)','public.hiv_set_mother_status(text,text,boolean,date,date,boolean)',
    'public.hiv_enrol_child(uuid,text,text)','public.hiv_record_event(uuid,text,date,text,date,text)',
    'public.hiv_followup_available()','public.apply_dawa_mom_self_report(uuid,uuid,text)'] loop
    if has_function_privilege('anon', f, 'execute') then raise exception 'anon can call %', f; end if;
  end loop;
end $$;

select 'hiv_followup: ok';
rollback;
