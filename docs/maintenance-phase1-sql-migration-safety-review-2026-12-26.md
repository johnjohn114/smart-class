# Maintenance Phase 1 SQL and migration safety review — 2026-12-26

Status: **branch-only SQL draft revision and read-only Production audit. No Production SQL, migration repair, Supabase settings change, Edge Function deployment, GitHub Pages deployment, or PR merge was performed.**

- Repository: `johnjohn114/smart-class`
- Branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Supabase project ref: `fsoowongtavlsrwvzbze`
- Reviewed branch head before this revision: `213b95fe2dd103773c9f9833f925400fddb138cf`

## 1. Decision: remove the global default-function ACL statement

The maintenance SQL draft previously contained:

```sql
ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;
```

This changes the default EXECUTE baseline for future functions created by `postgres` across schemas, not just the maintenance system. It is broader than this maintenance-specific draft should own.

A fresh read-only catalog query on 2026-12-26 found:
- `postgres` has schema-specific default ACLs in `public` and `storage` for functions, tables and sequences.
- Those schema-specific function defaults grant EXECUTE to `anon`, `authenticated` and `service_role`.
- No global custom default-ACL row for `postgres` was present in `pg_default_acl`.
- `supabase_admin` has separate schema-specific defaults in `extensions`, `graphql`, `graphql_public`, `public` and `realtime`; these are not changed by the maintenance draft.
- The existing `private` schema is owned by `postgres` and contains no relations.

The global statement is not needed for the maintenance objects:
- Future tables and functions in `private` have schema-scoped default privilege revocations.
- Trigger helper functions are explicitly revoked from client roles.
- Public RPC wrappers have explicit per-function REVOKE/GRANT statements.
- The private SECURITY DEFINER implementations have explicit per-function ACLs.

**Branch change made:** the global `ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS` statement was removed from the maintenance SQL draft. The private-schema-scoped default ACL statements and explicit function ACLs remain.

## 2. Migration baseline: still blocked

Fresh read-only query returned exactly four hosted migration-history versions:

| Version | Name |
|---|---|
| `20261201193143` | `fix_profile_growth_protection` |
| `20261202003649` | `growth_reward_admin_null_guard` |
| `20261215225411` | `visitor_account_self_read_policy` |
| `20261219222100` | `activity_leaderboard_privacy_hardening` |

The active branch migration directory still contains 12 files; 8 are not recorded in hosted history. Their classification and stop conditions remain as documented in [the canonical migration inventory](./canonical-migration-inventory-and-forward-plan-2026-12-23.md).

Therefore:
- Do not create or apply a timestamped maintenance migration yet.
- Do not run `supabase db push`.
- Do not run `migration repair`.
- Do not replay any of the eight unrecorded migrations as a batch.
- The maintenance SQL remains a non-production draft, not a migration.

## 3. Current SQL draft review

The current draft remains a six-table private-schema design:
- `maintenance_scopes`
- `maintenance_events`
- `maintenance_event_private_notes`
- `maintenance_event_scopes`
- `maintenance_audit_logs`
- `maintenance_idempotency`

It includes:
- Seven canonical scope codes.
- Public status read through an invoker wrapper.
- Admin event list/create/update/action through public invoker wrappers and private SECURITY DEFINER implementations.
- Admin identity checks using `auth.uid()` and `public.is_admin()`.
- Empty `search_path` on reviewed functions.
- Server-time schedule checks and transaction advisory locking.
- Global/local overlap checks, including `site_core` conflict semantics.
- Optimistic version checks and actor-scoped idempotency.
- Separate private notes and append-only audit guards, including TRUNCATE protection.

These are static source observations, not proof of a successful live migration.

## 4. Required isolated validation

The branch CI workflow applies the exact draft to disposable PostgreSQL 17 databases and runs:
- Maintenance RPC/RLS tests.
- GoTrue-issued JWT + PostgREST integration tests.
- Default ACL probes for future private tables and functions.
- Audit immutability and idempotency tests.
- Global and local scope conflict tests.
- Pagination and lifecycle tests.

The Python draft contract test was updated to require private-schema-scoped default ACLs and explicitly reject a global postgres default-function ACL change.

A green CI run on the resulting commit is still required. CI does not authorize Production application.

## 5. Remaining blockers before a timestamped migration

1. Complete reconciliation of all eight unrecorded active migrations.
2. Confirm the exact maintenance schema and API contract against the earlier four-table requirements and the current six-table design.
3. Review the full set of feature write entrypoints and add actual feature gates; this draft currently manages maintenance events but does not yet gate all seven product areas.
4. Complete RLS/JWT/PostgREST integration tests on the exact final draft.
5. Resolve download delivery separately: public GitHub/APK URLs cannot be blocked merely by hiding a button or adding an R2 Edge Function check.
6. Review service_role dependencies separately; this revision does not change service_role grants or project-wide defaults.

## 6. Explicit non-actions

- No Production SQL/DDL/DML was executed.
- No migration history was modified or repaired.
- No Supabase setting or secret was changed.
- No Edge Function was deployed.
- No GitHub Pages deployment occurred.
- PR #74 was not merged.

**Release status: blocked pending migration reconciliation and full feature-gate implementation.**


## 7. CI finding and correction — 2026-12-26

The first CI run after removing the global default ACL change failed only in the second isolated PostgreSQL fixture. The first isolated RPC/RLS fixture, GoTrue/PostgREST integration, Deno checks, and App Releases integration passed.

Failure:
`FAIL: a future private function inherits client EXECUTE privileges`

Root cause: PostgreSQL grants EXECUTE on newly-created functions to `PUBLIC` by default. A schema-specific `ALTER DEFAULT PRIVILEGES ... REVOKE EXECUTE ... IN SCHEMA private` cannot subtract a privilege granted by the global built-in default. The previous test incorrectly assumed it could.

Correction made branch-only:
- Clarified the SQL draft comments: schema-scoped default revokes do not cancel the built-in global PUBLIC EXECUTE default.
- Kept the schema-scoped default ACL statement for explicit role defaults.
- Changed the isolated SQL test to prove the default PUBLIC EXECUTE is present, then explicitly revoke it and verify that anon/authenticated no longer have EXECUTE.
- Strengthened the Python contract test so every `CREATE FUNCTION private.*` definition in the draft must have a matching explicit `REVOKE ALL ON FUNCTION private.*`.
- No global default privileges were restored.

A new CI run is required to validate these changes. This remains a disposable test-only finding; no Production change was made.
