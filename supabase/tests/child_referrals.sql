-- Transactional verification for 202612070002_child_referrals.sql.
--   psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/child_referrals.sql
-- Synthetic identities only; everything is rolled back.
begin;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at)
select '00000000-0000-0000-0000-000000000000', v.id::uuid, 'authenticated', 'authenticated', v.email, now(), now()
from (values
  ('a8000000-0000-0000-0000-00000000000a', 'ref-nurse-a@example.invalid'),
  ('a8000000-0000-0000-0000-00000000000b', 'ref-nurse-b@example.invalid'),
  ('a8000000-0000-0000-0000-00000000000c', 'ref-nurse-c@example.invalid')
) v(id, email);
insert into public.clinic (id, name) values
  ('REF_CLINIC_A', 'Synthetic Health Post'), ('REF_CLINIC_B', 'Synthetic District Hospital'),
  ('REF_CLINIC_C', 'Synthetic Other Clinic');
insert into public.doctor (id, name, auth_user_id, clinic_id) values
  ('REF_DOC_A', 'Nurse A', 'a8000000-0000-0000-0000-00000000000a', 'REF_CLINIC_A'),
  ('REF_DOC_B', 'Doctor B', 'a8000000-0000-0000-0000-00000000000b', 'REF_CLINIC_B'),
  ('REF_DOC_C', 'Nurse C', 'a8000000-0000-0000-0000-00000000000c', 'REF_CLINIC_C');
insert into public.mother (id, name) values ('REF_MOTHER', 'Synthetic Mother');
insert into public.mother_clinic_access (mother_id, clinic_id, reason) values ('REF_MOTHER', 'REF_CLINIC_A', 'registered');
insert into public.children (id, mother_id, name, sex, date_of_birth, source_project)
values ('a8100000-0000-0000-0000-000000000001', 'REF_MOTHER', 'Synthetic Baby', 'male', current_date - 200, 'clinician');

create temporary table ids(name text primary key, id uuid) on commit drop;
grant all on ids to authenticated;

-- Clinic A refers the child to clinic B.
select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-00000000000a', true);
set local role authenticated;
do $$
begin
  begin
    perform public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_A', 'routine', 'Same clinic');
    raise exception 'A referral to the same clinic was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_B', 'soon', 'Bad urgency');
    raise exception 'An unknown urgency was accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_B', 'urgent', 'no');
    raise exception 'A short reason was accepted';
  exception when invalid_parameter_value then null;
  end;
  insert into ids select 'ref', public.create_child_referral('a8100000-0000-0000-0000-000000000001',
    'REF_CLINIC_B', 'urgent', 'Weight-for-length below -3 SD; needs inpatient feeding');
  begin
    perform public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_B', 'routine', 'Duplicate referral');
    raise exception 'A duplicate open referral was accepted';
  exception when unique_violation then null;
  end;
  begin
    perform public.update_child_referral((select id from ids where name = 'ref'), 'accept');
    raise exception 'The sending clinic accepted its own referral';
  exception when invalid_parameter_value then null;
  end;
  begin
    insert into public.child_referrals (child_id, mother_id, from_clinic_id, to_clinic_id, reason, created_by)
    values ('a8100000-0000-0000-0000-000000000001', 'REF_MOTHER', 'REF_CLINIC_A', 'REF_CLINIC_C', 'direct insert', auth.uid());
    raise exception 'A referral was inserted directly';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

-- Clinic B now sees the mother, child and referral; clinic C sees none.
select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-00000000000b', true);
set local role authenticated;
do $$
begin
  if not exists (select 1 from public.child_referrals where id = (select id from ids where name = 'ref'))
     or not exists (select 1 from public.children where id = 'a8100000-0000-0000-0000-000000000001')
     or not exists (select 1 from public.mother where id = 'REF_MOTHER') then
    raise exception 'The receiving clinic cannot see the referral and patient';
  end if;
  begin
    perform public.update_child_referral((select id from ids where name = 'ref'), 'complete');
    raise exception 'A referral was completed before it was accepted';
  exception when invalid_parameter_value then null;
  end;
  if public.update_child_referral((select id from ids where name = 'ref'), 'accept') <> 'accepted' then
    raise exception 'Accept failed';
  end if;
  perform public.record_child_growth_measurement('a8100000-0000-0000-0000-000000000001',
    current_date, 6.1, null, null, null, null);
  if public.update_child_referral((select id from ids where name = 'ref'), 'complete', 'Admitted 5 days, discharged on RUTF') <> 'completed' then
    raise exception 'Complete failed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-00000000000c', true);
set local role authenticated;
do $$
begin
  if exists (select 1 from public.child_referrals)
     and exists (select 1 from public.child_referrals where id = (select id from ids where name = 'ref')) then
    raise exception 'Clinic C can see a referral between A and B';
  end if;
  begin
    perform public.update_child_referral((select id from ids where name = 'ref'), 'cancel', 'Not my referral');
    raise exception 'Clinic C changed a referral';
  exception when no_data_found then null;
  end;
  begin
    perform public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_A', 'routine', 'Not my patient');
    raise exception 'Clinic C referred a child it cannot see';
  exception when no_data_found then null;
  end;
end;
$$;
reset role;

-- Clinic A sees the outcome; a second referral can be cancelled with a reason.
select set_config('request.jwt.claim.sub', 'a8000000-0000-0000-0000-00000000000a', true);
set local role authenticated;
do $$
declare
  second uuid;
begin
  if (select status from public.child_referrals where id = (select id from ids where name = 'ref')) <> 'completed'
     or (select response_note from public.child_referrals where id = (select id from ids where name = 'ref')) <> 'Admitted 5 days, discharged on RUTF' then
    raise exception 'The sending clinic does not see the outcome';
  end if;
  second := public.create_child_referral('a8100000-0000-0000-0000-000000000001', 'REF_CLINIC_C', 'routine', 'Closer to home for follow-up');
  begin
    perform public.update_child_referral(second, 'cancel');
    raise exception 'A cancel without a reason was accepted';
  exception when invalid_parameter_value then null;
  end;
  if public.update_child_referral(second, 'cancel', 'Mother moved back to clinic A area') <> 'cancelled' then
    raise exception 'Cancel failed';
  end if;
end;
$$;
reset role;

select 'child referral checks passed' as result;

rollback;
