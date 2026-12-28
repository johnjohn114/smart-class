# Supabase migration baseline reconciliation audit — 2026-12-25

Status: **read-only production evidence plus branch-only documentation update. No production SQL, migration repair, deployment, schema change, or merge was performed.**

- Supabase project ref: `fsoowongtavlsrwvzbze`
- Repository branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Branch head rechecked for this documentation update: `617197cf7706a4c5f2fc952d859aec5748b4a59e`
- Original audit snapshot date: 2026-12-25
- Read-only follow-up check: 2026-12-28

## Executive finding

The active repository migration directory contains **12 SQL files**. The hosted Supabase migration history contains **4 recorded versions**. Therefore **8 active migration files are not recorded in hosted history**.

The old maintenance migration `20261117121103_maintenance_system_initial.sql` is already archived outside the active migration directory and is **not** included in the 12-file count.

**Do not run `supabase db push`, apply the active migration directory as a batch, or use `migration repair` until every unrecorded file has an evidence-backed disposition.** A matching object or partial overlap is not proof that a complete migration ran.

## 1. Hosted migration history

The latest read-only hosted-history audit returned these four applied versions:

| Version | Name | Repository file | Status |
| --- | --- | --- | --- |
| `20261201193143` | `fix_profile_growth_protection` | `20261201193143_fix_profile_growth_protection.sql` | Recorded |
| `20261202003649` | `growth_reward_admin_null_guard` | `20261202003649_growth_reward_admin_null_guard.sql` | Recorded |
| `20261215225411` | `visitor_account_self_read_policy` | `20261215225411_visitor_account_self_read_policy.sql` | Recorded |
| `20261219222100` | `activity_leaderboard_privacy_hardening` | `20261219222100_activity_leaderboard_privacy_hardening.sql` | Recorded |

These four versions are the only entries confirmed in hosted migration history by that audit.

## 2. Active repository inventory: 12 files

| Active migration file | Hosted history | Live evidence / disposition |
| --- | --- | --- |
| `202610310001_app_releases.sql` | Not recorded | Live `public.app_releases` columns, constraints and named policies strongly match this variant. Treat as an out-of-band/equivalent-application candidate. Complete grants, indexes and full-definition comparison before any history reconciliation. Do not replay. |
| `20261031_app_releases.sql` | Not recorded | Conflicting alternative design: expected `is_latest`, `is_app_release_admin()` and alternate policies were not found in the inspected live snapshot. Do not apply. Keep out of production execution pending application-reference review and archival disposition. |
| `202611160001_growth_function_authorization_hardening.sql` | Not recorded | Expected complete default-ACL effects are absent; selected functions may have been hardened separately. Reconcile function-by-function; do not mark this file applied. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | Not recorded | Expected global default-function ACL effects are absent, while schema-specific defaults remain. Do not mark applied. Review public and storage separately before designing any forward change. |
| `20261201193143_fix_profile_growth_protection.sql` | Recorded | Hosted history contains this version. |
| `20261202003649_growth_reward_admin_null_guard.sql` | Recorded | Hosted history contains this version. |
| `202612120001_visitor_account_disable_enable.sql` | Not recorded | Partial overlap only: `is_active` and `visitor_self_read_active` exist, but the expected consistency check, helper and restrictive gate policies are absent. Do not replay the original migration or repair history. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | Not recorded | Prerequisite helper is absent. All nine target SECURITY DEFINER RPCs exist, but none of the inspected definitions contains the expected active-account guard. Blocked pending a tested prerequisite and forward-only replacement plan. |
| `20261215225411_visitor_account_self_read_policy.sql` | Recorded | Hosted history contains this version. |
| `20261219222100_activity_leaderboard_privacy_hardening.sql` | Recorded | Hosted history contains this version. |
| `20261225120000_app_releases_acl_hardening.sql` | Not recorded | New forward-only ACL candidate in PR #74. Live anon/authenticated table ACLs were previously found broader than intended. This migration has not been applied to Production; complete isolated ACL/RLS/PostgREST compatibility review first. |
| `26.11.3_calendar_fields.sql` | Not recorded | Live calendar columns, named checks and partial index match the file. Strong out-of-band/equivalent-application candidate. Do not replay; complete full grants/dependencies comparison before deciding baseline/history treatment. |

## 3. Archived maintenance migration — excluded from active count

`supabase/archive/migrations/20261117121103_maintenance_system_initial.sql` is outside the active migration directory. It is an older six-table `private.maintenance_*` implementation with five public SECURITY INVOKER RPCs that directly access private tables. It is not the earlier four-table maintenance SQL described in historical review notes, and it is not equivalent to the current private-schema RPC draft.

The live `private` schema exists but has no maintenance tables. Do not restore this archived file to the active path or apply it to Production. Keep the archive decision separate from review of the newer draft.

## 4. Live-schema findings relevant to reconciliation

### App Releases

The inspected live `public.app_releases` shape contains:

