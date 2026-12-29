# Growth RPC reconciliation review — 2026-12-28

## Scope

Read-only source review for PR #74. This document does not apply migrations, alter Production, or certify Production as fixed.

Reviewed:
- `supabase/migrations/202611160001_growth_function_authorization_hardening.sql`
- `app.js` and `admin.js` RPC call sites
- `supabase/sql/rpc-execute-acl-hardening-draft-v0.1.sql`
- `supabase/tests/sql/rpc-execute-acl-hardening.test.sql`
- Previously captured read-only Production catalog findings recorded in PR #74.

## Function-by-function review

| Function | Candidate body / ACL behavior | Current review result | Required follow-up |
|---|---|---|---|
| `admin_delete_growth_reward(uuid)` | Checks authenticated caller and admin profile role; empty search_path; authenticated EXECUTE | Body-level admin check is present in candidate | Compare full live definition and dependencies before forward patch |
| `admin_upsert_growth_reward(...)` | Checks authenticated caller and admin profile role; empty search_path; authenticated EXECUTE | Body-level admin check is present in candidate | Compare full live definition and dependencies before forward patch |
| `refresh_growth_level(uuid)` | Allows self or admin; rejects NULL identity; empty search_path | Candidate has explicit identity/ownership check | Confirm frontend calls only self/admin; test member self, other-member, admin and anon |
| `complete_growth_task(text)` | Requires non-NULL auth.uid(); empty search_path | Candidate has login check and derives user from JWT | Test anon, ordinary member and disabled visitor; verify task side effects and idempotency |
| `award_growth_points(...)` | Candidate has no direct caller identity/role check; search_path is `public`; intended ACL revokes PUBLIC/anon/authenticated | Treat as internal-only privileged helper, not a client RPC | Inspect every trigger/function/backend caller; verify no client role can execute and pin search_path to empty with schema-qualified references before any replacement |
| `check_growth_achievements(uuid)` | Allows self or admin; rejects NULL identity; search_path is `public` | Candidate includes ownership check, but search_path remains broader than empty | Review all object references and caller paths; test self/admin/other-user/anon |
| `check_activity_badges(uuid)` | Allows self or admin; rejects NULL identity; search_path is `public` | Candidate includes ownership check, but search_path remains broader than empty | Review all object references and caller paths; test self/admin/other-user/anon |
| `increment_download_count(uuid)` | Historical migration changes ACL but does not replace the function body; it grants authenticated EXECUTE | **Known blocker:** prior Production read-only audit found no `auth.uid()` check in the live body. ACL-only change would still let any signed-in member invoke the counter for an arbitrary file ID | Write a separate forward-only body + ACL fix; test anon, unauthenticated JWT, authenticated member, published/unpublished file, and invalid ID |

## Important migration-level findings

1. The historical Growth migration changes default function privileges globally for functions owned by `postgres` when it revokes PUBLIC EXECUTE. This is not limited to `public`; it needs a dedicated dependency and platform-schema review. Do not replay this historical migration as a whole.
2. Its fail-closed ACL loop revokes PUBLIC/anon/authenticated from public SECURITY DEFINER functions, then grants an authenticated allowlist. The allowlist includes `increment_download_count(uuid)`, making the missing body-level identity check above especially important.
3. The allowlist intentionally does not revoke `service_role` from every non-trigger function. Do not change service_role grants until Edge Functions and trusted backend call sites have been inventoried.
4. `award_growth_points` is revoked from PUBLIC, anon and authenticated in the candidate, but its caller graph and service_role exposure need verification before treating it as safely internal-only.
5. The separate 17-RPC ACL draft has a precondition requiring maintenance guards in every target function. Its fixture-based ACL test proves PostgreSQL grant behavior for test fixtures; it does not prove the real Production function bodies all contain the guard.

## Frontend call-site evidence

- `app.js` calls `complete_growth_task`, `record_growth_activity`, `redeem_growth_reward`, `use_growth_coupon`, `checkin_competition`, `join_competition_waitlist`, and `close_my_support_ticket` using the visitor/member access token.
- `admin.js` calls admin competition and Growth RPCs, including `admin_reset_growth_member` and `admin_adjust_growth_points`, using the authenticated admin token.
- The browser does not directly call `award_growth_points`; this is supporting evidence only, not a complete caller inventory.

## Isolated-test requirements before a forward patch is review-ready

