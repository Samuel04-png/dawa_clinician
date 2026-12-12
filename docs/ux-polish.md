# Dawa Clinician: Phase 2 UX polish

Branch `feature/ux-polish-clinician` (local commits only, not pushed or deployed).
UI and UX changes only. No change to clinical logic, vaccine schedules, sync, RLS or data models.
No packages added. Haptics only, with no sounds.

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

### Feel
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

No Lottie files or sounds were added to the clinician app.

## Tests
- `flutter test`: 711 pass, 11 fail. The same 11 fail on the base commit; I compared the lists test by
  test, so none are new.
- Updated tests for the new layout and copy:
  - `patient_pages_audit_test.dart`: open the Screenings tab, "Record visit", short id
  - `patient_registry_phase3_test.dart`: new no-match copy and the Scan button
- New tests in `test/patient_record_shell_test.dart`:
  - source pill and freshness
  - short codes
  - the shell with DawaMom data, without DawaMom data, and on a phone
  - `ClinicalFeedback`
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
