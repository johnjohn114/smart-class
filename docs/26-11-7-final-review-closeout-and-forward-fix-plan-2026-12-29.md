# 26.11.7 — final review closeout and forward-fix plan (2026-12-29)

Status: **branch-only planning and documentation. No Production SQL, migration-history repair, Supabase settings change, Edge Function deployment, GitHub Pages deployment, or PR merge is authorized or performed by this document.**

- Repository: `johnjohn114/smart-class`
- Branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Supabase project ref: `fsoowongtavlsrwvzbze`
- Review basis: PR head `5f1ee3da716244fc79728f4f9a8f77c066187ee5`, plus read-only Production catalog checks and branch source review on 2026-12-29.
- Prior user-provided first-step SQL review: `啟動第一步檢查.txt`. Its four-table design is historical input; the current branch draft has evolved to a six-table private-schema design. Reconcile the requirements explicitly before freezing a formal migration.

## 1. Release decision

**Do not merge or deploy yet.** The six CI jobs on commit `5f1ee3da716244fc79728f4f9a8f77c066187ee5` passed, including Deno checks, isolated PostgreSQL RPC/RLS, App Releases ACL/PostgREST, GoTrue JWT/PostgREST, notification contracts, and browser preview. This proves only that exact branch commit passed those automated checks; it does not prove Production is fixed or ready.

Read-only Production findings remain:
- `public.app_releases` has excessive anon/authenticated table privileges; the candidate ACL migration is not applied.
- `public.increment_download_count(uuid)` remains executable by PUBLIC/anon/authenticated/service_role and its live body lacks an `auth.uid()` identity check.
- Hosted migration history has four recorded versions while the active repository directory has twelve migration files; eight require individual reconciliation.
- Maintenance feature gates are not complete across all seven product areas; the maintenance SQL remains a draft.
- Growth RPC authorization and internal-helper caller dependencies still require per-function reconciliation.

## 2. Eight unrecorded migration dispositions

The latest canonical inventory identifies these eight active files as absent from hosted migration history. “Unrecorded” is not proof that a migration never ran; inspect live objects, grants, policies, indexes, function definitions, and historical evidence before any disposition.

| Migration file | Current evidence / risk | Required safe disposition |
|---|---|---|
| `202610310001_app_releases.sql` | Live schema/policies strongly match this variant, but ACL drift remains. | Do not replay. Compare every column, constraint, index, policy, grant, owner and dependent call site. Preserve the live object; decide history treatment only after evidence is complete. |
| `20261031_app_releases.sql` | Conflicting alternative App Releases variant; not found in inspected live snapshot. | Search all application and migration references. If confirmed unused, remove from active migration path or archive in a separate reviewed branch change; never apply alongside the other variant. |
| `202611160001_growth_function_authorization_hardening.sql` | Partial function hardening; its global default-function privilege changes are not evidenced as applied. Some grants conflict with later profile-protection migration expectations. | Do not replay whole file. Derive a per-function forward-only patch from current live definitions, explicit ACLs and caller graph. Exclude global default-privilege statements. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | Expected global default ACL effects are absent; trigger changes need separate verification. | Do not mark applied or replay. Audit public/storage defaults and trigger bodies separately; prepare narrowly scoped fixes only where required. |
| `202612120001_visitor_account_disable_enable.sql` | Partial object overlap; visitor status fields exist and were reported consistent, but full migration effects are not proven. | Compare each table, column, constraint, index, policy, function and trigger. Design an additive forward completion for missing behavior; do not replay. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | Required `public.is_visitor_account_active()` helper is absent; 0/9 target RPC bodies contain the guard. | Block. First define the authoritative active-account rule, add and test the helper, then use reviewed complete function replacements and test every affected RPC in isolation. |
| `20261225120000_app_releases_acl_hardening.sql` | New forward-only candidate; Production excessive grants remain. | Keep as candidate. Inventory all read/write call sites and test anon, authenticated member, admin, service_role and PostgREST behavior before considering application. |
| `26.11.3_calendar_fields.sql` | Live columns/checks/index appear to match; filename is nonstandard and provenance is incomplete. | Verify exact definitions, constraints, partial-index predicate, grants and application dependencies. Do not replay; decide whether to retain/normalize only after provenance is documented. |

The four hosted-history records remain:
- `20261201193143_fix_profile_growth_protection`
- `20261202003649_growth_reward_admin_null_guard`
- `20261215225411_visitor_account_self_read_policy`
- `20261219222100_activity_leaderboard_privacy_hardening`

No `supabase db push`, batch migration replay, `migration repair`, or history mutation is permitted as a shortcut.

## 3. Independent forward-fix workstreams

