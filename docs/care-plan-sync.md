# DawaMom care plan → DawaClinician (built 12 Dec 2026, NOT deployed)

DawaMom already queues `care_item.upsert` / `care_item.archived` for every
care-plan change. Until now nothing in Clinician received them, so they waited
in DawaMom's outbox with `CARE_ITEM_ENDPOINT_NOT_CONFIGURED`.

- Function `sync-dawa-mom-care-item` checks the shared `x-dawa-sync-secret`
  and passes on only the visit fields (the raw source record is dropped).
- RPC `apply_dawa_mom_care_item` (service role only):
  - processes each event once (`integration_processed_events`)
  - ignores updates older than the stored row
  - returns PATIENT_NOT_SYNCED (retryable) until the mother has synced
- Table `dawa_mom_care_plan_items`: read-only, visible to clinicians who can
  already see the mother (`can_access_mother`). Archived items are hidden.
- Not yet shown on a Clinician screen. The patient Care plan section can read
  this table next.

## Deploy order (needs Samuel's OK)
1. Clinician: `supabase db push --linked` (applies 202612120008), then
   `supabase functions deploy sync-dawa-mom-care-item --no-verify-jwt --project-ref eatliepvwrviogsnqavu`
2. DawaMom: point the outbox at it:
   `supabase secrets set DAWA_CLINICIAN_CARE_ITEM_URL=https://eatliepvwrviogsnqavu.supabase.co/functions/v1/sync-dawa-mom-care-item --project-ref himbfndvsuwiudtzjojh`
   Queued items then deliver on the next outbox run.

## Tests
- `supabase/tests/care_plan_receiver.sql` covers replay, ordering, archive,
  unknown mother, bad payload, no app-user writes and no reads by unrelated
  clinicians.
- `supabase/functions/sync-dawa-mom-care-item/index_test.ts` (4 Deno tests).
