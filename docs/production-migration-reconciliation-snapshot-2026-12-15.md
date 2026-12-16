# Production Migration reconciliation snapshot — 2026-12-15

> **READ-ONLY INVENTORY.** Captured on 2026-12-15 from the Supabase project configured for this repository. No application data rows were exported. No SQL DDL/DML, migration application, ledger edit, deployment, or PR merge was performed. This report is evidence for planning only, not release authorization.

## 1. Target and capture

- Supabase project ref: `fsoowongtavlsrwvzbze`
- Project status: `ACTIVE_HEALTHY`
- PostgreSQL: 17.11
- Region: `ap-northeast-1`
- Capture time: database server returned `2026-12-15 20:35:26 +08`
- Supabase project migration list returned exactly two application migrations:
  - `20261201193143 fix_profile_growth_protection`
  - `20261202003649 growth_reward_admin_null_guard`

The application migration history is in `supabase_migrations.schema_migrations`. This is distinct from Auth, Realtime, and Storage service-internal migration records.

## 1A. 2026-12-16 production refresh (read-only)

The following is the latest read-only catalog and migration-ledger refresh completed on 2026-12-16. It supersedes the **current-state** counts below, while preserving the original 2026-12-15 capture as historical evidence.

- Production application migration ledger now contains exactly three entries:
  - `20261201193143 fix_profile_growth_protection`
  - `20261202003649 growth_reward_admin_null_guard`
  - `20261215225411 visitor_account_self_read_policy`
- Public ordinary/partitioned tables: 44; RLS enabled: 44/44.
- Public RLS policies: 99 (the 2026-12-15 capture below recorded 98).
- Public functions: 38; SECURITY DEFINER functions: 36.
- `private` schema: absent.
- `public.activity_public_leaderboard`: absent.
- `public.activity_member_stats`: present; `reloptions` remains NULL, so `security_invoker=true` is not enabled.
- The visitor self-read policy is present alongside the existing admin-read policy. It is a row-level SELECT policy for `authenticated` using `id = (SELECT auth.uid())`; it limits access to the caller's own row, but does not restrict columns within that row. The four existing visitor accounts were verified enabled, and the user confirmed visitor login/permissions worked after the policy was applied.

Repository migration file `202612150001_visitor_account_self_read_policy.sql` is represented in Production by ledger version `20261215225411 visitor_account_self_read_policy`. The filename/version difference is recorded explicitly; do not invent or rewrite migration history.

## 2. Structural snapshot at original capture (2026-12-15)

| Area | Observed Production state |
|---|---:|
| Public ordinary/partitioned tables | 44 |
| Public tables with RLS enabled | 44 / 44 |
| Public tables with FORCE RLS | 0 |
| Public RLS policies | 98 |
| Public non-internal triggers | 7 |
| Public functions | 38 |
| Public SECURITY DEFINER functions | 36 |
| Public ordinary views | 1 |
| Public default-privilege records | 6 (of 24 records across all schemas) |
| `private` schema | Absent |
| `public.activity_public_leaderboard` | Absent |
| `public.activity_member_stats` | Present; `security_invoker` not enabled |
| `public._refresh_growth_level_internal(uuid)` | Absent |
| Maintenance objects in `public` or `private` | None found |

All 44 public base tables have RLS enabled, but none has FORCE RLS. RLS enabled is not proof that every policy is correct or that table grants are least-privilege.

The current `activity_member_stats` view exposes eight fields including `user_id`, `late_count`, `no_show_count`, `checkin_points`, and `completion_points`. Its current ACL includes SELECT for `anon`, `authenticated`, and `service_role`. It remains a Production security blocker until a separately authorized release is safely prepared.

The Security Advisor snapshot reported:
- 1 `security_definer_view` critical finding.
- 26 `anon_security_definer_function_executable` warnings.
- 29 `authenticated_security_definer_function_executable` warnings.
- 1 `auth_leaked_password_protection` warning (disabled; no plan change is proposed here).

These are findings to investigate, not permission to apply broad revocations without caller/dependency review.

## 3. Repository migration-by-migration reconciliation

Classification uses both the live structural snapshot and the migration list. **A matching object is not proof of which SQL file created it.** Where execution provenance is absent, the decision remains unknown.

