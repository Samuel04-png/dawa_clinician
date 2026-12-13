# Dawa Clinician: Phase 2 UX polish

Branch `feature/ux-polish-clinician` (local commits only, not pushed or deployed).
UI and UX changes only. No change to clinical logic, vaccine schedules, sync, RLS or data models.
No packages added. Haptics and sounds (both on by default, each with a Settings switch).

## What changed

### Patient list
- Rows show an avatar, name, age and stage chips, a children count, an **On DawaMom** badge and the
  last update. **No database ids anywhere.** Long ids become a short code (`DM-A29E` / `CL-1788`).
  Copy buttons still copy the full id.
- Search filters 250 ms after typing stops, and short codes are searchable.
- The no-match state reads "No match for 'Bup'. Try the Child Health ID or scan the QR on the mother's
  phone." and offers a **Scan QR** button.
- Children counts load as a second, optional read (`loadChildrenCounts`) after the list shows. RLS
  decides visibility.

### Patient record (`lib/features/patient_record/`)
- **Sticky header**: avatar, name, age, tap-to-call phone, clinic, a violet **On DawaMom** or blue
  **Clinic record only** badge, "Synced from DawaMom 5 days ago" (amber after 7 days), and
  "Last recorded 7 Dec by Nurse …". Actions: **Record visit** and **Refer**.
- **Care plan** (left), most urgent first. Each line opens its tab.
- **Tabs**: Overview, Children, Pregnancy & ANC, Screenings, Appointments, Timeline. The indicator
  slides and the content cross-fades.
- **Timeline**: mother and children merged, newest first. Each entry carries a violet
  `DawaMom · 2 h ago` or blue `Clinic · yesterday` pill, plus who recorded it. On screens 1180 px
  and wider it moves to a right-hand column.
- **Clinic-only mothers** see "No DawaMom data yet. Record here." and **Invite to DawaMom**, a sheet
  with a QR code, SMS text, Copy and Open SMS. It creates nothing on the server.
- Readable record ids on Home, the list and the record.

### Scans, offline and forms (added 12 Dec)
- **Scan status labels** (`ScanStatusChip` in `clinical_care_ui.dart`): **Captured → Queued → Uploading →
  Analysing → Ready**, or **Failed** with Try again. Each has a colour, a five-step track and a one-line hint,
  and screen readers hear it. Ultrasound, Cervical and Anemia read the chip from flags they already had, so
  the flows themselves are unchanged.
- **Offline banner**: "You’re offline. Patients saved on this device still open, and new results wait here until
  you’re back online." It also says "3 results are waiting to send." The count is a read-only look at the outbox.
- **Cervical outcomes** no longer say "Supabase" or "Inference". For example: "Result ready and saved to the
  patient record", "Saved on this device. It will send when you’re back online."
- **Form errors** say what to do, with the same limits. For example: "Use 10 digits, like 0971 234 567." and
  "Weight looks off. Enter 0.5 to 30 kg (check the scale shows kg, not grams)."
- **Anemia empty state**: "No anemia patients assigned to you yet. Anemia patients are assigned by an admin…
  Ask your clinic admin to assign the mothers you screen." The RLS is unchanged.
- **Sidebar**: a brand bar grows in beside the current page.

### Sounds (added 12 Dec, approved by Samuel)
- `audioplayers` was added, approved by Samuel. The three DawaMom sounds are bundled in `assets/audios/sounds/`.
- A chime plays on save, another on a milestone, and an alert on an error. Taps and selections stay silent.
  Sounds are throttled to one per 600 ms. Sound is **on by default**, and Settings has a **Sounds** switch next to
  **Haptic feedback**.

### Scans in the patient record (added 12 Dec)
- **Every scan type is already saved linked to the patient.**

  | Table | Field |
  |---|---|
  | `cacx_screening_results` | `patient_id` |
  | `ultrasound_scan_records` | `patient_id` (FK to `mother.id`) |
  | `anemia_screening_records` | `patient_id` |

- **Fixed a lookup gap (read only)**: cervical scans started from the record were saved under the mother's
  clinic reference, while scans started from the Cervical module were saved under her row id. The record only
  searched the first, so the Scans tab now searches both ids. There is no data change.
- **Scans tab** (was "Screenings"):
  - shows the latest cervical result
  - one history for every type, with All / Cervical / Ultrasound / Anemia filter chips and counts, newest first
  - each row shows date and time, result, a status chip in the risk colour, the source (Dawa device / Online),
    and who recorded it (You / Another clinician)
  - tapping a row opens the detail: measurements, findings, gestational age, confidence, notes and the image
    when one exists
  - if one type fails to load, a notice says so instead of showing "no scans"
- **Clinic-wide scan history: DEPLOYED to Clinician production on 12 Dec 2026 with Samuel's typed approval.**
  Backup first: `Dawa_work/prod_backups_20261212_scans`. Afterwards, production showed the 3 new policies,
  RLS still on, and no policy open to anon or public.
  `supabase/migrations/202612120002_clinic_shared_scan_read.sql` adds one read-only SELECT policy to each of
  cervical, ultrasound and anemia. A clinician can read scans for any patient they can already see under
  per-clinic access (`can_access_mother` from 202612070001, so this also covers admins and district officers).
  It also matches cervical scans saved under the mother's external DawaMom id. Inserts, updates and deletes
  stay with the recorder, and anon gets nothing.
  - Test: `supabase/tests/clinic_shared_scan_read.sql` (rolled back). It proves a same-clinic colleague sees the
    scans, another clinic and anon see none, and a colleague cannot edit or delete them. It failed before the
    migration and passes after it on the local DB.
  - Note: on the local DB, `supabase/tests/clinic_scoped_access.sql` fails at "anon can query mothers"
    because the local DB grants anon SELECT on `mother`. That is local drift and not part of this change.
    Check the same grant on production before deploying.

