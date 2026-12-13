-- Switch HIV follow-up on (13 Dec 2026). Dr Kalisto approved switching it on;
-- Samuel asked that every DawaClinician clinician account get HIV-care access.
-- The clinic rule still applies: staff see HIV records only for mothers
-- linked to their own clinic (accounts with no clinic see none). Each grant
-- is written to hiv_access_log.
begin;

with clinicians as (
  select distinct u.id, d.clinic_id
  from public.doctor d
  join auth.users u
    on u.id = d.auth_user_id
    or u.id::text = d."user_Id"
    or 'user/' || u.id::text = d."user_Id"
  where coalesce(u.raw_app_meta_data ->> 'hiv_care', '') <> 'true'
), granted as (
  update auth.users u
  set raw_app_meta_data = coalesce(u.raw_app_meta_data, '{}'::jsonb) || '{"hiv_care": true}'::jsonb
  from (select distinct id from clinicians) c
  where u.id = c.id
  returning u.id
)
insert into public.hiv_access_log (user_id, clinic_id, action)
select g.id, (select c.clinic_id from clinicians c where c.id = g.id limit 1), 'grant_hiv_care'
from granted g;

update public.app_feature_flags
set enabled = true, updated_at = now()
where key = 'hiv_followup';

commit;
