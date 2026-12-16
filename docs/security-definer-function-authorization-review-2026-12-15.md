# SECURITY DEFINER function authorization review — 2026-12-15

> **Read-only review.** This report records findings from the live Production catalog and current frontend source inspection. No SQL was executed against Production to change objects or privileges. No migration was applied. This report is not release authorization.

## 1. Scope and method

- Target: Supabase project `fsoowongtavlsrwvzbze`, PostgreSQL 17.11.
- Reviewed all 36 `public` SECURITY DEFINER functions in the live catalog: signature, owner, `search_path`, effective EXECUTE for `anon`, `authenticated`, and `service_role`, function definition, and trigger bindings.
- Reviewed public RLS policies that call `is_admin()` or `is_admin_user()`.
- Checked current frontend references for the affected RPCs, including `app.js` and `admin.js`.
- No user rows, passwords, JWTs, or secrets were read or exported.

## 2. Corrected privilege counts

The live catalog reports:

| Effective role | Public SECURITY DEFINER functions executable |
|---|---:|
| `anon` | 26 / 36 |
| `authenticated` | 29 / 36 |
| `service_role` | 36 / 36 |

The Security Advisor's warning counts are consistent with this broad callable surface. These counts do **not** mean all 26 anonymous-callable functions are exploitable: many have internal authentication or administrator checks. Each function must be evaluated individually.

## 3. Confirmed findings

### Finding A — `check_activity_badges(uuid)`: anonymous cross-user mutation path

**Severity: High priority to fix before a public release.**

Live state:
- `anon` has EXECUTE.
- Function is `SECURITY DEFINER`, owned by `postgres`, with `search_path=public`.
- Function accepts caller-supplied `p_user_id`.
- Its current check is effectively:
  `IF p_user_id IS NOT NULL AND p_user_id <> auth.uid() AND NOT is_admin THEN RAISE ...`
- For an anonymous caller, `auth.uid()` is NULL. In SQL three-valued logic, comparing a supplied UUID with NULL yields NULL; the IF condition is not true, so the guard can be skipped.
- The function then evaluates and inserts earned activity badges for the selected user. It does not directly award growth points, but it can cause badge rows to be written for another account.

**Required correction:**
- Fail closed if `auth.uid() IS NULL`.
- Permit a non-self `p_user_id` only when the caller is an authenticated administrator.
- Revoke EXECUTE from `PUBLIC` and `anon`; grant only the roles that have a verified caller. Prefer `authenticated` for the member-facing self-check, plus `service_role` only if a trusted backend actually needs it.
- Add SQL integration tests for anonymous caller, member self, member targeting another user, admin targeting another user, and service role if retained.

Frontend note: the current `app.js` review did not find a direct call to `check_activity_badges`. Confirm any other clients/Edge Functions before changing the allowlist.

### Finding B — `increment_download_count(uuid)`: anonymous counter manipulation

**Severity: Medium.**

Live state:
- `anon`, `authenticated`, and `service_role` have EXECUTE.
- The function increments `download_count` for any published `download_files` row by supplied ID. It does not verify `auth.uid()`.
- Current `app.js` invokes it with the visitor access token after a GitHub-hosted file download. Therefore an authenticated grant preserves the observed frontend flow.

**Required correction:**
- Revoke EXECUTE from `PUBLIC` and `anon`.
- Grant EXECUTE to `authenticated` and `service_role` only if the latter is required by a trusted backend.
- Consider adding a lightweight per-user or server-side rate limit if download counters need to resist automated inflation.

### Finding C — `check_growth_achievements(uuid)`: function body needs identity validation, but current ACL blocks API roles

**Severity: Medium; do not describe as currently anonymous-callable.**

Live state:
- Current ACL grants EXECUTE only to `service_role`; neither `anon` nor `authenticated` can execute it.
- Current function body accepts an optional arbitrary `p_user_id` and does not verify that the caller is the target user or an administrator.
- Thus the missing body check is latent if the ACL is ever broadened or a future migration grants authenticated callers.

**Required correction before any future grant:**
- Require non-NULL `auth.uid()`.
- Allow only self or verified administrator target.
- Keep service-role invocation separate and explicitly documented; service-role callers may have no user JWT context.
- Do not grant authenticated until frontend/Edge Function callers and tests prove the intended usage.

## 4. Administrator helper and RLS compatibility