### Digital under-five health book and the card QR (added 12 Dec)
- **Health book** tab on the child record (`child_health_book.dart`), in our own design: a warm record page
  with ruled rows.
  - **Identity band**: name, age, date of birth, mother, a "doses due now" chip, "Linked to DawaMom", and the
    **Child Health ID QR** (the same code the printed card carries).
  - **01 Birth**: date, sex, weight with a low-birth-weight flag, length, place, who registered.
  - **02 Immunisation register**: antigen, due date, a dated **GIVEN stamp**, batch, given by and facility,
    grouped by visit age. Late and due doses have a one-tap **Record**.
  - **03 Vitamin A and deworming**, and **04 Growth record** (weight, length, MUAC, head), with Add measurement.
  - "Update the book: record today's visit" uses the existing visit dialog.
  - Motion: sections settle in one after another and stamps press in. Under reduced motion they appear at once.
- **Scan → book → update**:
  - Find a child › Scan QR has a viewfinder with corner brackets and a sweeping line.
  - A scanned `dawa-child:` code plays a haptic, shows the match, then opens the child's **health book**
    automatically.
  - Typed IDs show the match with an **Open health book** button.
  - Lookup uses the existing `findByHealthId` RPC and audit. RLS is unchanged.
- `ClinicalFeedback` provides haptics on rows, filters, tabs, actions and saves. It is on by default,
  with a **Haptic feedback** switch in Settings.
- One confirmation for saves (success haptic plus a check) and one for errors.
- The referral urgency segment takes the urgency's colour, and Emergency plays a warning haptic.

## Care structure (how the record supports a clinic day)
1. **Intake and matching**: the Overview starts with how the record came in.
   - DawaMom mothers: "Joined from DawaMom sign-up", sync freshness, and a note that violet facts came
     from the app.
   - Clinic-only mothers: a plain notice and an invite.
   - There is no stored matching method yet (gap G1), so the screen states only what the record shows.
2. **Care plan**: arranges facts the record already holds (vaccine card states, missing registration
   fields, sync older than 7 days, no screening on file) into Now / Soon / Next. It makes no new
   clinical decisions.
3. **Actions**: Record visit (the full maternal record), Refer, and every care-plan line opens the tab
   where the work happens. Giving a dose stays at 2 taps: "Give today", then "Record dose".
4. **Timeline**: one merged history with the source and age of every fact.
5. **Handoffs**: "Last recorded … by …" in the header tells the next nurse or doctor who saw the file
   last. The care plan is the "waiting for you" list.

## Before / after
`Dawa_work/phase2_before/clin-*.png` vs `Dawa_work/phase2_after/clin-*.png`, captured with the same
script. Side by side (old on top) in `Dawa_work/phase2_compare/`:
`clin-patients.png`, `clin-mother.png`, `clin-mother-timeline.png`, `clin-home.png`, `clin-settings.png`,
`clin-anemia.png`, `clin-cacx.png`, `clin-ultrasound.png`.

## Assets
| Asset | Source | Licence |
|---|---|---|
| QR in the invite sheet | Drawn with the `barcode` library already bundled through `pdf` | Apache-2.0 (existing dependency) |
| Icons | Material / Phosphor (existing) | Existing |

Sounds: notification_03, notification_05 and error_notification (from DawaMom). Approved for use by Samuel, 2026-12-12. No Lottie files.

## Tests
- `flutter test`: 718 pass, 11 fail. The same 11 fail on the base commit; I compared the lists test by
  test, so none are new.
- Updated tests for the new layout and copy:
  - `patient_pages_audit_test.dart`: open the Screenings tab, "Record visit", short id
  - `patient_registry_phase3_test.dart`: new no-match copy and the Scan button
- New tests in `test/patient_record_shell_test.dart`:
  - source pill and freshness
  - short codes
  - the shell with DawaMom data, without DawaMom data, and on a phone
  - `ClinicalFeedback`
- New `test/clinical_feedback_sound_test.dart`, `test/patient_scans_test.dart` and `test/child_health_book_test.dart`.
- New `test/scan_status_chip_test.dart`: every stage at 320 px, and Try again on Failed only.
- Copy updated in `offline_status_banner_test.dart`, `anemia_workflow_test.dart` and `cacx_device_connection_test.dart`.

## Needs human review
- **Invite link**: `dawaMomInviteLink` is `https://dawa-health.com/`. Confirm the real download link.
- **Print**: a mother's record has no print feature yet, so the button is left out (child cards
  already print).
- **"Last recorded by"** only covers vaccine doses. Screening rows don't store who recorded them.
- **Anemia list (G8)**: still empty until an admin assigns patients in `anemia_patient_access`. The empty state now says so.
- **Pending reviews** on Home still shows "—". No shared review queue exists, so I left it honest.
- The 3-column record layout was checked at 1280 px. The right-hand timeline column needs 1180 px of
  content width, so it shows on wider screens. A tablet check is still to do.
- Haptics on a real device (web has none).
- Scan chips were checked by widget test and screenshot. The live Uploading/Analysing states need a real
  Dawa device or scanner.
- **Local web build**: `flutter build web` left `assets/who_growth/` empty in the output, so the child record
  showed "Child record unavailable" on the local web preview until the file was copied in. Check the release web
  build before shipping the web version. Phone builds are not affected.
