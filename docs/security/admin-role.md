# Admin role (migration `202612060100_secure_clinician_admin_role.sql`)

## What was wrong

- Every signed-in account could update every row of `public."user"`, and
  `current_clinician_is_admin()` trusted `public."user".role`. Any account
  (including patient accounts created from the app) could set its own role to
  `admin` and then read or manage all appointments, doctors, encounters and the
  service catalogue.
- `public."user"` rows (names, emails, phone numbers) were readable by every
  signed-in account.
- `hemonix_screening_results` was readable and writable without signing in.

## What changed

| Area | Now |
| --- | --- |
| Who is admin | `auth.users.raw_app_meta_data ->> 'role' = 'admin'`. Only the service role or a database owner can change app_metadata. |
| Existing admins | Copied into app_metadata by the migration, matched exactly as before (`public."user".id` or `.uid` equals the auth user id, role `admin` in any case). The migration prints who was copied and how many admin rows had no auth account. |
| `public."user"` | Read: own row (admins read all). Insert/update: own row only. No deletes. A trigger blocks setting `admin` or any role other than `clinician`/`Mother`, changing a role once set, and moving a row to another account, unless the caller is the service role. |
| Hemonix results | Signed-in clinicians (with a `doctor` row) and admins only. |

The app checks admin status only through the `current_clinician_is_admin` RPC
(profile screen, service catalogue), and every admin RLS policy calls the same
function, so no app build is needed.

## Granting or removing admin

In the Supabase SQL editor (runs as the database owner):

```sql
-- grant
update auth.users
set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb) || '{"role":"admin"}'
where email = 'person@example.org';

-- remove
update auth.users
set raw_app_meta_data = raw_app_meta_data - 'role'
where email = 'person@example.org';
```

The change applies on the person's next request (the check reads
`auth.users`, not the token).

## Review current admins (read-only)

```sql
select au.email, au.created_at, au.last_sign_in_at
from auth.users au
where au.raw_app_meta_data ->> 'role' = 'admin'
order by au.created_at;
```

Anyone in this list who should not be an admin may have self-promoted while the
hole was open: remove them with the statement above.

## Verification

On a disposable database loaded with the production schema:

1. `supabase/tests/admin_role_seed.sql` (synthetic accounts)
2. the migration
3. `supabase/tests/admin_role_security.sql` (rolls back)

It proves a normal account cannot become admin, edit or read other accounts,
forge rows, write app_metadata or read Hemonix results without being a
clinician, and that existing admins keep appointments, doctors, the service
catalogue and Hemonix.

## Not covered here

- `AdminCreateAccountWidget` gates account creation with a PIN hard-coded in the
  app (`123456`). Anyone with the app can read it. Replace with a server-side
  check (for example, admin-only Edge Function) in a follow-up.
- From the code, creating a patient account from the app appears to sign the app in as the new patient
  (Supabase `signUp` returns the patient's session). That is existing behaviour;
  the clinician has to sign in again afterwards.
