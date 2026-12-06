-- Close the admin self-promotion hole.
--
-- Before: any signed-in account could update any row in public."user" (policy
-- "authenticated users can manage user records" was USING (true) WITH CHECK
-- (true)), and current_clinician_is_admin() trusted public."user".role. So any
-- account could set its own role to 'admin' and read or manage every
-- appointment, doctor, encounter and the service catalogue. Separately,
-- hemonix_screening_results was readable and writable by anon.
--
-- After:
--   * Admin comes only from auth.users.raw_app_meta_data ->> 'role' = 'admin'
--     (app_metadata). Users cannot change app_metadata; only the service role
--     or a database owner can.
--   * Existing admins (public."user".role = 'admin', matched exactly as the old
--     function matched them) are copied into app_metadata here, so the same
--     people stay admins.
--   * public."user": each account reads and writes only its own row (admins
--     may read all rows). Nobody but the service role can set role to admin,
--     change a role once set, or move a row to another account. No deletes.
--   * hemonix_screening_results: signed-in clinicians and admins only.
--
-- The app reads admin status only through current_clinician_is_admin(), and
-- every admin RLS policy calls it, so no app build is needed.
--
-- Rollback: restore the previous current_clinician_is_admin() and policies
-- from 202607170001 / the pre-migration schema backup. app_metadata.role is
-- harmless to leave in place.

begin;

-- ---------------------------------------------------------------------------
-- 1. Copy existing admins into app_metadata (same matching as the old check).
-- ---------------------------------------------------------------------------
do $$
declare
  promoted text;
  orphaned integer;
begin
  with admins as (
    select au.id
    from auth.users au
    where exists (
      select 1 from public."user" u
      where (u.id = au.id::text or u.uid = au.id::text)
        and lower(coalesce(u.role, '')) = 'admin'
    )
  ), updated as (
    update auth.users au
    set raw_app_meta_data = coalesce(au.raw_app_meta_data, '{}'::jsonb)
                            || jsonb_build_object('role', 'admin')
    from admins
    where au.id = admins.id
    returning au.email
  )
  select string_agg(coalesce(email, '(no email)'), ', ' order by email)
  into promoted
  from updated;

  select count(*) into orphaned
  from public."user" u
  where lower(coalesce(u.role, '')) = 'admin'
    and not exists (
      select 1 from auth.users au where u.id = au.id::text or u.uid = au.id::text
    );

  raise notice 'Admins copied to app_metadata: %', coalesce(promoted, 'none');
  raise notice 'public.user admin rows with no matching auth user: %', orphaned;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Admin check reads server-only app_metadata.
-- ---------------------------------------------------------------------------
-- Reads auth.users rather than the JWT so a change takes effect immediately,
-- without waiting for the user's token to refresh.
create or replace function public.current_clinician_is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select lower(coalesce(au.raw_app_meta_data ->> 'role', '')) = 'admin'
    from auth.users au
    where au.id = auth.uid()
  ), false);
$$;

revoke all on function public.current_clinician_is_admin() from public, anon;
grant execute on function public.current_clinician_is_admin() to authenticated;

-- ---------------------------------------------------------------------------
-- 3. public."user": own row only; role is not self-service for admin.
-- ---------------------------------------------------------------------------
create or replace function public.user_row_is_mine(p_id text, p_uid text)
returns boolean
language sql
stable
set search_path = public
as $$
  select auth.uid() is not null
     and (p_id = auth.uid()::text or p_uid = auth.uid()::text);
$$;

revoke all on function public.user_row_is_mine(text, text) from public, anon;
grant execute on function public.user_row_is_mine(text, text) to authenticated;

-- Values the apps write themselves at sign-up: clinician registration sets
-- 'clinician', patient creation sets 'Mother'. Anything else needs the
-- service role.
create or replace function public.guard_user_row_changes()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  privileged boolean := coalesce(auth.role(), '') = 'service_role'
    or current_user in ('postgres', 'supabase_admin');
  self_service_roles constant text[] := array['clinician', 'mother'];
begin
  if privileged then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.role is not null and lower(new.role) <> all (self_service_roles) then
      raise exception using errcode = '42501',
        message = 'This role can only be assigned by an administrator';
    end if;
    return new;
  end if;

  -- UPDATE
  if new.id is distinct from old.id or new.uid is distinct from old.uid then
    raise exception using errcode = '42501',
      message = 'An account record cannot be moved to another account';
  end if;
  if new.role is distinct from old.role then
    if old.role is not null
       or new.role is null
       or lower(new.role) <> all (self_service_roles) then
      raise exception using errcode = '42501',
        message = 'This role can only be changed by an administrator';
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.guard_user_row_changes() from public, anon, authenticated;

drop trigger if exists guard_user_row_changes on public."user";
create trigger guard_user_row_changes
  before insert or update on public."user"
  for each row execute function public.guard_user_row_changes();

alter table public."user" enable row level security;

revoke all on table public."user" from anon;
revoke delete, truncate, references, trigger on table public."user" from authenticated;
grant select, insert, update on table public."user" to authenticated;

drop policy if exists "authenticated users can manage user records" on public."user";
drop policy if exists user_select_own_or_admin on public."user";
drop policy if exists user_insert_own on public."user";
drop policy if exists user_update_own on public."user";

create policy user_select_own_or_admin on public."user"
  for select to authenticated
  using (public.user_row_is_mine(id, uid) or public.current_clinician_is_admin());

create policy user_insert_own on public."user"
  for insert to authenticated
  with check (public.user_row_is_mine(id, uid));

create policy user_update_own on public."user"
  for update to authenticated
  using (public.user_row_is_mine(id, uid))
  with check (public.user_row_is_mine(id, uid));

-- ---------------------------------------------------------------------------
-- 4. Hemonix screening results: clinicians and admins only.
-- ---------------------------------------------------------------------------
alter table public.hemonix_screening_results enable row level security;

revoke all on table public.hemonix_screening_results from anon;

drop policy if exists hemonix_insert on public.hemonix_screening_results;
drop policy if exists hemonix_select on public.hemonix_screening_results;
drop policy if exists hemonix_update on public.hemonix_screening_results;

create policy hemonix_select on public.hemonix_screening_results
  for select to authenticated
  using (public.current_clinician_id() is not null or public.current_clinician_is_admin());

create policy hemonix_insert on public.hemonix_screening_results
  for insert to authenticated
  with check (public.current_clinician_id() is not null or public.current_clinician_is_admin());

create policy hemonix_update on public.hemonix_screening_results
  for update to authenticated
  using (public.current_clinician_id() is not null or public.current_clinician_is_admin())
  with check (public.current_clinician_id() is not null or public.current_clinician_is_admin());

notify pgrst, 'reload schema';

commit;
