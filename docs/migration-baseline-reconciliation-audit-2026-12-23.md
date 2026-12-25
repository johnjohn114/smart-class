# Supabase migration baseline reconciliation audit — 2026-12-23

Status: **read-only production audit plus branch-only archival correction; no production SQL, migration repair, deployment, or schema changes performed.**

Project ref: `fsoowongtavlsrwvzbze`  
Repository branch: `feature/maintenance-backend-hardening-20261220`  
Audited baseline SHA: `ed252f1aec256abd8401e644a492ff667d1fccbe`  
Branch-only archival correction: `ba0645fc6dac37257be5a880b662ccec69e06a36`

## Executive finding

The repository migration directory and hosted Supabase migration history are **not reconciled**. The hosted project reports four applied migrations, while the branch contains twelve SQL files. Several files absent from the migration history have effects visible in the live schema, indicating SQL-editor/manual application or equivalent out-of-band changes. Other unrecorded migrations are demonstrably not applied or are only partially represented.

**Do not run `supabase db push`, apply an old migration batch, or use `migration repair` until each mismatch below has an approved disposition.**

## 1. Hosted migration history

Read-only Supabase migration listing returned exactly these four applied versions:

| Version | Name | Repository file |
| --- | --- | --- |
| `20261201193143` | `fix_profile_growth_protection` | `20261201193143_fix_profile_growth_protection.sql` |
| `20261202003649` | `growth_reward_admin_null_guard` | `20261202003649_growth_reward_admin_null_guard.sql` |
| `20261215225411` | `visitor_account_self_read_policy` | `20261215225411_visitor_account_self_read_policy.sql` |
| `20261219222100` | `activity_leaderboard_privacy_hardening` | `20261219222100_activity_leaderboard_privacy_hardening.sql` |

These four records correspond to files present in the audited branch.

## 2. Repository files absent from hosted history

The pre-archive inventory contained eight additional migration-like SQL files not present in hosted history; the superseded maintenance migration has since been moved out of the active migration directory, so the current active-path count must be re-enumerated before any future migration operation.

| File | Live evidence | Baseline classification |
| --- | --- | --- |
| `202610310001_app_releases.sql` | `public.app_releases` exists with the same nine-column shape, the same four named admin policies plus public published-read policy, and matching constraints. | Strong evidence this variant's SQL was applied outside migration tracking (or recreated equivalently). Do not execute it again. Verify grants and full object definition before considering history repair. |
| `20261031_app_releases.sql` | Its alternative `is_latest` column, `is_app_release_admin()` helper, and alternate policy names are not present in the inspected live table/policy snapshot. | Conflicting alternative definition; not applied as a whole. Do not run. Choose one canonical historical definition and archive/remove the other from the active migration path after checking application references. |
| `202611160001_growth_function_authorization_hardening.sql` | Current postgres default ACL catalog still has global function defaults absent and public schema function defaults granting EXECUTE to anon/authenticated/service_role. This contradicts key default-ACL effects expected by this file. | Not applied as a whole. Some individual function definitions may have been hardened separately; reconcile per function and ACL, not by assuming this file ran. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | Current public default ACLs still include broad table/sequence/function defaults; global function-default revoke is absent. | Not applied as a whole. Do not mark applied. Any later deployment must account for current live defaults and the separate storage defaults. |
| `20261117121103_maintenance_system_initial.sql` | None of its six `private.maintenance_*` tables are present. | Not applied. This is a six-table `private` schema migration, **not** the historical four-table SQL. It defines five public `SECURITY INVOKER` RPCs that directly use private tables and does not contain the four private `SECURITY DEFINER` implementation functions in the newer draft. It is an older, incompatible six-table implementation; archived at `supabase/archive/migrations/20261117121103_maintenance_system_initial.sql` and removed from the active `supabase/migrations/` path. It remains unrecorded and must not be applied to production. |
| `202612120001_visitor_account_disable_enable.sql` | `visitor_accounts.is_active` and policy `visitor_self_read_active` exist, but the expected check constraint `visitor_accounts_active_flags_match`, helper `is_visitor_account_active()`, and restrictive `visitor_active_account_gate` policies are absent. | Not applied atomically as written. Some related objects pre-exist from another source or earlier partial work. Treat as partial/out-of-band overlap; do not repair migration history yet. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | Its prerequisite `is_visitor_account_active()` is absent. All nine target SECURITY DEFINER RPCs were found, and none contains the expected active-account guard. | Not applied. Depends on the visitor-account guard migration and must not be applied before its prerequisite is reconciled. |
| `26.11.3_calendar_fields.sql` | All four event-date columns, both named check constraints, and the partial calendar index exist with definitions matching the file. | Strong evidence the SQL effects were applied outside migration tracking (or recreated equivalently). Filename/version is nonstandard relative to the timestamped files. Do not execute again; create a canonical timestamped baseline record only after full verification. |


