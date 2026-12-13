-- 13 Dec 2026, asked by Samuel: the 6 clinician accounts with no clinic are
-- linked to the single Dawa clinic ("Dawa Mom", ESaubfcHXr7KECsUKSrN) so they
-- can see its patients before the team test. Only these 6 rows change, and
-- only while their clinic is still empty. The rows before the change are
-- backed up privately (prod_backups_20261213_clinic, not in git).
update public.doctor
set clinic_id = 'ESaubfcHXr7KECsUKSrN'
where clinic_id is null
  and id in ('bZpObjYWxYYYKiLMbrM5','869mfZ0zb7HLHihWl8ry','2SMzOWWzDWxKcPRwH8OP','OZYDf71imh9wvYvh7zFb','9bJDIfGkuJktAkd3PpZx','fXYWGbfiNpTjSVUsycX8');