The current `public.is_admin()` helper:
- Is `SECURITY DEFINER`, has an empty search path, and returns true only when `auth.uid()` maps to a profile with role `admin`.
- Current ACL grants authenticated and service_role, but not anon.
- Multiple `PUBLIC` RLS read policies on published competitions/results/forms/products call `is_admin()`. Anonymous users need EXECUTE on this helper for those policies to evaluate reliably.
- The reviewed candidate migration explicitly grants `is_admin()` to anon and authenticated. This grant is necessary for those public policies and is safe only because the helper returns false for a NULL user ID.

Do not blanket-revoke EXECUTE from every `SECURITY DEFINER` function without an allowlist and policy/caller tests. In particular, preserve `is_admin()` for anonymous policy evaluation where public policies depend on it.

`is_admin_user()` also returns a boolean based on `auth.uid()` and the admin profile role. Its current anon grant should be retained only if a public/anon policy or verified client call actually requires it; current policy inventory showed the `videos_admin_read` policy is scoped to authenticated users.

## 5. Other reviewed function groups

| Group | Live observations | Review conclusion |
|---|---|---|
| Administrator RPCs (`admin_*`) | Many have anon EXECUTE, but their bodies check `is_admin()`, `is_admin_user()`, or query the caller's admin profile. | Not automatically exploitable from the ACL alone. Revoke anon for admin-only RPCs after verifying helper EXECUTE and authenticated UI callers. Preserve authenticated EXECUTE where admin UI uses them. |
| Member RPCs (`checkin_competition`, `create_cash_order`, `join_competition_waitlist`, `redeem_growth_reward`, `use_growth_coupon`, `record_growth_activity`, `complete_growth_task`) | Bodies check `auth.uid()` before user-specific actions. | Anonymous EXECUTE is unnecessary; remove it. Keep authenticated and service_role only where there is a verified backend need. |
| `close_my_support_ticket(uuid)` | Updates only where `user_id=auth.uid()`; anon has EXECUTE but cannot match a NULL user ID. | Remove anon EXECUTE; keep authenticated. |
| `is_admin()` | Called by public RLS policies. | Retain anon EXECUTE for policy evaluation; retain authenticated/service_role. |
| Trigger-only functions | Five trigger functions were found bound to table triggers. | They are not PostgREST RPC endpoints by design. Revoke direct EXECUTE from API roles where safe; test trigger execution after revocation on disposable PostgreSQL. |
| `award_growth_points(...)` | Current API ACL is service_role only; it changes points and transaction records. | Keep restricted. Do not grant directly to authenticated users. |
| `refresh_growth_level(uuid)` | Current API ACL is service_role only; accepts arbitrary user ID. | Keep restricted. If member-facing refresh is needed, use a guarded self/admin wrapper and an internal helper. |

## 6. Search-path observations

Most live SECURITY DEFINER functions use `search_path=public`; several sensitive routines already use an empty search path. API roles do not have CREATE on `public`, which reduces the immediate ability for anon/authenticated callers to plant shadow objects there. Nevertheless, security-sensitive functions should use an empty search path and schema-qualify all non-catalog objects.

Do not mass-edit all function bodies in one release. Prioritize functions that accept arbitrary user IDs or perform privileged writes, then validate each caller.

## 7. Candidate migration review notes

The repository candidate `supabase/migrations/202611160001_growth_function_authorization_hardening.sql` contains a broad ACL allowlist and function-body changes. It must **not** be applied wholesale to Production as-is without additional reconciliation.

Required candidate changes/rechecks before staging:
1. Add the corrected `auth.uid() IS NULL` guard to `check_activity_badges` and ensure its EXECUTE ACL is not anonymous.
2. Remove anonymous EXECUTE on `increment_download_count` while retaining authenticated EXECUTE for the visitor-token frontend flow.
3. Ensure `check_growth_achievements` body has a self/admin guard before granting any non-service role.
4. Explicitly retain anon EXECUTE on `is_admin()` because current public RLS policies call it.
5. Review every authenticated allowlist signature against actual UI/Edge Function callers. Do not infer a caller just because a function name exists.
6. Rehearse trigger-function ACL revocation to prove existing table triggers continue to run.
7. Test public anonymous reads, authenticated member flows, admin flows, and service-role backend flows against disposable PostgreSQL/PostgREST.

## 8. Release recommendation

**Do not deploy the broad candidate migration yet.** The next safe step is to create a narrowly scoped, separately tested patch for Findings A and B, then validate the full caller/allowlist matrix on disposable PostgreSQL. The current production migration-history reconciliation and PR #60 release blockers remain in force.

## 9. Actions not performed

- No Production DDL/DML or privilege changes.
- No Production function definitions or ACLs changed.
- No migration ledger edits.
- No Edge Function or website deployment.
- No PR merge.
- No paid service enabled.
