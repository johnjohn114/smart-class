# Eight unrecorded migration files — read-only reconciliation (2026-12-29)

Status: **read-only Production catalog verification and branch-side evidence document only. No Production SQL writes, migration execution, migration-history repair, settings changes, deployment, or PR merge.**

- Repository: `johnjohn114/smart-class`
- Branch: `feature/maintenance-backend-hardening-20261220`
- PR: [#74](https://github.com/johnjohn114/smart-class/pull/74)
- Supabase project ref: `fsoowongtavlsrwvzbze`
- Branch head before this document: `8c6af6ca90b3cefa4ba40f252581e739c9177fa3`
- Verification date: 2026-12-29

## 1. Confirmed migration-history baseline

A fresh `list_migrations` read returned exactly four hosted records:

| Version | Name |
|---|---|
| `20261201193143` | `fix_profile_growth_protection` |
| `20261202003649` | `growth_reward_admin_null_guard` |
| `20261215225411` | `visitor_account_self_read_policy` |
| `20261219222100` | `activity_leaderboard_privacy_hardening` |

The active branch contains 12 migration files. Eight are not recorded in hosted history. The archived maintenance migration is outside the active directory and is not part of this count.

**Important:** “not recorded” does not prove “never executed”. A schema match may result from manual SQL, an earlier migration, or another deployment path. No history repair is justified by object similarity alone.

## 2. Eight-file evidence matrix

| Unrecorded file | Fresh evidence | Classification | Safe disposition |
|---|---|---|---|
| `202610310001_app_releases.sql` | Live `app_releases` has the same nine columns, primary key, unique/positive version-code constraints, `created_by → auth.users(id)` FK, five matching RLS policies, and only PK/unique indexes expected from this file. Effective anon/authenticated ACLs are broader than this migration's grants. | **Strong schema-variant match; complete historical execution unproven.** | Do not replay. Keep the selected variant as the application-compatible baseline. Finish provenance/dependency comparison; treat ACL repair as a separate forward migration. Do not repair history yet. |
| `20261031_app_releases.sql` | Live table has no `is_latest` column; `public.is_app_release_admin()` is absent. The inspected app-release client uses the `published` schema variant. | **Conflicting alternative; not the live variant.** | Do not apply. Keep blocked and out of the production execution path. Archive/remove from the active migration path only in a separate reviewed repository change after all application references are checked. |
| `202611160001_growth_function_authorization_hardening.sql` | Live Growth routines are mixed: `admin_delete_growth_reward` and `admin_upsert_growth_reward` have empty search_path; `_refresh_growth_level_internal` is absent; `refresh_growth_level`, `complete_growth_task`, `award_growth_points`, `check_growth_achievements`, and `check_activity_badges` still have `search_path=public`. Current ACLs also differ by routine: `check_activity_badges` and `complete_growth_task` still have PUBLIC/anon/authenticated EXECUTE; `award_growth_points`, `refresh_growth_level`, and `check_growth_achievements` are currently limited to postgres/service_role. The recorded profile-protection migration explains some internal-helper ACL restrictions; it does not establish this whole file ran. | **Mixed/partial state; not evidence of full application.** | Do not replay. Its global default-privilege changes and historical allowlist must not be applied as a whole. Build per-function forward fixes from authoritative live definitions and caller/dependency inventory. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | No global custom postgres function-default ACL row is present. Schema-specific function defaults in both `public` and `storage` still grant EXECUTE to anon/authenticated/service_role. `ensure_visitor_profile()` exists and its trigger is attached to `public.visitor_accounts`, but the live body still upserts `profiles.role='visitor'` on conflict, uses `search_path=public,auth`, and has PUBLIC/anon/authenticated/service_role EXECUTE. This differs from the migration's guarded insert-only replacement and full client/service_role revocation. Other named trigger functions have some client revokes, but retain service_role EXECUTE. | **Trigger objects overlap, but the intended replacement/default ACL effects are not complete.** | Do not replay. Review each trigger's current behavior and caller requirements. Design narrowly scoped function replacements and ACL changes; do not introduce the migration's global PUBLIC function-default change without cross-schema review. |
| `202612120001_visitor_account_disable_enable.sql` | `visitor_accounts.active` and `is_active` exist; the four current rows have zero mismatches. But the `visitor_accounts_active_flags_match` constraint is absent, `is_visitor_account_active()` is absent, and there are zero `visitor_active_account_gate` policies. `visitor_self_read_active` exists, but that is separately recorded by version `20261215225411`. | **Partial schema overlap; core helper/constraint/gates absent.** | Do not replay because its data update and object operations may conflict with current state. Design an additive forward completion after defining the authoritative active-account rule and checking every relevant RLS policy. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | The prerequisite `public.is_visitor_account_active()` is absent. All nine named SECURITY DEFINER RPCs exist, but zero of nine definitions contain the active-account guard. The candidate itself does not create the helper. | **Blocked dependency; no guard effects confirmed.** | Do not run. Replace dynamic source-text injection with reviewed complete function definitions after the helper and semantics are defined; test all nine in a disposable database. |
| `20261225120000_app_releases_acl_hardening.sql` | Hosted history has no matching version. Current Production grants anon and authenticated all seven table privileges (SELECT/INSERT/UPDATE/DELETE/REFERENCES/TRIGGER/TRUNCATE); 108 column-privilege rows are also present. service_role remains broad. | **Candidate forward fix not applied.** | Keep as a candidate only. Verify the column-level revokes, PostgREST reads/admin writes, RLS behavior and service_role dependencies in isolation before a separately approved release. |
| `26.11.3_calendar_fields.sql` | All four calendar columns exist; both named check constraints match; the partial index definition matches the migration. | **Strong object-definition match; execution provenance/history unproven.** | Do not replay. Preserve live objects. Complete default/nullability/ownership/grant/dependency comparison and establish evidence of origin before any history disposition. |

## 3. Specific Production observations

### App Releases

The fresh catalog read confirms:
- Columns: `id`, `version_code`, `version_name`, `release_notes`, `apk_url`, `published`, `created_at`, `published_at`, `created_by`.
- Constraints: primary key, unique version code, positive version code, and `created_by` foreign key to `auth.users(id)`.
- Five RLS policies match the current `published`-based design.
- `anon` and `authenticated` each have all seven table privileges, including TRUNCATE; 108 independent column privilege rows are present.
- The alternative `is_latest` helper is absent.

This is a confirmed least-privilege blocker, not evidence that the candidate ACL migration has been applied.

### Growth / default ACL

The recorded `20261201193143_fix_profile_growth_protection` migration is the known source of restrictions on `award_growth_points`, `refresh_growth_level`, and `check_growth_achievements`. Do not attribute those ACLs to the unrecorded November 16 migration.

The current catalog still shows PUBLIC/anon/authenticated EXECUTE on `check_activity_badges(uuid)` and `complete_growth_task(text)`. This finding is separate from whether their function bodies enforce authentication. The November 16 file also includes global default-privilege statements; the live default ACL snapshot does not show those expected global effects.

### Visitor account

The four rows currently agree between `active` and `is_active`; this is only a current-data consistency observation. It does not replace the missing CHECK constraint, helper function, restrictive policies, or SECURITY DEFINER guards.

The nine RPCs verified without the active-account helper are:
- `check_activity_badges(uuid)`
- `checkin_competition(uuid, text)`
- `close_my_support_ticket(uuid)`
- `complete_growth_task(text)`
- `create_cash_order(uuid, integer, text)`
- `join_competition_waitlist(uuid, text)`
- `record_growth_activity()`
- `redeem_growth_reward(uuid)`
- `use_growth_coupon(uuid)`

### Trigger-side hardening

The live `ensure_visitor_profile()` trigger is attached to `public.visitor_accounts`, not `auth.users`. Its current body is materially different from the unrecorded migration's proposed body. The trigger and function must be reviewed together; do not replace it based only on the migration filename.

## 4. Recommended disposition sequence

1. Keep all eight unrecorded files out of automatic/batch execution.
2. Preserve the live App Releases and calendar objects; do not replay their historical files.
3. Keep the alternative App Releases variant blocked and remove it from active execution only through a separate reviewed branch change.
4. Split Growth work into exact function-body, ACL and default-privilege tasks. Respect the recorded December 1 migration as a later source of ACL state.
5. Split visitor-account work into active-flag semantics, constraint/helper, RLS gates, and nine SECURITY DEFINER RPC replacements.
6. Split default ACL work by schema and object type; review trigger bodies and grants separately.
7. Only after every object's origin and complete effect are proven, decide whether a canonical history record is appropriate. Otherwise prefer a new forward-only migration.
8. Run disposable PostgreSQL and PostgREST/GoTrue tests on the exact final commit before presenting a separate production-release proposal.

## 5. Non-actions

- All Production queries in this audit were catalog/metadata reads only.
- No Production DDL/DML, grants, policies, functions, triggers, or settings were changed.
- No migration-history record was inserted, deleted, or repaired.
- No Edge Function or GitHub Pages deployment occurred.
- PR #74 remains open and unmerged.

**Conclusion: the eight files are now individually classified, but migration-history reconciliation is not ready for repair or execution.** The safe next step is branch-only forward-fix preparation, not migration replay.
