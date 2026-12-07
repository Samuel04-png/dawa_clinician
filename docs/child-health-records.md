# Child health records (postnatal Phase 1)

Clinicians reach a child from the mother's patient record (**Patients → patient
→ Children**). The child record (`/childHealth?childId=`) has two tabs:

- **Immunisation:** due and overdue doses with a one-tap *Record*, the full card
  grouped by visit age, and *Corrections* (entries voided as entered in error).
- **Growth:** the latest measurement with WAZ, HAZ, WHZ and MUAC, flags, the
  weight-for-age and length/height-for-age charts against the WHO Child Growth
  Standards, and the measurement history with z-scores.

Code: `lib/features/child_health/`. Migration:
`supabase/migrations/202611300001_add_child_health_records.sql`. Verification:
`supabase/tests/child_health_records.sql`.

## Clinical rules (verify before release)

| Rule | Value | Where |
| --- | --- | --- |
| EPI schedule | Zambia EPI defaults, identical to DawaMom | `child_vaccine_schedule` table |
| Open questions (inactive) | R21 at 6/7/8/18 months, IPV 2 at 9 months, OPV 4 (no age) | `active = false` |
| Overdue | the day after the due date | `ChildVaccineRules.overdueGraceDays` |
| Underweight / stunted / wasted | WAZ / HAZ / WHZ < −2 (severe < −3) | `GrowthThresholds` |
| MUAC zones (6–59 months) | red < 11.5, yellow 11.5 to < 12.5, green ≥ 12.5 cm | `GrowthThresholds`; verify against Zambia IMAM guidance |
| Low birth weight | < 2.5 kg | `ChildProfile.lowBirthWeight` |
| Ranges | weight 0.5–30 kg, length/height 30–125 cm, MUAC 5–25 cm | RPCs and `MeasurementDraft` |
| Lying/standing | default lying under 24 months, standing from 24; WHO ±0.7 cm adjustment | `record_child_growth_measurement`, `GrowthAssessment` |

**The EPI schedule and the growth/MUAC thresholds need clinical verification
against current MoH and IMAM guidance before release.** Setting a schedule row
`active = true` (with an `age_in_days`) shows it in the app without a release.
The schedule is seeded separately in each Supabase project: change both.

The WHO LMS tables are bundled at `assets/who_growth/` (source and checksums in
`SOURCE.md`); z-scores are computed in the app and are not stored.

## Writes and access

The four tables are select-only for clients
(`current_clinician_id() is not null or current_clinician_is_admin()`, the same
scoping as synced DawaMom risk alerts). All writes go through RPCs that check
that scope and stamp the signed-in clinician and their clinic:

| RPC | Purpose |
| --- | --- |
| `create_child_for_patient` | Add a child (name, sex, DOB under 5 years, optional birth weight/length) |
| `record_child_immunization` | Active schedule dose; not in the future, not before DOB; one recorded dose per vaccine/dose |
| `record_child_growth_measurement` | Ranges and date rules; blocks the same child/date/values twice |
| `void_child_health_record` | Entered in error: reason ≥ 5 characters; keeps who and when; never deletes |

## Sync with DawaMom

| Direction | Events | Transport |
| --- | --- | --- |
| DawaMom → Clinician | `child.upsert`, `child.archived` | DawaMom outbox → `sync-dawa-mom-child` → `apply_dawa_mom_child` |
| Clinician → DawaMom | `child.upsert` (clinician-created), `child_immunization.upsert/.voided`, `child_growth.upsert/.voided` | `integration_outbox` (aggregate `child`) → `process-dawa-mom-status-outbox` → DawaMom `receive-dawa-clinician-child-health` |

Only children of mothers with `source_project = 'dawa_mom'` are sent to DawaMom.
Both receivers are idempotent (replay ledger plus stable source ids) and ignore
stale versions. Example dose payload:

```json
{
  "event_id": "uuid", "event_type": "child_immunization.upsert",
  "source": "dawa_clinician", "clinician_child_id": "uuid",
  "source_child_id": "DawaMom child uuid or null", "source_mother_id": "uuid",
  "record_id": "uuid", "vaccine_code": "BCG", "dose_number": 1,
  "date_given": "2026-11-30", "facility_name": "…", "batch_number": null,
  "recorded_by_name": "…", "void_reason": null, "voided_at": null,
  "source_updated_at": "…"
}
```

Deployment order: apply the migration, deploy `sync-dawa-mom-child` and the
updated `process-dawa-mom-status-outbox`, then set `DAWA_MOM_CHILD_HEALTH_URL`
once DawaMom has deployed its receiver. Secrets: `DAWA_CLINICIAN_SYNC_SECRET`
(inbound) and `DAWA_MOM_SYNC_SECRET` (outbound) are the existing ones.

Note: the outbox claim waits for earlier events of the same child to complete.
A permanently failed child event therefore holds later events for that child
until it is resolved, the same behaviour as appointment callbacks.

## Phase 2