| Repository migration | Production evidence on 2026-12-15 | Classification | Safe decision |
|---|---|---|---|
| `202610310001_app_releases.sql` | `public.app_releases` has the expected nine columns including `created_by`; previous read-only comparison found the five expected policies and unique `version_code` index. No matching ledger version. | Structure matches; execution provenance unknown. | Do not rerun. Preserve as a schema reference pending provenance evidence. |
| `20261031_app_releases.sql` | Production does not have the `is_latest` column, its additional index, or `is_app_release_admin()`; current app code does not depend on `is_latest`. | Conflicts with current Production contract. | Do not apply to this Production database. Keep historical file pending a documented supersession/archive decision. |
| `26.11.3_calendar_fields.sql` | All four expected announcement date columns exist; previous inventory found the related check constraints and calendar index. No matching ledger version. | Structure matches; execution provenance unknown. | Do not rerun. |
| `202611160001_growth_function_authorization_hardening.sql` | 36 public SECURITY DEFINER functions; Advisor still reports 26 anon and 29 authenticated callable findings. `_refresh_growth_level_internal(uuid)` is absent. | Intended hardening is not fully reflected in Production. Exact partial execution is unknown. | Do not rerun wholesale. Review every function definition, ACL, trigger caller, frontend/RPC caller, and allowlist first. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | Six public default-privilege records still grant broad default table/sequence/function privileges to API roles under owner `postgres`; current Production has 7 public triggers. | Desired least-privilege default ACL state is not present. | Do not apply as a bulk change until all object-creation and runtime dependencies are mapped. |
| `20261117121103_maintenance_system_initial.sql` | No `private` schema and no maintenance tables/views found. | Not present in Production. | Do not apply yet. First select one design and align schema, RPC, Edge Functions, and frontend. |
| `202611300001_fix_profile_growth_protection.sql` | The corresponding protection logic is present and the application ledger contains `20261201193143 fix_profile_growth_protection`, not this repository filename/version. | Logic appears represented under a different ledger identity. | Do not replay. Preserve the existing ledger entry; investigate source/commit provenance if required. |
| `20261202003649_growth_reward_admin_null_guard.sql` | Exact version/name is in the application migration list; ledger stores its SQL statements. | Recorded as applied. | Do not rerun. |
| `202612150001_visitor_account_self_read_policy.sql` | Latest 2026-12-16 ledger contains `20261215225411 visitor_account_self_read_policy`; the visitor self-read policy is present alongside the admin-read policy. | Applied and verified; repository filename differs from the ledger version. | Do not rerun. The policy permits authenticated visitors to SELECT their own row (all columns on that row). |
| `202612120001_visitor_account_disable_enable.sql` | `visitor_accounts` and `visitor_profiles` exist with active-state columns; only `ensure_visitor_profile()` matched the narrow visitor-function name search. No matching ledger entry. | Some related schema exists; migration execution provenance and exact function/trigger state are unverified. | Do not rerun. Inspect full migration definitions and object contracts before classifying further. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | No matching ledger entry; current inventory did not establish whether all target function bodies match this migration. | Unknown / not proven applied. | Do not run until function definitions and callers are compared line by line. |
| PR #60 `20261030000000_public_schema_baseline.sql` | 44 public tables and other snapshot objects already exist. Baseline is intended for a clean disposable PostgreSQL replay. | Test baseline only; not a Production upgrade migration. | Never push this baseline onto the populated Production schema. |
| PR #60 `20261214125121_activity_leaderboard_privacy_hardening.sql` | `private` schema and `activity_public_leaderboard` are absent; `activity_member_stats` remains the old eight-column view. No matching ledger entry. | Not applied to Production. | Keep in PR/CI only until migration-history reconciliation, exposed-schema verification, staging rehearsal, and separate Production approval are complete. |

## 4. Maintenance design conflict from the original uploaded review

The uploaded file `啟動第一步檢查.txt` describes a four-table draft centered on `maintenance_state`, `maintenance_events`, `maintenance_scopes`, and `maintenance_audit_logs`, with a proposed TRUNCATE-protection trigger and narrowed `service_role` grants.

The repository's `20261117121103_maintenance_system_initial.sql` describes a different six-table private-schema design, including `private.maintenance_event_private_notes`, `private.maintenance_event_scopes`, and `private.maintenance_idempotency`.

These are not interchangeable schema versions. Production currently has no `private` schema or maintenance objects. Before implementation, select one canonical design and validate the corresponding RPC/Edge Function/frontend contract. Do not combine SQL from both drafts.

## 5. Important limits and unresolved questions

1. This is a catalog-level snapshot, not a full application-data backup or proof of all runtime behavior.
2. No complete migration provenance is available for objects whose definitions match repository files but whose versions are absent from the application ledger.
3. The live PostgREST exposed-schema configuration was not established by this database catalog query. The repository `supabase/config.toml` does not prove the live Dashboard/API setting.
4. The Security Advisor reports callable SECURITY DEFINER functions; each must be reviewed with its intended caller and internal authorization before changing grants.
5. The baseline adoption/reconciliation mechanism remains undecided. Do not fabricate migration history or use `supabase db push` as a shortcut.

## 6. Next safe actions

1. Inspect the complete SQL definitions and dependencies for the two visitor migrations and the maintenance migration.
2. Build a function-by-function ACL/caller matrix for the 36 public SECURITY DEFINER functions, prioritizing the six previously identified Growth authorization gaps.
3. Confirm live Data API exposed schemas through the Supabase project settings.
4. Design and rehearse any baseline-adoption strategy on a disposable database initialized from a Production-like snapshot.
5. Refresh the read-only inventory immediately before any separately approved release.

## 7. Operations explicitly not performed

- No Production DDL or DML.
- No migration applied and no migration ledger row inserted/updated/deleted.
- No Production grants, policies, functions, views, triggers, or tables changed.
- No Edge Function deployment or GitHub Pages publication.
- No PR merge.
- No paid feature or service enabled.
