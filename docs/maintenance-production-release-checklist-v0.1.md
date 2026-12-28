# Maintenance production release checklist v0.1

Status: **planning checklist only — NOT authorization to deploy or apply SQL**.

This checklist records the controlled release sequence for the maintenance backend. The SQL file `supabase/sql/maintenance-private-schema-rpc-draft-v0.1.sql` remains a draft; it is not a production migration and must not be run against the hosted project until a separate release approval is given.

## 1. Freeze and verify the release candidate

- [ ] Record the exact branch, commit SHA, and CI run URL.
- [ ] Confirm all required CI jobs pass for that exact SHA (not merely the branch's latest unrelated successful run).
- [ ] Review the final diff for the SQL draft, Edge Functions, `supabase/config.toml`, tests, and release notes.
- [ ] Confirm the isolated PostgreSQL and GoTrue/PostgREST integration suites pass against the same SQL draft.
- [ ] Do not proceed on a failing, queued, or stale CI result.

## 2. Production preflight — read-only checks first

- [ ] Confirm the target Supabase project and environment.
- [ ] Take/verify a recoverable database backup or snapshot using the project's available backup process.
- [ ] Record the current production schema, object owners, grants, RLS policies, and existing RPC signatures before any change.
- [ ] Preserve the existing `private.activity_public_leaderboard_rows()` function and its reviewed security properties.
- [ ] Confirm `private` is NOT listed in Supabase Dashboard → Data API / API Settings → Exposed schemas. Keep it excluded.
- [ ] Confirm client roles have no `CREATE` privilege on `private`.
- [ ] Review the maintenance draft's schema-scoped default privileges only. The current draft changes defaults for functions created by `postgres` in `private`; it does **not** issue a global default-privilege revoke and does not change defaults in `public` or `storage`. Existing `public`/`storage` defaults must be reviewed as a separate task before any broader privilege change.
- [ ] Stop if the live project differs from the reviewed baseline or any precondition is uncertain.

## 3. Migration baseline blockers — current read-only snapshot

- [ ] Reconcile the repository migration directory with the hosted project's migration history before creating or applying another migration.
- Snapshot rechecked 2026-12-28 (read-only): Supabase still reports four applied versions: `20261201193143`, `20261202003649`, `20261215225411`, and `20261219222100`.
- The feature branch inventory contains 12 active migration files. In particular, the older maintenance migration is archived outside the active directory and is absent from hosted history.
- That existing maintenance migration uses a different implementation model (public SECURITY INVOKER RPCs operating with direct private-table grants) from the current draft (public SECURITY INVOKER wrappers calling private SECURITY DEFINER implementations). Do not apply both or assume the older file represents the current reviewed design.
- The repository also contains two conflicting `app_releases` migration files (`202610310001_app_releases.sql` and `20261031_app_releases.sql`) with different table definitions, plus a legacy nonstandard `26.11.3_calendar_fields.sql` filename. These must be reconciled against the live schema and intended baseline.
- The historical readiness report dated 2026-11-08 predates later migrations and must not be treated as a current migration-history snapshot.
- [ ] Establish and document a safe baseline/repair plan, including which repository migrations are already represented by live schema state, before creating a new formal maintenance migration.

## 4. Convert the reviewed draft into a formal migration

- [ ] Do not rename or copy the draft into `supabase/migrations/` until its SQL and rollback/forward-repair plan are approved.
- [ ] Create a uniquely timestamped migration only after the exact SQL content is frozen and reviewed.
- [ ] Ensure the migration is rerunnable only where explicitly designed; do not add broad destructive cleanup to make it appear rerunnable.
- [ ] Verify dependency ordering, function signatures, ownership, RLS, grants, default privileges, indexes, triggers, and existing-object preservation.
- [ ] Apply the migration to a disposable database first, then run the full SQL/RPC/RLS regression suite.
- [ ] Capture the migration checksum and exact commit SHA used for the test.
- [ ] Obtain explicit production approval before applying it to the hosted database.

## 5. Edge Function deployment plan

Deploy only after the database migration is applied and verified. The five maintenance functions are:

| Function | Method | Gateway JWT setting | Application auth |
| --- | --- | --- | --- |
| `maintenance-status` | GET | `verify_jwt = false` | Optional token; invalid token never grants admin access |
| `maintenance-admin-list` | GET | `verify_jwt = true` | Required valid user token |
| `maintenance-event-create` | POST | `verify_jwt = true` | Required valid user token |
| `maintenance-event-update` | POST | `verify_jwt = true` | Required valid user token |
| `maintenance-event-action` | POST | `verify_jwt = true` | Required valid user token |

- [ ] Confirm the deployed function source is from the same approved commit as the migration.
- [ ] Confirm platform-provided `SUPABASE_URL` and publishable/anon key configuration is available to the functions.
- [ ] Set `MAINTENANCE_ALLOWED_ORIGINS` only if the default GitHub Pages origin is not the intended production origin; use an exact comma-separated allowlist.
- [ ] Never put a `service_role` key in browser code, client-visible configuration, or function responses.
- [ ] Verify `supabase/config.toml` settings match the table above.
- [ ] Deploy one function at a time or in a controlled batch, recording each result and deployed version.
- [ ] Do not expose the `private` schema through PostgREST as part of deployment.

## 6. Post-deployment smoke tests

- [ ] Public status endpoint returns only public maintenance information.
- [ ] Anonymous requests to admin list/create/update/action are rejected.
- [ ] A normal signed-in member cannot perform administrator actions.
- [ ] An administrator can list and perform only permitted actions.
- [ ] Invalid, expired, and tampered tokens are rejected; optional invalid tokens do not gain privileges.
- [ ] Private tables and private helper functions are not reachable through the public REST schema.
- [ ] Verify idempotency replay, reused-key conflict, stale-version conflict, schedule conflict, and actor identity checks.
- [ ] Verify private notes and audit details do not leak in public responses.
- [ ] Check function logs and database logs for unexpected errors or permission denials.
- [ ] Re-run read-only grants/ownership/RLS checks after rollout and compare with the preflight baseline.

## 7. Rollback and incident handling

- [ ] Prefer disabling or reverting the Edge Function release if the application layer is faulty and the database remains compatible.
- [ ] Do not blindly drop maintenance tables, schemas, or existing functions as a rollback.
- [ ] Database rollback must use a separately reviewed, dependency-aware plan; prefer a forward-fix when data may already have been written.
- [ ] Preserve audit records and evidence needed to understand any failed operation.
- [ ] Record the incident, exact commit, migration identifier, affected function versions, and recovery action.

## Release boundary

Passing CI proves the tested commit passed its automated checks; it does not authorize production changes and does not verify hosted Dashboard settings. Production SQL, Supabase settings, Edge Function deployment, and branch merge each require their own explicit approval.
