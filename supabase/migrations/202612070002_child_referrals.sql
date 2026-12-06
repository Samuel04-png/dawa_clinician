-- Referrals between clinics (MwanaLink feature b).
--
-- A clinician refers a child (and so the mother's record) to another clinic
-- with a reason and urgency. Sending the referral links the mother to the
-- receiving clinic (mother_clinic_access reason 'referral'), so its staff can
-- open the record. The receiving clinic accepts or declines, then marks it
-- completed with an outcome; the sending clinic can cancel while it is open.
--
-- Depends on 202612070001_clinic_scoped_access.sql. Nothing is sent to
-- DawaMom in this version.

begin;

create table if not exists public.child_referrals (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children(id) on delete cascade,
  mother_id text not null references public.mother(id) on delete cascade,
  from_clinic_id text not null references public.clinic(id),
  to_clinic_id text not null references public.clinic(id),
  urgency text not null default 'routine',
  reason text not null,
  status text not null default 'sent',
  created_by uuid not null,
  created_by_name text,
  created_at timestamptz not null default now(),
  responded_by uuid,
  responded_by_name text,
  responded_at timestamptz,
  response_note text,
  closed_at timestamptz,
  updated_at timestamptz not null default now(),
  constraint child_referrals_clinics_check check (from_clinic_id <> to_clinic_id),
  constraint child_referrals_urgency_check check (urgency in ('routine', 'urgent', 'emergency')),
  constraint child_referrals_status_check
    check (status in ('sent', 'accepted', 'declined', 'completed', 'cancelled')),
  constraint child_referrals_reason_check check (length(trim(reason)) between 5 and 500),
  constraint child_referrals_note_check check (response_note is null or length(response_note) <= 500)
);

create index if not exists child_referrals_to_idx on public.child_referrals (to_clinic_id, status, created_at desc);
create index if not exists child_referrals_from_idx on public.child_referrals (from_clinic_id, created_at desc);
create index if not exists child_referrals_child_idx on public.child_referrals (child_id, created_at desc);

drop trigger if exists set_child_referrals_updated_at on public.child_referrals;
create trigger set_child_referrals_updated_at before update on public.child_referrals
  for each row execute function public.set_updated_at();

alter table public.child_referrals enable row level security;
revoke all on table public.child_referrals from public, anon, authenticated;
grant select on table public.child_referrals to authenticated;
grant all on table public.child_referrals to service_role;

drop policy if exists child_referrals_select on public.child_referrals;
create policy child_referrals_select on public.child_referrals
  for select to authenticated
  using (
    public.current_clinician_is_admin()
    or from_clinic_id = public.current_clinician_clinic_id()
    or to_clinic_id = public.current_clinician_clinic_id()
  );

create or replace function public.current_clinician_name()
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select nullif(trim(d.name), '') from public.doctor d where d.id = public.current_clinician_id()),
    (select nullif(trim(u.display_name), '') from public."user" u
     where u.id = auth.uid()::text or u.uid = auth.uid()::text limit 1)
  );
$$;
revoke all on function public.current_clinician_name() from public, anon;