### Maintenance artifact identity correction

The historical four-table SQL described in the earlier review (`maintenance_state`, `maintenance_events`, `maintenance_scopes`, `maintenance_audit_logs`, originally under `public`) is a separate artifact and is **not** the file `supabase/migrations/20261117121103_maintenance_system_initial.sql`.

The repository migration file actually creates six `private.maintenance_*` tables. Its function inventory contains the five public `SECURITY INVOKER` RPCs plus two trigger helpers; it does not contain the newer draft's four private `SECURITY DEFINER` admin implementations. The newer draft also adds stricter preflight checks and a different privilege boundary. Therefore:

- Do not describe the repository migration as the old four-table SQL.
- Do not run either historical four-table SQL or the unrecorded six-table migration against production.
- Do not assume the unrecorded migration is equivalent to the current draft merely because both create six tables.
- Keep the migration file's active-path retirement/archive decision separate; this patch does not move or delete it.

## 3. Specific live-schema comparisons

### App releases

The live `public.app_releases` columns are:

`id, version_code, version_name, release_notes, apk_url, published, created_at, published_at, created_by`.

The live constraints include the primary key, positive version-code check, unique version code, and `created_by` foreign key to `auth.users(id)`. The inspected policies match the first file's policy names and logic. The alternative file expects a materially different table shape and helper function. This is a strong variant identification, not yet a complete proof of every grant/index/comment.

### Calendar fields

The live `public.announcements` table contains `event_date`, `event_end_date`, `event_date_source`, and non-null `event_date_confirmed` defaulting to false. Both named check constraints and the partial index `announcements_calendar_event_date_idx` match the SQL file. The SQL is therefore already represented in live schema state despite not being in migration history.

### Visitor-account guard

The live state is mixed: `is_active` and `visitor_self_read_active` exist, but the function, consistency check, and restrictive gate policies expected from the 2026-12-12 migration do not. The nine SECURITY DEFINER RPCs targeted by the 2026-12-13 migration are present but none contains the guard call. The dependent migration cannot safely be run until the missing prerequisite and intended policy behavior are reviewed.

### Default ACLs

For objects created by `postgres`, the live catalog shows schema-specific defaults in both `public` and `storage`. In particular, the public function default ACL still grants EXECUTE to anon, authenticated, and service_role, and no global function-default ACL row was returned. This confirms that the expected global/default-ACL hardening from the two unrecorded November files is not present as a complete change. Do not infer that a function-level ACL review has been completed just because selected function definitions currently have a fixed search_path.

## 4. Safe reconciliation plan

1. **Freeze automatic migration application.** Do not run `supabase db push` or apply the migration directory as a batch.
2. **Select canonical app-release history.** Retain the variant that matches the live schema; archive the incompatible alternative outside the active migrations directory after checking client code and historical intent.
3. **Reconcile calendar SQL.** Preserve the live columns/constraints/index. After a full schema comparison, create a timestamped baseline migration or approved history-repair entry; do not re-run the old SQL.
4. **Reconcile visitor-account changes.** Determine the origin of the existing `is_active` column and `visitor_self_read_active` policy. Design a forward-only migration that safely completes the intended function, consistency constraint, and restrictive policies; validate all nine SECURITY DEFINER RPCs in isolation first.
5. **Reconcile growth/default ACL changes.** Compare every target function definition, owner, `proconfig`, and effective EXECUTE ACL with the live catalog. Build a new forward migration from the current live state rather than replaying historical definitions blindly.
6. **Retire the old maintenance migration from the active path.** Keep the newer reviewed draft as a draft until its formal migration has been separately approved and tested. Do not apply both maintenance architectures.
7. **Only then repair migration history.** Use migration-history repair only for a file whose complete effects have been verified in production and whose canonical version is stable. A matching table name or partial column set is insufficient.
8. **Re-run isolated PostgreSQL, PostgREST/GoTrue, Deno, and application compatibility tests** against the exact final migration set and exact commit SHA before any production approval.

## 5. Explicit non-actions

- No production SQL was executed or modified during this audit.
- No migration history rows were inserted, deleted, or repaired.
- No Supabase settings, RLS policies, grants, functions, or tables were changed.
- No Edge Functions were deployed.
- No branch was merged.

## Release decision

**Blocked — baseline reconciliation required.** The next safe deliverable is a canonical migration inventory and forward-only reconciliation plan. Production migration execution requires separate explicit approval after that plan is reviewed.
