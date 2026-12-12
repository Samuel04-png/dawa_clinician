-- 202607180001 (restored from history) already schedules the status outbox
-- worker as 'dawa-clinician-status-outbox-every-minute'. 202612120003 added
-- a second every-minute job under a new name, so the worker runs twice a
-- minute. That is harmless (claims use SKIP LOCKED) but wasteful.
-- Keep the original job; remove the newer one only if the original exists.
begin;

do $$
declare
  job_id bigint;
begin
  if to_regclass('cron.job') is null then
    return;
  end if;
  if exists (select 1 from cron.job where jobname = 'dawa-clinician-status-outbox-every-minute') then
    for job_id in
      select jobid from cron.job
      where jobname = 'dawa-clinician-dawa-mom-status-outbox-every-minute'
    loop
      perform cron.unschedule(job_id);
    end loop;
  end if;
end $$;

commit;
