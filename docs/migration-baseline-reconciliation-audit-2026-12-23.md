# Supabase migration baseline reconciliation audit — 2026-12-25

Status: **read-only production evidence plus branch-only documentation update. No production SQL, migration repair, deployment, schema change, or merge was performed.**

- Supabase project ref: `fsoowongtavlsrwvzbze`
- Repository branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Branch head reviewed before this documentation update: `cc5cd8e7c9ea08aa51870e0595f6dafa604ae43a`
- Audit snapshot date: 2026-12-25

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

The current maintenance SQL remains a draft. The `private` schema exists but contains no maintenance tables. The draft's global default function EXECUTE revoke could affect future postgres-created functions across schemas; this remains a release blocker until its full scope and compatibility are reviewed.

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