### A. App Releases ACL
1. Inventory all browser, Edge Function and admin call sites for `app_releases`.
2. Specify the minimum operations per role and distinguish row-level policy from table-level grants.
3. Preserve required published-release reads; deny anonymous writes and TRUNCATE.
4. Test effective table and column privileges plus RLS using anon, ordinary authenticated member, admin and service_role.
5. Confirm PostgREST/JWT integration and existing version-management flows before preparing a formal migration.

### B. Download counter RPC
1. Obtain the exact current Production function definition and its dependent table/column definitions through read-only export.
2. Define the intended caller contract: whether downloads are public or authenticated, whether arbitrary file IDs are allowed, and whether only published files may increment.
3. Replace the function body with explicit identity/resource checks and schema-qualified references; set a safe search_path.
4. Reconcile EXECUTE grants separately from the function body. Do not simply grant authenticated while leaving arbitrary-ID mutation possible.
5. Test anon, unauthenticated JWT, ordinary member, designated test visitor, disabled visitor, admin and service_role as applicable; verify denied calls leave counters unchanged and valid calls are idempotent/appropriately bounded.

### C. Growth RPC ACL and behavior
1. Resolve final ACL expectations after applying the recorded `20261201193143` migration in sequence.
2. Treat `award_growth_points` as internal-only until its complete trigger/function/backend caller graph is verified; do not revoke service_role blindly.
3. Obtain authoritative current definitions for `record_growth_activity()`, `redeem_growth_reward(uuid)`, `use_growth_coupon(uuid)`, and `admin_adjust_growth_points(uuid, integer, text)` before writing behavior tests.
4. Verify each routine's owner, SECURITY DEFINER flag, search_path, EXECUTE ACL, referenced objects and caller graph.
5. Test actual behavior, not only fixture ACLs: self vs another user, NULL identity, anon, ordinary member, designated/disabled visitor, admin and service_role; verify points, coupons, notifications and audit side effects.

### D. Maintenance feature gates and SQL design
1. Reconcile the earlier four-table requirements in `啟動第一步檢查.txt` with the current six-table design; document why each table exists and whether private notes/idempotency/audit are required.
2. Preserve least privilege: no direct client table access; private schema remains unexposed; no broad global default-privilege changes.
3. Review audit-log immutability including UPDATE, DELETE and TRUNCATE, while documenting owner/superuser bypass limits.
4. Complete server-side administrator revalidation; never trust a client-supplied administrator ID.
5. Define atomic state transitions, overlapping schedules, global-vs-local precedence, optimistic version conflicts, idempotency, and safe recovery.
6. Map every write entrypoint in all seven scopes to a real feature gate. A maintenance dashboard alone is not a feature gate.
7. Test the full draft and all entrypoint guards against a disposable PostgreSQL database and GoTrue/PostgREST; no Production records.

## 4. Recommended execution order (branch-only until separately approved)

1. Freeze the current PR head and preserve the six passing CI results as historical evidence.
2. Complete migration-by-migration evidence sheets for the eight unrecorded files; do not modify hosted history.
3. Complete App Releases call-site/role matrix and isolated compatibility tests.
4. Build the download-counter forward-fix from the authoritative live definition and isolated behavior tests.
5. Resolve Growth ACL sequencing and missing live definitions; update behavior tests from authoritative source.
6. Reconcile four-table requirements with the six-table maintenance design and complete all seven feature gates.
7. Run all CI on the exact final code head; document any documentation-only commit separately if workflow filters do not trigger CI.
8. Only after review is complete, present a separate release proposal. PR merge, Production SQL/migration, Supabase settings, Edge Function deployment and GitHub Pages deployment each require explicit user authorization.

## 5. Acceptance criteria before merge review

- [ ] Eight migration files each have evidence, classification, and a safe disposition.
- [ ] No conflicting App Releases migration remains eligible for accidental replay.
- [ ] App Releases role/operation matrix is approved by tests and all required flows pass.
- [ ] Download counter has a reviewed body-level authorization/resource guard and negative tests prove no mutation on denial.
- [ ] Growth function ACLs agree with sequential migration history and actual caller dependencies.
- [ ] Four unresolved Growth RPCs have authoritative definitions and business-behavior tests.
- [ ] Visitor active-account helper exists in the candidate before any dependent guard migration; all affected RPCs reject disabled accounts as intended.
- [ ] Maintenance SQL design is reconciled with requirements; all seven scopes have real server-side write gates.
- [ ] Disposable database + JWT/PostgREST integration tests pass on the exact final code head.
- [ ] Release checklist includes backup/recovery, preflight, post-deploy verification and rollback/forward-fix plan.
- [ ] PR description and CI status refer to the exact current head.

## 6. Explicit non-actions and approval boundary

- No Production SQL/DDL/DML was executed as part of this planning document.
- No hosted migration history was repaired or modified.
- No Supabase settings, secrets, policies, grants or Edge Functions were changed.
- No GitHub Pages deployment occurred.
- PR #74 remains open and unmerged.
- This document does not authorize any Production operation or merge.
