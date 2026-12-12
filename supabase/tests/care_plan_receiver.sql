-- Transactional verification for 202612120008_receive_dawa_mom_care_plan_items.sql.
-- Synthetic data only; everything is rolled back.
begin;

insert into public.mother (id, name, source_project, source_mother_id)
values ('TEST_CARE_MOM', 'Synthetic App Mother', 'dawa_mom', '22222222-3333-4444-8555-666666666666');

do $$
declare
  item constant text := 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
  base jsonb := jsonb_build_object(
    'source_care_item_id', 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',
    'source_mother_id', '22222222-3333-4444-8555-666666666666',
    'care_type', 'anc_visit', 'title', 'Second ANC visit', 'status', 'scheduled',
    'priority', 'standard', 'due_at', '2027-01-05T07:30:00Z',
    'source_updated_at', '2026-12-12T10:00:00Z');
  r jsonb;
  again jsonb;
  n int;
  st text;
begin
  r := public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000001', 'care_item.upsert', base);
  if not (r ->> 'applied')::boolean or r ->> 'care_item_id' is null then
    raise exception 'first upsert not applied: %', r;
  end if;
  again := public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000001', 'care_item.upsert', base);
  if again <> r then raise exception 'replay changed the result'; end if;

  -- Newer update applies; an older one arriving late is ignored.
  perform public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000002', 'care_item.upsert',
    base || '{"status":"completed","completed_at":"2026-12-13T09:00:00Z","source_updated_at":"2026-12-13T09:00:00Z"}');
  r := public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000003', 'care_item.upsert',
    base || '{"status":"overdue","source_updated_at":"2026-12-12T11:00:00Z"}');
  select status into st from public.dawa_mom_care_plan_items where source_care_item_id = item::uuid;
  if st <> 'completed' or (r ->> 'applied')::boolean then
    raise exception 'out-of-order update was applied (status %)', st;
  end if;
  if r ->> 'care_item_id' is null then raise exception 'stale update lost the mapping id'; end if;

  -- Archive hides it from clinicians.
  perform public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000004', 'care_item.archived',
    base || '{"source_updated_at":"2026-12-14T09:00:00Z"}');
  select count(*) into n from public.dawa_mom_care_plan_items
  where source_care_item_id = item::uuid and source_deleted_at is not null;
  if n <> 1 then raise exception 'archive not recorded'; end if;

  -- Unknown mother: retryable not-found.
  begin
    perform public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000005', 'care_item.upsert',
      base || '{"source_care_item_id":"bbbbbbbb-bbbb-4ccc-8ddd-eeeeeeeeeeee","source_mother_id":"99999999-3333-4444-8555-666666666666"}');
    raise exception 'unknown mother was accepted';
  exception when sqlstate 'P0002' then null;
  end;

  -- Bad payload: permanent error.
  begin
    perform public.apply_dawa_mom_care_item('10000000-0000-4000-8000-000000000006', 'care_item.upsert', '{"title":"x"}');
    raise exception 'bad payload was accepted';
  exception when sqlstate '22023' then null;
  end;

  if has_function_privilege('authenticated', 'public.apply_dawa_mom_care_item(uuid, text, jsonb)', 'execute')
     or has_function_privilege('anon', 'public.apply_dawa_mom_care_item(uuid, text, jsonb)', 'execute') then
    raise exception 'app users can call the receiver RPC';
  end if;
  if has_table_privilege('authenticated', 'public.dawa_mom_care_plan_items', 'insert')
     or has_table_privilege('anon', 'public.dawa_mom_care_plan_items', 'select') then
    raise exception 'care plan mirror is writable by app users or readable by anon';
  end if;
end $$;

-- A signed-in clinician with no link to this mother sees nothing.
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-00000000ffff","role":"authenticated"}';
do $$
begin
  if exists (select 1 from public.dawa_mom_care_plan_items) then
    raise exception 'unrelated clinician can read the care plan';
  end if;
end $$;
reset role;

select 'care_plan_receiver: ok';
rollback;
