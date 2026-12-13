-- Security tidy-up (approved by Samuel, 12 Dec 2026).
--
-- 1. Signed-out (anon) callers lose all table privileges in public
--    (appointments, doctor, clinic, patients, scans, notifications...). RLS
--    already gave anon no rows; this removes the leftover grants.
-- 2. The service-catalog worker RPCs (claim/complete) were executable by anon
--    and by any signed-in user, who could claim or finish sync jobs. Only the
--    worker (service role) calls them. enqueue stays available to signed-in
--    users (used by triggers), but not to anon.
--
-- The app and Edge Functions use a user JWT or the service role, never anon.
begin;

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges for role postgres in schema public
  revoke all on tables from anon;
alter default privileges for role postgres in schema public
  revoke all on sequences from anon;

revoke all on function public.claim_service_catalog_sync_jobs(integer, text)
  from public, anon, authenticated;
revoke all on function public.complete_service_catalog_sync_job(uuid, text, boolean, text, timestamptz, boolean)
  from public, anon, authenticated;
revoke all on function public.enqueue_service_catalog_sync_job(uuid)
  from public, anon;
grant execute on function public.claim_service_catalog_sync_jobs(integer, text) to service_role;
grant execute on function public.complete_service_catalog_sync_job(uuid, text, boolean, text, timestamptz, boolean) to service_role;

commit;
