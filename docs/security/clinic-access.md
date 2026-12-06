# Per-clinic access

Migration: `supabase/migrations/202612070001_clinic_scoped_access.sql`.
Tests: `supabase/tests/clinic_scoped_access.sql`, `test/clinic_access_admin_test.dart`.
Screens: Profile → Workspace administration → **Clinics and access**. Captures: `docs/qa/clinic-access/`.

## Who sees a patient

A clinician sees a mother, her pregnancy records (first encounter, parity,
encounters) and her children when her record is linked to the clinician's
clinic (`doctor.clinic_id`). Links live in `mother_clinic_access` and are
added automatically:

| Reason | When |
| --- | --- |
| `registered` | A clinician at the clinic creates the mother, or her `clinic_name` matches a clinic |
| `appointment` | An appointment is created or reassigned to the clinic or one of its clinicians |
| `encounter` | An encounter is recorded at the clinic |
| `referral` | Reserved for referrals between clinics |
| `lookup` | Her child's Child Health ID is scanned or typed at the clinic (also logged in `child_access_log`) |
| `backfill` | Existing patients when the migration runs with a single clinic |

Also:

- A clinician always sees records they created (`created_by`), even before a link exists.
- Admins (auth `app_metadata.role = 'admin'`) see everyone.
- District officers (`district_officers`, set only by admins) can read, but not change, records linked to any clinic whose `clinic.district` matches theirs.
- A clinician with no clinic sees only their own registrations, and a Child Health ID lookup tells them to ask an admin to add them to a clinic.
- Child RPCs are security definer, so a trigger on `children`, `child_immunizations` and `child_growth_measurements` enforces the same rule on writes. Service-role sync is unaffected.
- Signed-in users can no longer TRUNCATE the patient tables (TRUNCATE ignores row security).

## Backfill

Existing links come from appointments, encounters and clinic names. When only
one clinic exists (production today: 1 clinic, 28 of 34 clinician accounts in
it) every existing mother is linked to it, so nothing changes for those
clinicians. The 6 clinician accounts with no clinic (no name on file) will see
only their own registrations until an admin adds them to a clinic.

## Deploy

Not deployed. Order: admin-role fix (live), QR migration `202612010002`, then
`202612070001`. No Edge Function changes. Ship the app (admin screen and
lookup messages) after the migration.