Migration `202611300002_add_child_supplements.sql` adds the schedule `category`
column and seeds the vitamin A and deworming rounds (identical to DawaMom
`202611300004`). **Verify them against Zambia Child Health Week guidance.** They
appear in a "Vitamin A and deworming" card on the Immunisation tab and record
through the existing RPCs and sync events.

**Visits booked in DawaMom:** a mother can book a child health visit, which
arrives as an existing appointment with `appointment_type = 'child_immunization'`
and the doses in the reason. After recording a dose, the clinician is offered
**Mark the visit attended** for an open child visit dated today or earlier. That
uses `update_dawa_mom_appointment_status`, which syncs the completed status to
DawaMom. Visits still open after their date count as missed in the report.

**Child health report:** opened from the "Child health report" button on the
Patients page, at `/childHealthReport`. You choose a period (this month, last
month, last 3 months) and a scope (all records, or records entered at your
clinic). The report is computed in the app by `ChildHealthReport.build`
(unit-tested) and stores nothing. It shows:

- doses given by vaccine and dose (voided entries excluded)
- fully immunised under 1 (12–23 months) and under 2 (24–35 months), against active vaccine rows only
- the Penta 1 → 3 dropout
- zero-dose children (older than 10 weeks with no Penta 1)
- vitamin A coverage in the last 6 months
- growth flags, MUAC zones and low birth weight, from each child's latest measurement
- children to follow up: overdue doses or a missed visit, with the mother's name and phone

**Copy CSV** puts the whole report on the clipboard, ready to paste into a
spreadsheet.

## Clinical defaults applied 2026-12-01 (pending Dr Kalisto's review)

Applied by migration `202612010001_apply_clinical_schedule_defaults.sql` (both projects) and in code. Dr Kalisto had not yet replied, so Samuel asked for researched defaults.

