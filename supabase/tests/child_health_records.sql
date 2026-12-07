-- Transactional verification for 202611300001_add_child_health_records.sql.
-- Run as the database owner against a local or disposable database:
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/child_health_records.sql
-- Uses synthetic identities only and rolls everything back.
begin;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-0000-0000-000000000001',
        'authenticated', 'authenticated', 'child-health-clinician@example.invalid', now(), now()),
       ('00000000-0000-0000-0000-000000000000', 'd1000000-0000-0000-0000-000000000002',
        'authenticated', 'authenticated', 'not-a-clinician@example.invalid', now(), now());
insert into public.clinic (id, name) values ('TEST_CHILD_CLINIC', 'Synthetic Health Post');
insert into public.doctor (id, name, auth_user_id, clinic_id)
values ('TEST_CHILD_DOCTOR', 'Synthetic Nurse', 'd1000000-0000-0000-0000-000000000001', 'TEST_CHILD_CLINIC');
insert into public.mother (id, name, source_project, source_mother_id)
values ('TEST_CHILD_MOTHER', 'Synthetic Mother', 'dawa_mom', 'e2000000-0000-0000-0000-000000000001'),
       ('TEST_CLINIC_ONLY_MOTHER', 'Synthetic Clinic Mother', null, null);
-- Per-clinic access (202612070001): both mothers are on this clinic's records.
insert into public.mother_clinic_access (mother_id, clinic_id, reason)
values ('TEST_CHILD_MOTHER', 'TEST_CHILD_CLINIC', 'registered'),
       ('TEST_CLINIC_ONLY_MOTHER', 'TEST_CHILD_CLINIC', 'registered');

create temporary table verify_ids(name text primary key, id uuid) on commit drop;
grant all on verify_ids to authenticated;

-- ---------------------------------------------------------------------------
-- Dawa Mom delivers a child twice: one row, same result.
-- ---------------------------------------------------------------------------
do $$
declare
  first_result jsonb;
  replay jsonb;
  record jsonb := jsonb_build_object(
    'source_child_id', 'e3000000-0000-0000-0000-000000000001',
    'source_mother_id', 'e2000000-0000-0000-0000-000000000001',
    'name', 'Synthetic Baby', 'sex', 'female',
    'date_of_birth', current_date - 50, 'birth_weight_kg', 3.1,
    'source_updated_at', now() - interval '1 hour');
