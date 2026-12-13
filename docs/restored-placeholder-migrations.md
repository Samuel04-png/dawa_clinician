# Restored placeholder migrations (12 Dec 2026)

Four migrations had their SQL replaced by one-line placeholders in commit
7b33a9b ("Add clinician updates and George device integration handoff").
Production had already applied the real versions, so nothing changed there,
but `supabase db reset` failed on the placeholder text and a fresh local
database could not match production.

| Migration | Restored from | Checked against production (12 Dec schema) |
|---|---|---|
| 202607080001_add_dawa_mom_patient_sync_fields | parent of 7b33a9b | `mother` has source_project, source_mother_id, source_user_id, registration_source, synced_at, source_deleted_at |
| 202607180001_schedule_dawa_mom_status_outbox | parent of 7b33a9b | Schedules `dawa-clinician-status-outbox-every-minute` (cron data isn't in dumps) |
| 202607210001_add_appointment_assessments_and_results | a3967ef (feature/dawa-platform-sync) | All 5 functions and both tables (clinical_assessment_audit, patient_appointment_summaries) exist |
| 202607210002_refresh_patients_view_for_pregnancy_sync | a3967ef | `patients` is a security_invoker view over `mother` |

Production records these versions as applied, so `supabase db push` never
re-runs them. Restoring the files changes nothing in production.

## Duplicate outbox schedule (fix ready, not deployed)
202607180001 shows production already had an every-minute schedule for
the status outbox. 202612120003 (deployed today) added a second one, so the
worker now runs twice a minute. That's safe, because each event is claimed
by only one run, but it's wasteful.
`202612120007_dedupe_status_outbox_schedule.sql` removes the newer job only
if the original one exists. Deploy it with `supabase db push --linked` once
approved.