| Item | Default | Source |
| --- | --- | --- |
| Malaria vaccine | **Active**: 4 doses at 6, 7, 8 and 18 months, labelled "Malaria vaccine". Sources name different products (R21/Matrix-M vs RTS,S). Zambia launched it on 27 Oct 2025 in 83 of 88 target districts, with the remaining 5 in 2026, so there is no district targeting. | [WHO AFRO](https://www.afro.who.int/countries/zambia/news/zambia-launches-malaria-vaccine-protect-over-half-million-children), [Gavi](https://www.gavi.org/vaccineswork/zambia-rolls-out-malaria-vaccine-and-not-moment-too-soon) |
| IPV 2, OPV 4 | **Inactive**. No Zambian source confirms them. | none |
| Overdue | Mothers see "Due" until 14 days after the due date, then "Overdue". Clinicians see overdue from the day after. Mother reminders follow the 14-day rule. | Product decision |
| OPV 0 | Birth dose, given only in the first 14 days. After day 14 the mother sees "Birth dose window passed. Ask your clinic." It is not counted as overdue. | [WHO Table 1, Jan 2025](https://cdn.who.int/media/docs/default-source/immunization/immunization_schedules/table_1_january_2025_web_english.pdf) |
| BCG | Catch-up allowed up to 12 months, then "window passed". | WHO Table 1, Jan 2025 |
| MUAC | Red < 11.5 cm, yellow 11.5 to < 12.5 cm, green ≥ 12.5 cm. Clinicians see the zones; mothers see the number only. | WHO/UNICEF joint statement (2009); Zambia IMAM |
| Vitamin A | 100,000 IU at 6–11 months, then 200,000 IU every 6 months from 12 to 59 months. | Zambia Child Health Week rounds |
| Deworming | Every 6 months from 12 to 59 months: albendazole 200 mg under 24 months, 400 mg from 24 months. | Zambia Child Health Week rounds |

`child_vaccine_schedule.max_age_in_days` holds each dose's window (OPV 0 = 14 days, BCG = 365 days). All of these remain data or constants, so Dr Kalisto's answers can still change them.

## Child Health ID and QR lookup (migration `202612010002_add_child_health_id.sql`, both projects)

Every child has a `child_health_id` such as `DWC-7KQM-X3PA`. It is random and opaque: it encodes no name, date or phone number. The alphabet leaves out 0/O and 1/I/L so the ID can be read out.

- The ID is generated where the child is created and travels in `child.upsert`, so both apps show the same ID. Receivers keep an existing ID.
- **DawaMom:** the Baby tab shows the ID and a QR code encoding `dawa-child:<ID>`. Tap it for a larger code to show at the clinic.
- **DawaClinician:** go to Patients → **Find child** (`/childLookup`), then scan the QR code (camera, `mobile_scanner`) or type the ID.
  - The lookup calls `find_child_by_health_id`, which is gated by `can_access_child_health()`, the same access rule as the child record.
  - Other QR codes are ignored.
  - iOS needs `NSCameraUsageDescription`, which is now in `Info.plist`.

## Child schedule admin

Admins open **Profile → Workspace administration → Child schedule** to switch
vaccine, vitamin A and deworming doses on or off, and to change a dose's due
age or "give by" age. Every save needs a reason (5–500 characters).

- Server: `update_child_vaccine_schedule` (migration `202612060200`) checks
  `current_clinician_is_admin()`, validates the ages (0–1826 days, an active
  dose needs a due age, give-by on or after the due age), writes an
  append-only row to `child_vaccine_schedule_changes` and queues a
  `child_schedule.upsert` outbox event (aggregate `child_schedule`, id
  `CODE:dose`). The reason and admin name stay in DawaClinician.
- Only admins can read the change history. Nobody writes either table directly.
- DawaMom applies the change with `apply_dawa_clinician_schedule_event`
  (DawaMom migration `202612060200`), idempotent per event and ignoring older
  changes, so mothers' cards and reminders follow.
- Turning a dose off hides it from new cards and reminders. Doses already
  recorded stay on each child's record.

Deploy order: the admin-role fix (`202612060100`) first, then clinician
`202612060200`, DawaMom `202612060200`, redeploy
`receive-dawa-clinician-child-health` (DawaMom) and
`process-dawa-mom-status-outbox` (clinician), then ship the clinician app.

Tests: `supabase/tests/child_schedule_admin.sql`,
`test/child_schedule_admin_test.dart`. Captures: `docs/qa/schedule-admin/`.

## Printable child health card (PDF)

Branch `feature/child-health-card-pdf`. No database change.

- `lib/features/child_health/presentation/child_health_card_pdf.dart` builds an
  A4 card. The file is identical in both apps. It shows:
  - name, sex, date of birth, and the Child Health ID with its QR code
  - birth details
  - the next visit, or "Catch up now" with the overdue date if a dose is late
  - every vaccine dose, with the date given, where it was given and the batch
  - vitamin A and deworming
  - the 12 most recent measurements
  It uses black text and one brand tint, so it prints and photocopies well.
  There are no z-scores or flags on the card, and no HIV or other sensitive
  programme data must ever be added to it.
- DawaClinician: **Print card** on the child health record opens the system
  print/save/share dialog (`printing`).
- DawaMom: **Share health card** in the Baby tab actions opens the share
  sheet with the PDF, so the mother can send or print it.
- New packages: `pdf` and `printing` (DavBfr). These add `barcode`, `bidi`,
  `qr`, `path_parsing` and `pdf_widget_wrapper` to the lockfile. No existing
  package changed version.
- The PDF text is English only for now. Translating the printed card is a
  follow-up for when the translation review is done.
- Sample (synthetic): DawaClinician `docs/qa/child-health-card/sample.pdf`
  and `sample-page1.png`. To regenerate it, run
  `DAWA_WRITE_CARD_SAMPLE=1 flutter test test/child_health_card_pdf_test.dart`.

## Extra growth charts (migration `202612060001_add_head_circumference.sql`, both projects)

Branch `feature/growth-charts-extra`.

- **WHO tables.** `assets/who_growth/who_growth_lms.json` now also holds head
  circumference-for-age (`hcfa`) and BMI-for-age (`bfa`), 0 to 1856 days, from
  WHO's z-score expanded tables (downloaded 2026-12-06; checksums in the JSON).
  `test/fixtures/who_growth_reference_vectors.json` gained WHO's published SD
  values for both, and the unit tests reproduce them. The JSON and the test are
  identical in both apps.
- **Z-scores.** HCZ uses the plain LMS formula (not weight-based). BAZ uses
  WHO's restricted application beyond ±3 SD, like the other weight-based
  indicators. BMI is weight / (length or height in m)² after the ±0.7 cm
  lying/standing adjustment, so it matches WHO's length-based (under 24 months)
  and height-based (from 24 months) tables.
- **Flags (clinician only).** Overweight above +2 SD and obese above +3 SD
  (weight-for-length/height, or BMI-for-age when that is out of table range);
  head circumference outside ±2 SD (severe outside ±3 SD). The mother's calm
  status still uses weight-for-age, length-for-age and weight-for-length only.
  **Clinical review:** confirm the overweight and head-size wording and the
  follow-up notes with Dr Kalisto.
- **Charts.** Clinician: Weight, Length, Weight for length (weight-for-length
  under 24 months, weight-for-height from 24 months, charted by length or height
  in cm), Head and BMI, as chips that wrap on small phones. Latest measurement
  shows BAZ and HCZ. DawaMom: a Head chart appears only once the clinic has
  measured head circumference; the history lists it as "head 41.6 cm".
- **Data.** `child_growth_measurements.head_circumference_cm` (20 to 60 cm,
  optional) in both projects. Clinician `record_child_growth_measurement` gains
  a trailing `p_head_circumference_cm` (the old 7-argument signature is
  replaced); growth sync events carry the value; the DawaMom receiver and its
  Edge Function sanitizer accept it. Additive: existing rows keep null.
- **Deploy order.** Apply both `202612010002` (QR) and `202612060001`
  migrations, and redeploy `receive-dawa-clinician-child-health`, **before**
  shipping either app build from this branch: the apps now select
  `head_circumference_cm`.
- **Screenshots.** Clinician `docs/qa/growth-charts/` (before and after);
  DawaMom `docs/growth-charts-captures/`.