begin
  first_result := public.apply_dawa_mom_child('e4000000-0000-0000-0000-000000000001', 'child.upsert', record);
  replay := public.apply_dawa_mom_child('e4000000-0000-0000-0000-000000000001', 'child.upsert', record);
  if first_result <> replay then raise exception 'Replayed child event returned a different result'; end if;
  perform public.apply_dawa_mom_child('e4000000-0000-0000-0000-000000000002', 'child.upsert', record);
  if (select count(*) from public.children where source_child_id = 'e3000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'A repeated child delivery created a duplicate';
  end if;
  insert into verify_ids select 'mom_child', (first_result ->> 'child_id')::uuid;
  begin
    perform public.apply_dawa_mom_child('e4000000-0000-0000-0000-000000000003', 'child.upsert',
      record || jsonb_build_object('source_child_id', 'e3000000-0000-0000-0000-000000000002',
                                   'source_mother_id', 'e2000000-0000-0000-0000-00000000ffff'));
    raise exception 'A child for an unsynced mother was accepted';
  exception when no_data_found then null;
  end;
end;
$$;

-- The receiver's transition flag is transaction-local. In production each RPC
-- runs in its own request transaction, so clear it before the clinician steps.
select set_config('dawa.integration_transition', '', true);

-- ---------------------------------------------------------------------------
-- A clinician records doses and measurements.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd1000000-0000-0000-0000-000000000001', true);
set local role authenticated;

do $$
declare
  child uuid := (select id from verify_ids where name = 'mom_child');
  dose uuid;
  measurement uuid;
begin
  if (select count(*) from public.children where id = child) <> 1 then
    raise exception 'Clinician cannot see the mother''s child';
  end if;
  if exists (select 1 from public.child_vaccine_schedule where not active) then
    raise exception 'Inactive schedule rows are visible';
  end if;

  dose := public.record_child_immunization(child, 'bcg', 1, current_date - 49, 'LOT-1', null);
  if (select recorded_by_name || '|' || facility_name from public.child_immunizations where id = dose)
     <> 'Synthetic Nurse|Synthetic Health Post' then
    raise exception 'Dose provenance was not stamped from the signed-in clinician';
  end if;
  begin
    perform public.record_child_immunization(child, 'BCG', 1, current_date - 40);
    raise exception 'A duplicate dose was accepted';
  exception when unique_violation then null;
  end;
  begin
    perform public.record_child_immunization(child, 'OPV', 0, current_date + 1);
    raise exception 'A future date was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.record_child_immunization(child, 'OPV', 0, current_date - 60);
    raise exception 'A date before birth was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.record_child_immunization(child, 'IPV', 2, current_date);
    raise exception 'An inactive schedule dose was accepted';
  exception when invalid_parameter_value then null;
  end;

  measurement := public.record_child_growth_measurement(child, current_date - 1, 4.2, 54.0, null, null);
  if (select measurement_position from public.child_growth_measurements where id = measurement) <> 'lying' then
    raise exception 'Under-24-month length did not default to lying';
  end if;
  begin
    perform public.record_child_growth_measurement(child, current_date - 1, 4.2, 54.0, null, null);
    raise exception 'A duplicate measurement was accepted';
  exception when unique_violation then null;
  end;
  begin
    perform public.record_child_growth_measurement(child, current_date, 31, null, null, null);
    raise exception 'Weight above 30 kg was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.record_child_growth_measurement(child, current_date, null, 129, null, null);
    raise exception 'Length above 125 cm was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.record_child_growth_measurement(child, current_date, null, null, null, 4.9);
    raise exception 'MUAC below 5 cm was accepted';
  exception when invalid_parameter_value then null;
  end;
  -- Head circumference alone is a valid measurement (202612060001).
  perform public.record_child_growth_measurement(child, current_date - 2, null, null, null, null, null, 37.5);
  begin
    perform public.record_child_growth_measurement(child, current_date, null, null, null, null, null, 75);
    raise exception 'Head circumference above 60 cm was accepted';
  exception when invalid_parameter_value then null;
  end;

  begin
    perform public.void_child_health_record('growth', measurement, 'typo');
    raise exception 'A void without a reason was accepted';
  exception when invalid_parameter_value then null;
  end;
  perform public.void_child_health_record('growth', measurement, 'Entered for the wrong child');
  if (select status || '|' || voided_by_name from public.child_growth_measurements where id = measurement)
     <> 'voided|Synthetic Nurse' then
    raise exception 'Void did not keep who and why';
  end if;

  begin
    insert into public.child_immunizations (child_id, vaccine_code, dose_number, date_given, recorded_by)
    values (child, 'OPV', 0, current_date, auth.uid());
    raise exception 'A direct insert bypassed the RPC';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.child_immunizations where id = dose;
    raise exception 'A dose was hard-deleted';
  exception when insufficient_privilege then null;
  end;

  -- Phase 2: supplements record through the same RPC as vaccines.
  perform public.record_child_immunization(child, 'VITA', 1, current_date);
  if not exists (select 1 from public.child_vaccine_schedule
                 where vaccine_code = 'DEWORM' and category = 'deworming') then
    raise exception 'Deworming rounds are missing from the schedule';
  end if;

  insert into verify_ids select 'clinic_child',
    public.create_child_for_patient('TEST_CLINIC_ONLY_MOTHER', 'Clinic Baby', 'male', current_date - 10, 2.9);
end;
$$;

reset role;

-- Outbound events: child-linked rows of Dawa Mom mothers only.
do $$
declare
  child uuid := (select id from verify_ids where name = 'mom_child');
  clinic_child uuid := (select id from verify_ids where name = 'clinic_child');
begin
  if (select array_agg(event_type order by event_type) from public.integration_outbox
      where aggregate_type = 'child' and aggregate_id = child::text)
     is distinct from array['child_growth.upsert', 'child_growth.upsert', 'child_growth.voided',
                            'child_immunization.upsert', 'child_immunization.upsert'] then
    raise exception 'Expected two doses, two measurements and one void event';
  end if;
  if not exists (select 1 from public.integration_outbox
                 where aggregate_id = child::text and event_type = 'child_growth.upsert'
                   and (payload ->> 'head_circumference_cm')::numeric = 37.5) then
    raise exception 'Growth event lost the head circumference';
  end if;
  if exists (select 1 from public.integration_outbox where aggregate_id = clinic_child::text) then
    raise exception 'A clinic-only patient''s child was queued for Dawa Mom';
  end if;
  if exists (select 1 from public.integration_outbox o
             where o.aggregate_id = child::text and o.event_type = 'child.upsert') then
    raise exception 'A Dawa Mom child echoed back to Dawa Mom';
  end if;
  if (select payload ->> 'source_child_id' from public.integration_outbox
      where aggregate_id = child::text and event_type = 'child_immunization.upsert'
        and payload ->> 'vaccine_code' = 'BCG')
     <> 'e3000000-0000-0000-0000-000000000001' then
    raise exception 'Dose event lost the Dawa Mom child identity';
  end if;
end;
$$;

-- A signed-in account that is not a clinician sees nothing and records nothing.
select set_config('request.jwt.claim.sub', 'd1000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.children) then
    raise exception 'A non-clinician account can read child records';
  end if;
  begin
    perform public.record_child_immunization(
      (select id from verify_ids where name = 'mom_child'), 'OPV', 0, current_date);
    raise exception 'A non-clinician recorded a dose';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select 'child_health_records verification passed' as result;
rollback;