`id, version_code, version_name, release_notes, apk_url, published, created_at, published_at, created_by`.

The primary key, positive version-code check, unique version code, `created_by` foreign key to `auth.users(id)`, and inspected policy names/logic match the first app-release migration variant. This is strong variant evidence, not proof of every index, grant, comment or dependency.

The live ACL audit found excessive table privileges for `anon` and `authenticated`. The PR's new ACL migration is a forward-only hardening candidate and remains unapplied. It intentionally leaves `service_role` unchanged pending a separate usage/dependency audit.

### Calendar fields

The live `public.announcements` table contains `event_date`, `event_end_date`, `event_date_source`, and non-null `event_date_confirmed` defaulting to false. The inspected named checks and partial calendar index match the calendar migration. Preserve the live objects; do not replay the file.

### Visitor-account guard

The inspected data snapshot contained 4 visitor-account rows, with 0 mismatches between `active` and `is_active`. This confirms current flag consistency for those rows only; it does not prove the missing consistency constraint or guard logic exists.

The expected `is_visitor_account_active()` helper and restrictive gate policies are absent. All 9 target SECURITY DEFINER RPCs exist, but 0/9 inspected definitions contain the expected helper guard. The dependent RPC migration must remain blocked until the prerequisite and function replacements are designed and tested.

### Default ACLs

For objects created by `postgres`, the inspected catalog showed schema-specific defaults in `public` and `storage`. Public function defaults still grant EXECUTE to `anon`, `authenticated`, and `service_role`; the expected global function-default revoke was absent. Do not infer that a global ACL migration ran, and do not change project-wide defaults without cross-schema compatibility review.

### Maintenance draft

The current maintenance SQL remains a draft and has not been applied to Production. The `private` schema existed but contained no maintenance tables at the read-only snapshot used for this audit.

The earlier draft's global default function EXECUTE revoke was removed in the current branch version. The current draft scopes default function EXECUTE revocation to objects created by `postgres` in the `private` schema only; it does not intentionally alter defaults for `public`, `storage`, or every schema. This reduces the cross-schema blast radius, but the exact default-ACL effect and interaction with private-schema RPC creation still require isolated PostgreSQL tests and a final security review before release.

## 5. Safe forward-only reconciliation plan

1. Freeze automatic migration application. Do not batch-run `supabase db push`.
2. Finish the app-release variant comparison across columns, constraints, indexes, policies, triggers, grants, comments and application references. Keep the new ACL hardening migration separate from historical baseline reconciliation.
3. Complete the calendar full-definition comparison. Decide its baseline/history disposition only after verifying all effects.
4. Trace the origin of visitor-account partial objects. Design a forward-only completion migration and test all nine SECURITY DEFINER RPCs for visitor, member and administrator behavior.
5. Build a function-by-function growth/default-ACL inventory including signature, owner, SECURITY DEFINER, volatility, fixed search_path and effective EXECUTE grants. Evaluate public and storage defaults separately.
6. Keep the archived six-table maintenance migration out of the active path. Review the newer draft against the four-table historical requirements without combining incompatible schemas or permission models.
7. Create only deliberate timestamped forward migrations from the verified live baseline.
8. Consider migration-history repair last, and only when the complete effects of a stable canonical file are proven to exist. Never use repair to conceal partial application.
9. Run isolated PostgreSQL, PostgREST/GoTrue, Deno and application compatibility tests against the exact final commit before any production approval.

## 6. Explicit non-actions and release decision

- No Production SQL was executed or modified in this documentation update.
- No migration history rows were inserted, deleted or repaired.
- No Supabase settings, grants, policies, functions or tables were changed.
- No Edge Functions were deployed.
- No GitHub Pages deployment occurred.
- PR #74 was not merged.

**Release decision: blocked pending reconciliation and compatibility review.** This document is an audit record, not a migration script or production authorization.


## 7. Supplemental read-only verification — 2026-12-25

A fresh read-only pass re-queried hosted migration history and live PostgreSQL catalogs after the PR #74 ACL-test strengthening. Hosted history still contains exactly the four versions listed above; the active migration directory still contains 12 files, including the same 8 unrecorded files.

### App Releases: exact live ACL state

The live table still has the expected nine columns, primary key, positive version_code check, unique version_code, created_by → auth.users(id) foreign key, and five named RLS policies matching the first migration variant.

However, both anon and authenticated currently have all seven table privileges on public.app_releases: SELECT, INSERT, UPDATE, DELETE, REFERENCES, TRIGGER, and TRUNCATE. Independent column-level grants are also present for both roles across all nine columns. This confirms that the forward-only ACL migration is not yet reflected in Production. service_role remains broad and intentionally outside this migration's scope.

### Growth authorization migration: partial effects only

The migration defines eight public functions. The fresh catalog comparison found:
- admin_delete_growth_reward(uuid) and admin_upsert_growth_reward(...) have the expected SECURITY DEFINER and empty search_path configuration.
- refresh_growth_level(uuid), complete_growth_task(text), award_growth_points(...), check_growth_achievements(uuid), and check_activity_badges(uuid) still have their older search_path=public definitions.
- _refresh_growth_level_internal(uuid) is absent.

