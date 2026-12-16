# Production migration reconciliation plan (updated 2026-12-16)

> **Status: HOLD — planning only.** This document does not authorize SQL execution, migration-history edits, deployment, PR merge, or GitHub Pages publication. The current work remains confined to PR #60 and disposable CI databases.

## 1. Current known state

Evidence collected in the preceding read-only review:

- The latest read-only Production application migration ledger contains three entries:
  - `20261201193143 fix_profile_growth_protection`
  - `20261202003649 growth_reward_admin_null_guard`
  - `20261215225411 visitor_account_self_read_policy` (repository file: `202612150001_visitor_account_self_read_policy.sql`; filename/version difference is intentional evidence, not a reason to rewrite the ledger).
- The visitor self-read policy is present alongside the admin-read policy. It allows authenticated visitors to SELECT their own `visitor_accounts` row using `id = (SELECT auth.uid())`; it is row-limited, not column-limited. Four existing visitor accounts were verified enabled, and the user confirmed visitor login/permissions worked after application.
- Latest read-only catalog refresh on 2026-12-16: 44 public tables, all 44 with RLS enabled, 99 public policies, 38 public functions, and 36 SECURITY DEFINER functions. The `private` schema and `public.activity_public_leaderboard` are absent; `activity_member_stats` still lacks `security_invoker=true`.
- The production schema already contains many objects represented by repository SQL files that do not have matching ledger entries. A filename or matching object definition is not proof that a migration ran.
- The public schema baseline migration `supabase/migrations/20261030000000_public_schema_baseline.sql` is a structural snapshot, not a safe first migration for the already-populated production database.
- The baseline replay succeeds in a clean disposable PostgreSQL 17 database. This proves replayability in that test environment only; it does not prove that applying the baseline to Production is safe.
- Before this documentation refresh, PR #60 head `eb389b250eee46971df2eb4787346c2f63805e13` had two successful workflows:
  - Migration Replay Baseline Audit
  - Maintenance Edge Function Checks
- This documentation refresh creates a new head commit. CI must be checked again on the resulting latest head before merge; the earlier green runs do not certify the new commit.
- PR #60 remains open and unmerged. No Production SQL has been executed as part of this work.

These observations must be refreshed from Production before any release decision. Do not treat this document as a substitute for a fresh inventory.

## 2. Non-negotiable safeguards

1. Never run `supabase db push` against the current Production project while the migration history is incomplete.
2. Never apply the full public-schema baseline to the existing populated Production schema.
3. Never insert fabricated migration-history rows or mark a migration as applied merely because its objects appear to exist.
4. Never drop/recreate existing tables, views, functions, policies, triggers, indexes, or sequences to make the baseline replay.
5. Do not assume an object is safe to recreate or rerun because its SQL contains `IF NOT EXISTS`; that clause does not reconcile differing definitions, ACLs, policies, or constraints.
6. Keep all rehearsal and automated tests on disposable PostgreSQL or a separate staging project.
7. Obtain a separate, explicit Production release authorization before any Production SQL, migration-history change, Edge Function deployment, or website release.

## 3. Reconciliation workflow

### Phase A — Freeze and preserve evidence (read-only)

- Confirm the target Supabase project reference and environment.
- Capture a fresh schema-only inventory of Production: tables/columns/types/defaults, constraints, indexes, views, functions and definitions, function owners/ACLs, RLS flags/policies, triggers, sequences, grants/default privileges, extensions, and schemas.
- Capture the actual application migration ledger and identify the mechanism that owns it. Distinguish the app migration ledger from Supabase Auth, Realtime, and Storage internal migration tables.
- Export/retain a verified backup or provider-supported recovery point before any future change. Confirm restoration procedure and recovery expectations.
- Store timestamped, access-controlled evidence. Do not export user data rows for this schema reconciliation.

**Exit condition:** fresh inventory and migration-history evidence are complete, internally consistent, and tied to the exact Production project.

### Phase B — Build an evidence-based migration map

For every repository SQL file, record:

| Field | Required evidence |
|---|---|
| Migration identity | Exact filename/version and Git commit |
| Intended changes | Objects, definitions, ACLs, data changes |
| Production state | Present, absent, different, or unknown |
| Execution evidence | Authoritative ledger record, deployment log, or other verified audit evidence |
| Compatibility | Dependent frontend, Edge Functions, RPC callers, triggers, and policies |
| Replay safety | Tested on a disposable database with Production-like starting state |
| Recovery | Tested rollback or forward-fix plan; identify irreversible changes |
| Decision | Already applied / not applied / partially applied / conflicting / unknown |

Do not infer execution history from object similarity alone. If evidence is insufficient, classify the migration as **unknown** and do not replay it.

### Phase C — Separate baseline adoption from future migrations

- Treat the baseline as a reference snapshot for reconstructing a clean database, not as a Production upgrade script.
- For an already-populated Production database, design a separate, reviewed baseline-adoption procedure only after Phase A and B are complete.
- Any baseline adoption must be rehearsed against a disposable clone with the same starting schema and migration ledger behavior.
- Preserve existing object OIDs/dependencies where practical; avoid destructive replacement.
- Keep historical migrations immutable. Resolve duplicate/conflicting migration files through documented supersession or archive decisions, not by rewriting history.
- Do not fabricate historical ledger entries. If the migration tool requires a baseline marker, use only its documented baseline/adoption mechanism after explicit review and proof that the represented state matches.

### Phase D — Stage and release individual changes

- Apply only one reviewed, dependency-ordered change set at a time to staging.
- Run SQL integration tests, RLS/ACL checks, PostgREST schema exposure checks, Edge Function tests, and frontend contract tests.
- Confirm backup/recovery readiness and a tested rollback or forward-fix path.
- Prepare a release sequence that accounts for database/API dependencies before publishing frontend code.
- Obtain separate approval for each Production change set. Monitor logs and key user flows after release.

## 4. Current release blockers

- Migration history and object provenance are not fully reconciled.
- The baseline must not be pushed onto the populated Production schema.
- The leaderboard privacy migration in PR #60 has passed isolated CI, but it has not been applied to Production.
- The public leaderboard view must be checked against the actual PostgREST exposed-schema configuration in the target project. The repository's `supabase/config.toml` does not itself establish the live project's exposed-schema setting.
- The live Production schema, grants, migration ledger, and dependency state must be refreshed immediately before preparing a release.

## 5. Explicitly out of scope

Until separately authorized, do not:

- merge PR #60;
- execute SQL against Supabase Production;
- change Production migration history;
- deploy Supabase migrations or Edge Functions;
- publish/deploy the website;
- purchase or enable paid services.

## 6. Next safe action

1. Re-run the required CI workflows against the latest PR #60 head after these documentation updates.
2. Continue the migration-by-migration provenance map; the three-entry ledger is now confirmed, but many schema objects still lack matching ledger identities.
3. Confirm the live Supabase Data API exposed-schema setting in the Dashboard; repository configuration is not proof of the live setting.
4. Keep the baseline and leaderboard migration confined to PR/CI until a separately reviewed Production adoption/release plan is approved.
