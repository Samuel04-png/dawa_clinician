# HIV follow-up (mother + HIV-exposed infant). Built 12-13 Dec 2026, OFF, NOT deployed

Approved to build by Samuel (Dr Kalisto agreed; the privacy review is cleared).
The schedule is seeded from the Zambia national guidelines (2022 consolidated
HIV guidelines, EID/HEI section) as understood while building. **A clinician
lead must check every `hei_schedule` row before the flag is switched on.**
Admins can edit the rows without an app release.

## Who can see what
- Clinician: only accounts with `app_metadata.hiv_care = true`, at a clinic
  linked to the mother (or who registered her). Admin role alone, district
  officers and other clinics see nothing.
- All reads and writes go through RPCs (`hiv_*`). The tables have no
  policies, so the app cannot read them directly.
- Each view, change and sync is written to `hiv_access_log` (append-only).
- The patient record shows a closed "Confidential follow-up" card under
  Children. Nothing is fetched until a clinician opens it.

## Sync with DawaMom (minimal)
- To DawaMom (`confidential_followup.upsert`): mother in follow-up (yes/no),
  and per child: follow-up active, next schedule key, next visit date. No
  status, results, risk group, feeding or outcome.
- From DawaMom: the mother's own opt-in answer (positive / negative /
  removed). It never overwrites a clinician-recorded status. The card labels
  it "Added by the mother in DawaMom; confirm at the clinic".
- Nothing is queued or applied while the flag is off.

## Switching it on (needs Samuel's OK; DawaMom side in its own doc)
1. `supabase db push --linked` (202612120009, 202612120010)
2. `supabase functions deploy sync-dawa-mom-followup --no-verify-jwt --project-ref eatliepvwrviogsnqavu`
   and redeploy `process-dawa-mom-status-outbox`
3. `supabase secrets set DAWA_MOM_FOLLOWUP_URL=https://himbfndvsuwiudtzjojh.supabase.co/functions/v1/receive-dawa-clinician-followup --project-ref eatliepvwrviogsnqavu`
4. Give named staff `hiv_care`: admin sets `app_metadata.hiv_care = true`.
5. Flag on: `update app_feature_flags set enabled = true where key = 'hiv_followup';`

## Tests
- `test/hiv_followup_test.dart` (7): schedule states, hidden while off,
  closed until opened, record a result, enrolment.
- `supabase/functions/sync-dawa-mom-followup/index_test.ts` (2).
- `supabase/tests/hiv_followup.sql`: flag off, permitted clinician,
  refused for same-clinic without `hiv_care`, other clinic and admin, no
  direct table reads, append-only log, neutral sync payload, self-report
  rules, nothing while off. **Not run yet** (local Docker was down).

## Switched on 13 Dec 2026
- Dr Kalisto approved; DB tests passed locally first; both projects backed
  up (prod_backups_20261213_hiv, owner-only, not in git).
- Applied 202612120009, 202612120010, 202612130001. Flag `hiv_followup` ON.
- All 34 clinician accounts were given `hiv_care` (Samuel's decision), each
  logged as `grant_hiv_care`. The 6 accounts with no clinic see no records.
- Grant one later account: in Supabase Auth, set its app metadata
  `"hiv_care": true`, or run
  `update auth.users set raw_app_meta_data = raw_app_meta_data || '{"hiv_care": true}' where email = '<email>';`
  Remove with `raw_app_meta_data - 'hiv_care'`.
- Switch off: `update app_feature_flags set enabled = false where key = 'hiv_followup';`
