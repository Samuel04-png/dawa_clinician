# Pending tasks, 12 Dec 2026 (branch feature/pending-tasks-clinician)

| Item | What changed | Deploy needed |
|---|---|---|
| Birth doses | BCG and OPV 0 read as due (not late) for 14 days, in both apps. The schedule data is unchanged. | App release only |
| Admin PIN | The shared PIN 123456 is gone. The create-account screen requires the real admin role (`current_clinician_is_admin`), and accounts are made by the new `admin-create-clinician` function. | Function `admin-create-clinician` + app release |
| Home patients | DawaMom mothers show "On DawaMom" and a `DM-` short code (the query now selects `source_project`). | App release only |
| Outbox | `process-dawa-mom-status-outbox` handles up to 50 events a run, claimed in batches of 25, within a 40 s budget. | Function + optional migration `202612120003` (every-minute schedule) |
| Clinic visits to DawaMom | `clinic_visit.upsert` events for booked, moved, cancelled or completed visits. See DawaMom `docs/clinic-visits-from-clinician.md`. | Migration `202612120004` + function (after the DawaMom side) |

## Exact deploy steps (only with Samuel's typed OK)
1. DawaMom (`himbfndvsuwiudtzjojh`): `supabase db push --linked` (applies
   `202612120001_clinic_visits_from_clinician.sql`), then
   `supabase functions deploy receive-dawa-clinician-appointment-status --no-verify-jwt --project-ref himbfndvsuwiudtzjojh`.
2. DawaClinician (`eatliepvwrviogsnqavu`): `supabase db push --linked` (applies
   `202612120003` and `202612120004`), then:
   - `supabase functions deploy process-dawa-mom-status-outbox --no-verify-jwt --project-ref eatliepvwrviogsnqavu`
   - `supabase functions deploy admin-create-clinician --project-ref eatliepvwrviogsnqavu` (keeps JWT verification on)
3. `202612120003` needs the Vault secret `dawa_clinician_worker_secret`. It is
   already used by the service-catalog schedule, so it should exist.
4. Recommended Supabase Auth setting: turn off public sign-ups on DawaClinician.
   The new screen no longer needs them, and the old PIN was only checked in
   the app.

## Local test notes
- New SQL tests pass: `clinic_shared_scan_read.sql` and `clinic_visit_sync.sql`.
- `admin_role_security.sql`, `child_health_records.sql`, `child_schedule_admin.sql`
  and `clinic_scoped_access.sql` fail on the local DB both with and without
  these changes. The cause is local database drift (broad grants and admin
  seed data), not these changes.
