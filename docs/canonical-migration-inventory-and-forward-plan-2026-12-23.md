# Canonical migration inventory and forward plan — 2026-12-25

Status: **branch-only planning document. It does not authorize Production migration execution, migration-history repair, Supabase settings changes, deployment or PR merge.**

- Supabase project ref: `fsoowongtavlsrwvzbze`
- Repository branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Branch head reviewed before this documentation update: `cc5cd8e7c9ea08aa51870e0595f6dafa604ae43a`
- Related evidence: [Migration baseline reconciliation audit](./migration-baseline-reconciliation-audit-2026-12-25.md)

## 1. Canonical baseline snapshot

The audited hosted Supabase migration history contains **4 recorded versions**. The active repository migration directory contains **12 SQL files**, of which **8 are not recorded** in hosted history.

The archived maintenance migration under `supabase/archive/migrations/` is not part of the active 12-file inventory.

The four hosted-history records are:

| Version | Name | Status |
| --- | --- | --- |
| `20261201193143` | `fix_profile_growth_protection` | Recorded |
| `20261202003649` | `growth_reward_admin_null_guard` | Recorded |
| `20261215225411` | `visitor_account_self_read_policy` | Recorded |
| `20261219222100` | `activity_leaderboard_privacy_hardening` | Recorded |

Do not infer that another migration ran merely because its file exists or some of its objects are present in the live schema.

## 2. Active repository migration inventory

| File | Recorded in hosted history? | Current disposition |
| --- | --- | --- |
| `202610310001_app_releases.sql` | No | Live schema strongly matches this variant. Verify every grant, index and dependency before any history disposition; never replay blindly. |
| `20261031_app_releases.sql` | No | Conflicting alternative variant not found in the inspected live snapshot. Do not apply; keep blocked pending application-reference review and archival decision. |
| `202611160001_growth_function_authorization_hardening.sql` | No | Expected complete ACL effects absent. Reconcile per function and effective grant; do not mark applied. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | No | Expected global default-ACL effects absent. Review public and storage defaults independently; do not mark applied. |
| `20261201193143_fix_profile_growth_protection.sql` | Yes | Confirmed hosted-history record. |
| `20261202003649_growth_reward_admin_null_guard.sql` | Yes | Confirmed hosted-history record. |
| `202612120001_visitor_account_disable_enable.sql` | No | Partial overlap only. Trace existing objects and design a forward-only completion; do not replay the original migration. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | No | Prerequisite helper absent; all nine target RPCs lack the expected guard. Blocked until prerequisite and replacements are tested. |
| `20261215225411_visitor_account_self_read_policy.sql` | Yes | Confirmed hosted-history record. |
| `20261219222100_activity_leaderboard_privacy_hardening.sql` | Yes | Confirmed hosted-history record. |
| `20261225120000_app_releases_acl_hardening.sql` | No | New forward-only ACL hardening candidate in PR #74. Not applied to Production; complete isolated compatibility review first. |
| `26.11.3_calendar_fields.sql` | No | Live columns, checks and partial index match. Verify the full definition before baseline/history disposition; do not replay. |

## 3. Archived maintenance migration

`supabase/archive/migrations/20261117121103_maintenance_system_initial.sql` is archived outside the active migration path and is excluded from the 12-file count.

It is an older six-table private-schema implementation with five public SECURITY INVOKER RPCs that directly access private tables. It is distinct from:
- The historical four-table maintenance SQL described in earlier review notes.
- The current `maintenance-private-schema-rpc-draft-v0.1.sql`, which uses private SECURITY DEFINER implementations behind public SECURITY INVOKER wrappers.

These designs are not interchangeable. Do not restore or apply the archived migration, and do not combine it with the newer draft.

## 4. Reconciliation decisions and blockers

### App Releases

The live table's inspected columns, constraints and named policies strongly match `202610310001_app_releases.sql`. The alternative `20261031_app_releases.sql` design was not found in the inspected live snapshot.

The live ACL audit found excessive table privileges for `anon` and `authenticated`. The new `20261225120000_app_releases_acl_hardening.sql` migration is a forward-only candidate, not an already-applied baseline. Validate browser publishing, RLS, JWT/PostgREST and isolated ACL tests before production consideration. `service_role` grants remain unchanged until separately audited.

### Calendar

The calendar fields, named checks and partial index are present in live schema and match the inspected migration. Do not execute the old file again. Complete comparison of grants, dependencies and all SQL effects before deciding how to represent this out-of-band/equivalent state.

