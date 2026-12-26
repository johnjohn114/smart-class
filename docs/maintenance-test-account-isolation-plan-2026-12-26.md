# Maintenance test-account isolation plan (2026-12-26)

## Confirmed existing account

The existing designated test account is the active visitor account whose profile nickname is `test` (created 2026-09-04). This is the pre-existing account the project owner confirmed. The separate temporary `functiontest@gmail.com` account is not this account and must not be repurposed.

Do not place the account email, Auth UUID, password, or tokens in source control or client-side code.

## Authorization rules

1. Administrators may enter the maintenance test area and manage test fixtures.
2. Only the single designated existing test account may enter the test-member flow.
3. Ordinary visitor accounts and ordinary members must not enter the test-member flow.
4. The designated test account remains a visitor; it does not gain administrator permissions or administrator RPC access.
5. Test registration, waitlist, and check-in must use isolated test records only.
6. No test operation may insert, update, or delete rows in the formal `competition_registrations`, `competition_waitlist`, or `competition_attendance` tables.
7. During `events_competitions` maintenance, formal event operations remain blocked for everyone, including administrators. The designated test account may exercise the isolated test flow.

## Identity handling

- Do not identify the account by nickname at runtime. Nicknames are mutable and are not an authorization credential.
- Add a private, server-controlled allowlist keyed by the existing Auth user UUID.
- An administrator-only server function should designate or revoke the existing visitor account. It must verify that the target still exists in `public.visitor_accounts`, has `profiles.role = 'visitor'`, and has both `active` and `is_active` set to true.
- The account UUID must be obtained through the authenticated admin workflow and must not be hardcoded into a migration, browser bundle, or repository file.
- Authorization must use `auth.uid()` and the private allowlist, never `raw_user_meta_data`, a client-supplied email, or a client-supplied role.

## Data isolation

Use dedicated private test tables for test competitions, registrations, waitlist entries, and attendance. Test RPCs must write only to those tables. They must not accept production competition IDs or call production event RPCs as a fallback.

The test account may create or modify only its own test-member records. Administrators may create test fixtures and inspect/manage test records. All functions must validate the caller on the server and use a fixed empty `search_path` when SECURITY DEFINER is necessary.

## Required tests before this can be called complete

- The designated active test account can enter the test area.
- An ordinary visitor account is denied.
- An ordinary member account is denied.
- A disabled designated account is denied.
- The designated account cannot call admin-only maintenance or production event RPCs.
- Test registration, waitlist, and check-in create/update only private test rows.
- Counts and row snapshots for all three formal event tables remain unchanged after test flows.
- The formal event-table maintenance triggers continue blocking all writes, including administrator writes.
- Test RPCs fail closed if allowlist lookup or maintenance-state lookup fails.

## Release boundary

This is a branch-side implementation plan only. It does not change the Production database, activate the account, deploy Edge Functions, merge PR #74, or deploy the website. Those steps require separate explicit authorization after implementation and CI review.
