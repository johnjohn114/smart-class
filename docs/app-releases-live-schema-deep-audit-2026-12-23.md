# App releases live-schema deep audit — 2026-12-23

Status: **read-only production inspection. No grants, policies, schema objects, data, or migration history were changed.**

Repository branch: `feature/maintenance-backend-hardening-20261220`  
Audited repository HEAD at start: `2416ff69b5d94331fddc6122174c9a8b50296cd7`  
Supabase project ref: `fsoowongtavlsrwvzbze`

## 1. Application references

The current branch uses the first app-release schema variant:

- `app-release-center.js` reads only published releases via `GET /rest/v1/app_releases`; it uses the anon key and no bearer token.
- `admin-app-releases.js` reads the table and performs authenticated REST `POST`, `PATCH`, and `DELETE` requests with the user's access token.
- The admin write payload includes `created_by` from `localStorage.admin_user_id`. The live INSERT policy requires an authenticated admin and requires `created_by` to be NULL or equal to `auth.uid()`. This is enforced by RLS, but the browser-supplied ID is not an authoritative identity source. Prefer deriving attribution from `auth.uid()` in the database or trusted server layer, and do not trust localStorage for audit attribution.

## 2. Schema variant

The live table shape matches `202610310001_app_releases.sql`:

`id, version_code, version_name, release_notes, apk_url, published, created_at, published_at, created_by`.

The inspected live constraints include:
- primary key on `id`
- unique constraint on `version_code`
- positive `version_code` check
- `created_by` foreign key to `auth.users(id)`

The live indexes observed are the primary-key index and unique version-code index. The alternative `20261031_app_releases.sql` expects `is_latest`, a different helper function, and a different policy design; those expected objects were not present in the inspected live snapshot. Application source also does not reference `is_latest`.

Conclusion: `202610310001_app_releases.sql` is the correct historical schema variant for current application code, subject to a full comparison of all constraints, triggers, comments and dependent objects before any history reconciliation.

## 3. Live RLS policy behavior

RLS is enabled on `public.app_releases` (not FORCE RLS). The five live policies are:

- anon/authenticated may SELECT rows where `published = true`
- authenticated admins may SELECT all rows
- authenticated admins may INSERT, with `created_by IS NULL OR created_by = auth.uid()`
- authenticated admins may UPDATE
- authenticated admins may DELETE

This matches the intended application read/write flow at the policy layer. Non-admin authenticated users and anonymous users do not have matching write policies.

## 4. Critical privilege mismatch

The live table-level ACLs are materially broader than the grants in the selected migration file:

- `anon` currently has SELECT, INSERT, UPDATE, DELETE, REFERENCES, TRIGGER, and TRUNCATE.
- `authenticated` currently has the same broad set.
- `service_role` currently has the same broad set.
- The table owner is `postgres`.

The selected migration file grants only SELECT to anon/authenticated and INSERT/UPDATE/DELETE to authenticated; it does not revoke pre-existing broader grants. Therefore the file alone does not establish the narrower effective ACL currently expected by least-privilege review.

Important: RLS policies restrict row-level SELECT/INSERT/UPDATE/DELETE operations, but RLS does not govern TRUNCATE, REFERENCES, TRIGGER, or table-level privilege grants. PostgREST's ordinary table endpoint does not expose a TRUNCATE verb, so this finding is not proof that an unauthenticated HTTP DELETE request can truncate the table. It is nevertheless an unnecessary and unsafe database privilege grant, particularly if a future callable function or other SQL path can exercise it.

**Do not resolve this by blindly replaying the historical migration.** A separate forward-only ACL hardening change should explicitly revoke unnecessary privileges from anon/authenticated and grant only the exact required privileges. Validate function dependencies and intended service_role usage before changing its grants.

## 5. Recommended forward-only repair

1. Preserve the live table and data; do not drop/recreate it.
2. Confirm no trigger, function, view, or operational process requires the excessive anon/authenticated table privileges.
3. Add a new timestamped forward migration that:
   - revokes all unnecessary table privileges from `anon` and `authenticated`;
   - grants SELECT to anon/authenticated for the public release-center read path;
   - grants INSERT/UPDATE/DELETE only to authenticated for the admin REST flow;
   - explicitly addresses REFERENCES, TRIGGER, and TRUNCATE (none should be granted to client roles without a documented need);
   - reviews service_role separately and preserves only documented server-side needs.
4. Keep the existing RLS policies and verify public reads, admin writes, and non-admin denials through PostgREST integration tests.
5. Test the migration in isolated PostgreSQL first and compare effective grants before/after.
6. Only after review, add the new migration to the active path. Do not mark the old migration applied through history repair until the complete old file's effects are verified.

## 6. Release decision

**App-release schema variant identified; effective ACL baseline still needs repair.** No production change is authorized or performed by this audit.
