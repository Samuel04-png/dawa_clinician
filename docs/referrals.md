# Referrals between clinics

A clinician refers a child to another clinic from the child health record
(**Refer**). They choose the clinic, how urgent it is (routine, urgent,
emergency) and write the reason. Referrals are listed under
**Patients → Referrals**, in two tabs: **Incoming** (with a count of referrals
waiting for a reply) and **Sent**.

| Who | When | Can |
| --- | --- | --- |
| Receiving clinic | Waiting for reply | Accept, or decline with a reason |
| Receiving clinic | Accepted | Mark completed, with an optional outcome note |
| Sending clinic | Waiting for reply or accepted | Cancel with a reason |

Emergency referrals show a warning to also phone the clinic and arrange
transport: the app does not alert the receiving clinic.

## Access

Sending a referral links the mother to the receiving clinic
(`mother_clinic_access` reason `referral`, see
[security/clinic-access.md](security/clinic-access.md)), so its staff can open
the mother's and child's records. The link stays after the referral closes.
A clinic not involved cannot see the referral.

## Database

Migration `supabase/migrations/202612070002_child_referrals.sql` (depends on
`202612070001_clinic_scoped_access.sql`):

- `child_referrals` table. Clinicians can only read it (admins and the two
  clinics involved); every write goes through the RPCs.
- `create_child_referral(child_id, to_clinic_id, urgency, reason)`: needs a
  clinic on the account and access to the mother; blocks a second open
  referral of the same child to the same clinic.
- `update_child_referral(referral_id, action, note)`: `accept`, `decline`,
  `complete`, `cancel` as in the table above.

Nothing is sent to DawaMom yet.

## Checks

```bash
psql "$LOCAL_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/child_referrals.sql
flutter test test/referrals_test.dart
flutter test --update-goldens tool/referrals_capture_test.dart   # docs/qa/referrals/
```
