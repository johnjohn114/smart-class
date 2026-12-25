# Canonical migration inventory and forward plan — 2026-12-23

Status: **branch-only planning artifact. No production migration, history repair, or schema change is authorized by this document.**

Baseline branch SHA reviewed: `ed252f1aec256abd8401e644a492ff667d1fccbe`  
Legacy migration archived outside active path in commit `ba0645fc6dac37257be5a880b662ccec69e06a36`  
Supabase project ref: `fsoowongtavlsrwvzbze`

Related audit: `docs/migration-baseline-reconciliation-audit-2026-12-23.md`

## 1. Current canonical baseline

The hosted Supabase migration history contains four applied versions. These are the only versions currently confirmed as recorded in `supabase_migrations.schema_migrations`:

| Version | Name | Baseline status |
| --- | --- | --- |
| `20261201193143` | `fix_profile_growth_protection` | Recorded in hosted history |
| `20261202003649` | `growth_reward_admin_null_guard` | Recorded in hosted history |
| `20261215225411` | `visitor_account_self_read_policy` | Recorded in hosted history |
| `20261219222100` | `activity_leaderboard_privacy_hardening` | Recorded in hosted history |

Do not infer that any other repository migration was applied merely because its SQL file exists or because some of its objects exist.

## 2. Repository migration inventory

| Repository file | Observed live state | Proposed disposition |
| --- | --- | --- |
| `202610310001_app_releases.sql` | Live table columns, constraints and named policies strongly match this variant. | Treat as an out-of-band-applied candidate. Complete grants/indexes/full definition comparison before any history reconciliation. |
| `20261031_app_releases.sql` | Alternative `is_latest` column/helper/policy design not found in inspected live snapshot. | Do not apply. Mark as superseded/conflicting after application-code reference review; keep historical copy outside active migration directory. |
| `26.11.3_calendar_fields.sql` | Four event-date columns, two named checks and calendar partial index match live schema. | Treat as out-of-band-applied candidate. Verify all SQL effects, then plan a timestamped baseline/history disposition; never replay blindly. |
| `202611160001_growth_function_authorization_hardening.sql` | Expected complete default-ACL effects absent; selected functions may have separate hardening. | Do not mark applied. Reconcile function-by-function against live source, owner, search_path and effective grants. |
| `202611170001_default_privileges_and_trigger_hardening.sql` | Broad schema-specific defaults remain; expected global defaults are absent. | Do not mark applied. Build a new least-privilege plan from actual live ACLs; evaluate public and storage separately. |
| `20261117121103_maintenance_system_initial.sql` | Six maintenance tables absent. Older six-table private-schema implementation with five public invoker RPCs and no private SECURITY DEFINER implementations. | Archived at `supabase/archive/migrations/20261117121103_maintenance_system_initial.sql`; removed from active migration path and retained for legacy regression testing only. |
| `202612120001_visitor_account_disable_enable.sql` | Partial overlap only: `is_active` and `visitor_self_read_active` exist, but required consistency check/helper/restrictive policies are absent. | Do not mark applied. Design a forward-only completion migration after tracing the origin of the partial objects. |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | Prerequisite helper absent; nine target SECURITY DEFINER RPCs lack expected guard. | Blocked by visitor guard prerequisite. Do not apply before a complete dependency migration is tested. |

The four hosted-history entries above should remain the recorded baseline until each untracked file has a documented, evidence-backed disposition.

## 3. Maintenance architecture decision

There are two distinct historical maintenance designs and they must not be combined:

- Earlier `v26.11.7_maintenance_migration_review.sql` notes describe four tables (`maintenance_state`, `maintenance_events`, `maintenance_scopes`, `maintenance_audit_logs`) and backend `service_role` table grants. That artifact also identifies required application invariants: whole-site/seven-scope consistency, overlapping schedule conflict handling, and server-side administrator revalidation.
- The current branch's `maintenance-private-schema-rpc-draft-v0.1.sql` defines six `private.maintenance_*` tables, private SECURITY DEFINER implementations and public SECURITY INVOKER wrappers, with the private schema kept out of PostgREST exposed schemas.

The distinction is important: the old four-table SQL is a separate historical artifact, not the repository file `supabase/migrations/20261117121103_maintenance_system_initial.sql`. That repository migration also creates six `private.maintenance_*` tables, but its function inventory is different: five public `SECURITY INVOKER` RPCs directly access the private tables, whereas the newer draft adds four private `SECURITY DEFINER` implementations behind public invoker wrappers. The migration file is therefore an older six-table implementation, not the four-table design and not equivalent to the current draft. It remains unrecorded and blocked; this patch does not move or delete it.

These are not interchangeable schemas or permission models. The current branch draft is the candidate design under review; the older four-table SQL is historical context, not an additional migration to apply. Before formalizing the current draft, explicitly map all user-visible requirements and confirm the newer design preserves the required audit protections, least-privilege backend access, global maintenance consistency, overlap handling, and administrator revalidation.

## 4. Required forward-only work sequence

1. **Complete CI for the audit commit.** Confirm all three jobs pass for the exact audited SHA. CI success is necessary but not a substitute for production schema comparison.
2. **Resolve app-release variant.** Search frontend/backend references and compare every column, constraint, index, policy, trigger, grant and function dependency. Select one canonical design.
3. **Resolve calendar baseline.** Compare the entire historical SQL with live columns, constraints, indexes, grants, comments and dependent application queries. Decide whether to retain an out-of-band baseline record or create a safe history-reconciliation plan.
4. **Resolve visitor-account partial state.** Trace who created `is_active` and `visitor_self_read_active`; design a forward-only migration for missing helper/constraint/policies; test all nine SECURITY DEFINER RPCs and member/admin/visitor behavior.
5. **Resolve growth/default ACL state.** Build a function-by-function inventory including signature, owner, SECURITY DEFINER flag, volatility, fixed search_path, effective EXECUTE ACL and caller roles. Audit schema-specific defaults in public and storage separately.
6. **Freeze maintenance API contract.** Compare the earlier four-table requirements with the current six-table private-RPC draft. Do not create the formal migration until the contract and tests cover state consistency, schedule overlap, admin verification, audit immutability limits, idempotency and private data non-leakage.
7. **Create new timestamped forward migrations only.** Each should represent a deliberate forward change from the live baseline. Do not replay out-of-band SQL just to populate history.
8. **Repair migration history last.** Use `migration repair` only after proving a file's complete effects already exist and the canonical file/version is stable. Never use history repair to conceal partial application or a schema mismatch.

## 5. Stop conditions

Stop and request review if:
- A live object differs from the audited baseline.
- An untracked SQL file has partial effects that cannot be attributed confidently.
- A migration drops/recreates existing functions, tables, policies or grants without a dependency-aware plan.
- A proposed global ACL change could affect unrelated public/storage APIs.
- A private schema object would become reachable through PostgREST.
- CI is queued, failing, stale, or tests a different SHA.
- A change requires production SQL, Supabase Dashboard settings, Edge Function deployment, or migration-history repair without separate explicit approval.

## 6. Release boundary

This inventory is not a migration script. It does not authorize `db push`, SQL Editor execution, `migration repair`, production settings changes, Edge Function deployment, or merge. Each production action requires a separate explicit approval after the relevant forward plan is reviewed.
