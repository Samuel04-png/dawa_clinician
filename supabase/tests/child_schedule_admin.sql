-- Transactional verification for 202612060200_add_child_schedule_admin.sql.
-- Run as the database owner against a local or disposable database:
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/child_schedule_admin.sql
-- Synthetic identities only; everything is rolled back.
--
-- The admin is marked both in auth app_metadata (202612060100) and in the
-- legacy public."user".role, so the test passes before and after that fix.
begin;

insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', 'd5000000-0000-0000-0000-000000000001',
        'authenticated', 'authenticated', 'schedule-admin@example.invalid',
        '{"role":"admin"}'::jsonb, now(), now()),
       ('00000000-0000-0000-0000-000000000000', 'd5000000-0000-0000-0000-000000000002',
        'authenticated', 'authenticated', 'schedule-nurse@example.invalid',
        '{}'::jsonb, now(), now());
insert into public."user" (id, uid, display_name, role)
values ('d5000000-0000-0000-0000-000000000001', 'd5000000-0000-0000-0000-000000000001', 'Synthetic Admin', 'admin'),
       ('d5000000-0000-0000-0000-000000000002', 'd5000000-0000-0000-0000-000000000002', 'Synthetic Nurse', 'clinician');
insert into public.clinic (id, name) values ('TEST_SCHED_CLINIC', 'Synthetic Health Post');
insert into public.doctor (id, name, auth_user_id, clinic_id)
values ('TEST_SCHED_DOCTOR', 'Synthetic Nurse', 'd5000000-0000-0000-0000-000000000002', 'TEST_SCHED_CLINIC');

-- ---------------------------------------------------------------------------
-- A clinician who is not an admin cannot change the schedule or read history.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
begin
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 274, null, 'Trying as a nurse');
    raise exception 'A non-admin changed the schedule';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.child_vaccine_schedule set active = true where vaccine_code = 'IPV' and dose_number = 2;
    raise exception 'A clinician wrote the schedule table directly';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.child_vaccine_schedule_changes (vaccine_code, dose_number, dose_label,
      old_active, new_active, reason, changed_by)
    values ('IPV', 2, 'IPV 2', false, true, 'forged entry', auth.uid());
    raise exception 'A clinician wrote the audit table directly';
  exception when insufficient_privilege then null;
  end;
  -- Inactive doses stay hidden from non-admins.
  if exists (select 1 from public.child_vaccine_schedule where not active) then
    raise exception 'A non-admin can see inactive doses';
  end if;
end;
$$;
reset role;

-- ---------------------------------------------------------------------------
-- An admin switches IPV 2 on at 9 months, then changes the due age.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  result jsonb;
begin
  if not exists (select 1 from public.child_vaccine_schedule where vaccine_code = 'IPV' and dose_number = 2 and not active) then
    raise exception 'The admin cannot see the inactive IPV 2 row';
  end if;

  -- Validation.
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 274, null, 'no');
    raise exception 'A short reason was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, null, null, 'Turning on without an age');
    raise exception 'An active dose without a due age was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 274, 200, 'Latest age before due age');
    raise exception 'A latest age before the due age was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 2000, null, 'Too old a due age');
    raise exception 'A due age over 5 years was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.update_child_vaccine_schedule('NOPE', 1, true, 42, null, 'Unknown vaccine');
    raise exception 'An unknown dose was accepted';
  exception when no_data_found then null;
  end;

  result := public.update_child_vaccine_schedule('ipv', 2, true, 274, null,
    'MoH circular: IPV 2 at 9 months');
  if (result ->> 'active')::boolean is not true or (result ->> 'age_in_days')::int <> 274 then
    raise exception 'IPV 2 was not switched on: %', result;
  end if;

  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 274, null, 'Saving the same values');
    raise exception 'A no-op change was accepted';
  exception when invalid_parameter_value then null;
  end;

  perform public.update_child_vaccine_schedule('IPV', 2, true, 270, 365,
    'Align with the 9-month visit');

  if (select count(*) from public.child_vaccine_schedule_changes
      where vaccine_code = 'IPV' and dose_number = 2) <> 2 then
    raise exception 'The admin cannot read both audit rows';
  end if;
end;
$$;
reset role;

do $$
declare
  first_change record;
  second_change record;
  events jsonb[];
begin
  select * into first_change from public.child_vaccine_schedule_changes
  where vaccine_code = 'IPV' and dose_number = 2 and not old_active;
  if first_change.old_active or not first_change.new_active
     or first_change.new_age_in_days <> 274
     or first_change.changed_by <> 'd5000000-0000-0000-0000-000000000001'
     or first_change.changed_by_name is distinct from 'Synthetic Admin'
     or first_change.reason <> 'MoH circular: IPV 2 at 9 months' then
    raise exception 'The first audit row is wrong: %', row_to_json(first_change);
  end if;

  select * into second_change from public.child_vaccine_schedule_changes
  where vaccine_code = 'IPV' and dose_number = 2 and old_active;
  if second_change.new_age_in_days <> 270 or second_change.new_max_age_in_days <> 365 then
    raise exception 'The second audit row is wrong: %', row_to_json(second_change);
  end if;

  if (select active from public.child_vaccine_schedule where vaccine_code = 'IPV' and dose_number = 2) is not true then
    raise exception 'IPV 2 is not active in the schedule';
  end if;

  -- Both events share one transaction timestamp here, so order by due age.
  select array_agg(payload order by (payload ->> 'age_in_days')::int desc) into events
  from public.integration_outbox
  where event_type = 'child_schedule.upsert' and aggregate_type = 'child_schedule'
    and aggregate_id = 'IPV:2';
  if coalesce(array_length(events, 1), 0) <> 2 then
    raise exception 'Expected 2 schedule outbox events, found %', coalesce(array_length(events, 1), 0);
  end if;
  if (events[2] ->> 'age_in_days')::int <> 270 or (events[2] ->> 'max_age_in_days')::int <> 365
     or (events[2] ->> 'active')::boolean is not true
     or events[2] ->> 'event_id' is null or events[2] ->> 'source_updated_at' is null then
    raise exception 'The schedule event payload is wrong: %', events[2];
  end if;
  if events[2] ? 'reason' or events[2] ? 'changed_by_name' then
    raise exception 'The schedule event leaks audit details: %', events[2];
  end if;
end;
$$;

-- An admin switching a dose off keeps its due age.
select set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', true);
set local role authenticated;
select public.update_child_vaccine_schedule('IPV', 2, false, 270, 365, 'Paused pending review');
reset role;
do $$
begin
  if (select active from public.child_vaccine_schedule where vaccine_code = 'IPV' and dose_number = 2) then
    raise exception 'IPV 2 was not switched off';
  end if;
end;
$$;

-- anon has no access at all.
set local role anon;
do $$
begin
  begin
    perform public.update_child_vaccine_schedule('IPV', 2, true, 270, null, 'Anonymous attempt');
    raise exception 'anon called the schedule RPC';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.child_vaccine_schedule_changes;
    raise exception 'anon read the audit table';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'child schedule admin checks passed' as result;

rollback;