- Use a disposable PostgreSQL database and exact function definitions sourced from the reviewed branch / Production catalog snapshot; do not substitute trivial fixture bodies when asserting business authorization.
- Test anon, authenticated ordinary member, designated test visitor, disabled visitor, admin, and service_role separately where applicable.
- For user-targeted functions, test self-target, another user's ID, NULL identity, and admin override.
- Verify both function EXECUTE ACL and actual invocation result.
- Verify side effects (points, levels, achievements, notifications and download counters) and ensure denied calls leave all rows unchanged.
- Verify trigger callers and trusted backend callers continue to work after internal-helper ACL changes.
- Keep all tests isolated from Production data.


## Follow-up: source-of-truth and fixture gap (2026-12-29)

A second pass checked every active file in `supabase/migrations/`, the Growth authorization test, the sequential Growth/default-privileges test, and browser RPC call sites.

### Definitions that are present in active migrations

- `202611160001_growth_function_authorization_hardening.sql` defines `admin_delete_growth_reward`, `admin_upsert_growth_reward`, `_refresh_growth_level_internal`, `refresh_growth_level`, `complete_growth_task`, `award_growth_points`, `check_growth_achievements`, and `check_activity_badges`.
- `20261201193143_fix_profile_growth_protection.sql` replaces `protect_profile_fields` and adjusts grants for `award_growth_points`, `refresh_growth_level`, `check_growth_achievements`, and trigger functions.
- `20261202003649_growth_reward_admin_null_guard.sql` replaces the admin reward create/delete routines; it does not define member redemption.

### Definitions not established by the active migration set

The active migration files do not provide current function bodies for:

- `record_growth_activity()`
- `redeem_growth_reward(uuid)`
- `use_growth_coupon(uuid)`
- `admin_adjust_growth_points(uuid, integer, text)`

The 2026-11-08 schema snapshot contains historical definitions / call-graph evidence, but it is not proof of the current hosted definitions. The current frontend confirms these RPC call sites exist, but frontend calls do not establish server-side authorization or side-effect behavior. The exact live definitions must be obtained from an authorized, read-only Production catalog export or another demonstrably current source before writing business-behavior tests or replacing these routines.

### Existing test coverage limitation

`growth-function-authorization.test.sql` creates disposable placeholder functions for several catalog signatures, including `record_growth_activity`, `redeem_growth_reward`, `use_growth_coupon`, and `admin_adjust_growth_points`, so the ACL matrix can test grants and revokes. Those placeholder bodies do not test business authorization, point deductions, coupon redemption, activity recording, or admin point adjustments.

The real behavior test for `complete_growth_task(text)` now verifies reward points, one transaction, one notification, and repeat-call idempotency. The separate `admin-apply-competition-rewards-production-body.test.sql` already covers its named competition reward routines using copied function bodies; it should not be duplicated. Its copied-body test is still not a live Production invocation.

### Decision

Do not add fabricated or snapshot-derived business tests for the four unresolved routines. Next required evidence is a current read-only definition for each routine, including owner, SECURITY DEFINER setting, `search_path`, ACL, and referenced tables/functions. Once obtained, create isolated behavior tests from those exact definitions and separately reconcile service_role / trigger callers. No Production query or change was run during this branch review.


### Visitor active-account guard cross-check (2026-12-29)

A read-only Production catalog query confirmed that `public.visitor_accounts` currently has both `active` and `is_active` boolean columns. However, no `public.is_visitor_account_active()` function exists in the current Production catalog.

The branch candidate `202612130001_visitor_secdef_rpc_active_guard.sql` attempts to inject a call to `public.is_visitor_account_active()` into nine SECURITY DEFINER member RPCs, including `record_growth_activity`, `redeem_growth_reward`, and `use_growth_coupon`. The candidate migration does not create that helper itself.

Therefore this candidate cannot be considered deployable as-is: its helper prerequisite must first be defined and reviewed against the authoritative visitor-account status model. Do not run the migration until that prerequisite is supplied and the complete migration is tested in isolation. The current Production definitions of the four Growth RPCs do not contain this active-account guard.

The new isolated Growth RPC body test verifies the current copied function behavior and ACLs; it does not claim disabled-visitor protection. Add a separate disabled-visitor denial assertion only after the helper and forward-fix are defined, so the test encodes the intended secure behavior rather than passing because the current function lacks a guard.

## Status

- Source-level review: completed for the listed candidate functions and browser call sites.
- Production: no changes made; previous Production audit findings remain unresolved.
- Migration: no historical migration replay, migration repair, SQL execution, or deployment performed.
- PR: remains open and unmerged; this review document is a review aid, not release approval.
