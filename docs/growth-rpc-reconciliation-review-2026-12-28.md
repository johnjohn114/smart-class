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

## Status

- Source-level review: completed for the listed candidate functions and browser call sites.
- Production: no changes made; previous Production audit findings remain unresolved.
- Migration: no historical migration replay, migration repair, SQL execution, or deployment performed.
- PR: remains open and unmerged; this review document is a review aid, not release approval.