This is a mixed/partial state, not proof that the complete migration ran. The global default-ACL catalog has no custom row for postgres; the expected global PUBLIC EXECUTE revoke is therefore not evidenced. Public and storage schema-specific default grants to API roles remain. Do not replay this migration as a whole; design a function-by-function forward-only plan after dependency and caller review.

### Default privileges and trigger hardening: expected defaults absent

The current postgres schema-specific defaults in both public and storage still grant table, sequence, and function privileges to anon, authenticated, and service_role. The expected public-schema opt-in defaults from the November migration are not present, and the global PUBLIC function-default revoke is not present. The migration is not evidenced as applied. Review trigger-function definitions and all dependent behavior separately before any replacement.

### Visitor-account disable/enable: current consistency is not migration completion

The current read-only count remains 4 visitor-account rows with 0 mismatches between active and is_active. The expected visitor_accounts_active_flags_match constraint is absent; is_visitor_account_active() is absent; and no visitor_active_account_gate restrictive policies are present. The visitor_self_read_active policy does exist and corresponds to the separately recorded 20261215225411 migration. Do not replay the original data-updating migration.

### Visitor SECURITY DEFINER RPC guard: prerequisite and guards absent

All nine target RPCs exist, but 0/9 definitions contain is_visitor_account_active(). Since the prerequisite helper is absent, the dependent migration remains blocked. Its dynamic source-text injection approach should not be replayed; use reviewed complete function replacements in a forward-only migration after isolated tests.

### Reconciliation classification

| Unrecorded file | Current classification | Safe next disposition |
| --- | --- | --- |
| 202610310001_app_releases.sql | Schema/policies strongly equivalent; ACL drift remains | Do not replay; finish full dependency and historical-origin evidence before any history decision |
| 20261031_app_releases.sql | Conflicting unused-looking variant | Search all app references, then archive from active migration path if confirmed unused |
| 202611160001_growth_function_authorization_hardening.sql | Partial function hardening; default ACL effects absent | Do not mark applied; prepare function-by-function forward-only fixes |
| 202611170001_default_privileges_and_trigger_hardening.sql | Expected defaults absent; trigger behavior needs separate review | Do not mark applied; design least-privilege scoped replacements |
| 202612120001_visitor_account_disable_enable.sql | Partial object overlap; flags currently consistent | Do not replay; design additive completion migration |
| 202612130001_visitor_secdef_rpc_active_guard.sql | Helper absent and 0/9 guards present | Block; create helper and reviewed function replacements as a tested sequence |
| 20261225120000_app_releases_acl_hardening.sql | Forward-only security fix not applied; live excessive grants confirmed | Keep as candidate; CI is not Production application evidence |
| 26.11.3_calendar_fields.sql | Columns/checks/index match | Do not replay; finish grant/dependency provenance before history disposition |

No SQL writes, migration-history changes, settings changes, deployments, or merges were performed during this supplemental audit.


## 8. Branch-side test-account isolation work — 2026-12-27

PR #74 now includes a separate test-account isolation draft and test page. This work is branch-only and does not change the eight-file Production migration reconciliation findings above. The test-account SQL is applied only to a disposable PostgreSQL database in CI; it is not an active Production migration and must not be added to `supabase/migrations/` until separately reviewed and authorized.

The branch test design uses a database-controlled single-account designation, a no-argument administrator designation RPC that resolves the confirmed active visitor account inside the database, isolated private test competitions/registrations/waitlist/attendance tables, and a listing RPC limited to administrators or the designated account during event maintenance. The direct test page is not linked from normal site navigation. The CI job runs the test-account SQL file against its own fresh PostgreSQL database after applying the base maintenance SQL draft in that disposable environment.

The latest CI result must be read from the exact PR head and is not inferred from prior successful runs. A passing CI run is still not Production migration/deployment evidence.


## 5. Read-only follow-up — 2026-12-28

The following Production checks were re-run using catalog/privilege reads only; no SQL writes were issued:

- Hosted migration history still contains the same four recorded versions listed above.
- `public.app_releases` still grants `anon` and `authenticated` broad table privileges, including SELECT/INSERT/UPDATE/DELETE; `anon` also has TRUNCATE according to effective privilege checks. The candidate forward migration remains unapplied.
- `public.increment_download_count(uuid)` remains a postgres-owned SECURITY DEFINER function whose body increments the published file counter without checking `auth.uid()`. Effective EXECUTE remains true for PUBLIC, anon, authenticated, and service_role.
- The branch's isolated test reproduces the anonymous counter mutation and tests a proposed authenticated-only remediation contract. This is test evidence, not a Production fix.

These findings remain release blockers. Do not run the candidate migration or any SQL repair until the exact migration plan, dependencies, backup/recovery path, and production approval are separately confirmed.