### Visitor accounts

The last inspected snapshot had 4 rows and 0 `active`/`is_active` mismatches. However, the expected consistency constraint, helper and restrictive gate policies were absent. All nine target SECURITY DEFINER RPCs existed, but none had the expected active-account guard. This is partial overlap, not a completed migration.

### Growth and default ACLs

The expected complete effects of the two November authorization/default-privilege migrations were not present. Public and storage defaults must be audited independently. In particular, do not apply a global default EXECUTE revoke without reviewing its effect on unrelated schemas and future functions.

### Maintenance system

The private schema exists but has no maintenance tables. The current maintenance SQL remains a draft. Its global default-function ACL change is a release blocker until the cross-schema effect and compatibility plan are resolved.

## 5. Required forward-only work sequence

1. Keep migration batch execution frozen.
2. Finish App Releases full-object comparison and browser/API compatibility review; keep the ACL hardening change as a separate forward-only migration.
3. Finish Calendar full-definition comparison and decide its baseline treatment without replaying the old SQL.
4. Trace the source of visitor-account partial objects; implement and test a forward-only completion plan, including all nine SECURITY DEFINER RPCs.
5. Inventory every relevant growth function's signature, owner, SECURITY DEFINER setting, volatility, fixed search_path and effective EXECUTE grants.
6. Review public and storage default privileges separately; replace broad historical assumptions with a least-privilege plan based on live state.
7. Compare maintenance requirements with the current draft, including whole-site/seven-scope consistency, overlapping schedule handling, server-side administrator revalidation, audit protections, idempotency and private-data non-leakage.
8. Create only new timestamped migrations representing deliberate changes from the verified live baseline.
9. Repair migration history only after proving every effect of a stable canonical migration already exists. Do not use history repair to hide partial application.
10. Run isolated PostgreSQL, PostgREST/GoTrue, Deno and application tests against the exact final commit. CI must be green for that same SHA before production approval.

## 6. Stop conditions

Stop for review if:
- Any live object differs from the audited snapshot.
- Partial effects cannot be attributed confidently.
- A migration drops or recreates existing objects without a dependency-aware plan.
- A global ACL change may affect unrelated public or storage APIs.
- A private-schema object becomes reachable through PostgREST.
- CI is queued, failing, stale or tests a different SHA.
- A step requires Production SQL, migration-history repair, Supabase settings changes, Edge Function deployment, GitHub Pages deployment or merge without separate explicit approval.

## 7. Release boundary

This inventory is not a migration script. It does not authorize `supabase db push`, SQL Editor execution, `migration repair`, Production settings changes, Edge Function deployment, GitHub Pages deployment or PR merge. Each Production action requires separate explicit approval after its exact plan and validation results are reviewed.


## 8. Supplemental evidence from the 2026-12-25 read-only catalog pass

The hosted history was queried again and still contains only the four recorded versions listed in section 1. The active migration directory remains 12 files with 8 unrecorded.

- App Releases: live table columns, constraints, indexes and five RLS policies strongly match the first variant, but anon and authenticated retain all seven table privileges plus independent column grants. The new ACL migration is not reflected in Production. service_role remains intentionally unchanged.
- Growth authorization: two admin reward functions show empty search_path hardening, while refresh_growth_level, complete_growth_task, award_growth_points, check_growth_achievements and check_activity_badges retain search_path=public; _refresh_growth_level_internal is absent. Global postgres default ACL row is absent, while schema-specific public/storage grants remain. This is partial state, not a complete migration.
- Default privileges: public and storage schema-specific defaults still grant table, sequence and function privileges to anon, authenticated and service_role. Expected public opt-in defaults and global PUBLIC EXECUTE revoke are not evidenced.
- Visitor accounts: 4 rows currently have 0 active/is_active mismatches, but the matching CHECK constraint, helper function and restrictive gate policies are absent. The separate visitor self-read policy is present and recorded in hosted history.
- Visitor SECURITY DEFINER guards: all nine target RPCs exist, but 0/9 definitions contain the active-account helper guard; the prerequisite helper is absent. Do not replay the historical dynamic text-injection migration. Plan complete function replacements and tests instead.

These observations strengthen the classification in section 2: two files are recorded; two are strong schema-equivalence candidates requiring provenance/full-effects evidence; several are partial or absent and require forward-only replacement; one is a conflicting alternative; and the new App Releases ACL migration is a forward-only security candidate not yet applied. No production writes or history repair occurred.