create or replace function public.create_child_referral(
  p_child_id uuid,
  p_to_clinic_id text,
  p_urgency text,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  child_row public.children%rowtype;
  my_clinic text := public.current_clinician_clinic_id();
  reason_text text := trim(coalesce(p_reason, ''));
  urgency_text text := lower(trim(coalesce(p_urgency, 'routine')));
  new_id uuid;
begin
  if public.current_clinician_id() is null then
    raise exception using errcode = '42501', message = 'Clinician access is required';
  end if;
  if my_clinic is null then
    raise exception using errcode = '42501',
      message = 'Your account is not linked to a clinic. Ask an admin to add you to one.';
  end if;
  select * into child_row from public.children where id = p_child_id and source_deleted_at is null;
  if child_row.id is null or not public.can_access_mother(child_row.mother_id) then
    raise exception using errcode = 'P0002', message = 'Child not found';
  end if;
  if p_to_clinic_id is null or not exists (select 1 from public.clinic where id = p_to_clinic_id) then
    raise exception using errcode = '22023', message = 'Choose the clinic to refer to';
  end if;
  if p_to_clinic_id = my_clinic then
    raise exception using errcode = '22023', message = 'Choose a different clinic from your own';
  end if;
  if urgency_text not in ('routine', 'urgent', 'emergency') then
    raise exception using errcode = '22023', message = 'Choose how urgent the referral is';
  end if;
  if length(reason_text) not between 5 and 500 then
    raise exception using errcode = '22023', message = 'Give a reason of at least 5 characters';
  end if;
  if exists (
    select 1 from public.child_referrals r
    where r.child_id = p_child_id and r.to_clinic_id = p_to_clinic_id and r.status in ('sent', 'accepted')
  ) then
    raise exception using errcode = '23505', message = 'This child already has an open referral to that clinic';
  end if;

  insert into public.child_referrals (
    child_id, mother_id, from_clinic_id, to_clinic_id, urgency, reason, created_by, created_by_name
  ) values (
    child_row.id, child_row.mother_id, my_clinic, p_to_clinic_id, urgency_text, reason_text,
    auth.uid(), left(public.current_clinician_name(), 160)
  ) returning id into new_id;

  perform public.grant_mother_clinic_access(child_row.mother_id, p_to_clinic_id, 'referral');
  return new_id;
end;
$$;

revoke all on function public.create_child_referral(uuid, text, text, text) from public, anon;
grant execute on function public.create_child_referral(uuid, text, text, text) to authenticated;

-- accept / decline (receiving clinic, while sent); complete (receiving
-- clinic, once accepted); cancel (sending clinic, while sent or accepted).
create or replace function public.update_child_referral(
  p_referral_id uuid,
  p_action text,
  p_note text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  referral public.child_referrals%rowtype;
  my_clinic text := public.current_clinician_clinic_id();
  action_text text := lower(trim(coalesce(p_action, '')));
  note_text text := nullif(trim(coalesce(p_note, '')), '');
  next_status text;
begin
  if public.current_clinician_id() is null or my_clinic is null then
    raise exception using errcode = '42501', message = 'Only clinicians at the clinics involved can update a referral';
  end if;
  select * into referral from public.child_referrals where id = p_referral_id for update;
  if referral.id is null
     or (referral.to_clinic_id <> my_clinic and referral.from_clinic_id <> my_clinic) then
    raise exception using errcode = 'P0002', message = 'Referral not found';
  end if;
  if note_text is not null and length(note_text) > 500 then
    raise exception using errcode = '22023', message = 'Keep the note under 500 characters';
  end if;

  next_status := case
    when action_text = 'accept' and referral.status = 'sent' and referral.to_clinic_id = my_clinic then 'accepted'
    when action_text = 'decline' and referral.status = 'sent' and referral.to_clinic_id = my_clinic then 'declined'
    when action_text = 'complete' and referral.status = 'accepted' and referral.to_clinic_id = my_clinic then 'completed'
    when action_text = 'cancel' and referral.status in ('sent', 'accepted') and referral.from_clinic_id = my_clinic then 'cancelled'
  end;
  if next_status is null then
    raise exception using errcode = '22023', message = 'This referral cannot be changed that way';
  end if;
  if next_status in ('declined', 'cancelled') and (note_text is null or length(note_text) < 5) then
    raise exception using errcode = '22023', message = 'Say why, in at least 5 characters';
  end if;

  update public.child_referrals
  set status = next_status,
      responded_by = auth.uid(),
      responded_by_name = left(public.current_clinician_name(), 160),
      responded_at = now(),
      response_note = coalesce(note_text, response_note),
      closed_at = case when next_status in ('declined', 'completed', 'cancelled') then now() end
  where id = referral.id;
  return next_status;
end;
$$;
revoke all on function public.update_child_referral(uuid, text, text) from public, anon;
grant execute on function public.update_child_referral(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';

commit;
