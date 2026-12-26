# Maintenance RPC pre-deployment security checklist

Scope: review only. This document does not authorize applying SQL, changing Supabase settings, deploying, or merging.

## Database draft preconditions and automated checks

- Apply only in an isolated/test database first.
- The draft now fails closed unless `current_user = 'postgres'`; this makes the owner of the SECURITY DEFINER helpers predictable.
- Confirm the maintenance tables and SECURITY DEFINER implementation functions are owned by `postgres`.
- Confirm the private schema grants only the required `USAGE` to client roles and does not grant `CREATE`.
- Confirm anon/authenticated have no direct INSERT, UPDATE, or DELETE privileges on maintenance tables.
- Confirm RLS is enabled on every maintenance table and policies match the intended public/admin access model.
- Confirm default privileges for objects created by postgres in schema private revoke table privileges and function EXECUTE from PUBLIC, anon, and authenticated.
- The postgres function-default EXECUTE revoke is global and removes the global/PUBLIC default for future postgres-created functions. Schema-specific defaults are additive and remain in effect: the live project has separate anon/authenticated/service_role function defaults in `public` and `storage`. This draft does not revoke those; audit them separately. The `private`-schema REVOKE below addresses private-specific defaults. Existing function ACLs are not changed.
- Confirm every SECURITY DEFINER function has a fixed empty search_path, schema-qualified object references, explicit authentication/administrator checks, and narrowly scoped EXECUTE grants.
- Confirm public RPC wrappers are SECURITY INVOKER and their EXECUTE grants match the intended public/admin audience.
- Preserve the pre-existing `private.activity_public_leaderboard_rows()` function and its reviewed security properties.

## Supabase Dashboard checks required before any production rollout

1. Open the project's Data API / API Settings page.
2. Verify `private` is NOT included in Exposed schemas. Keep it excluded.
3. Verify only intended schemas (normally `public` and any explicitly required API schemas) are exposed.
4. Verify client roles do not have CREATE on `private`.
5. Review the SQL role/ownership results in the target project before applying anything. The draft intentionally aborts if run as a role other than postgres.
6. Do not proceed if the dashboard setting, role ownership, or grants cannot be verified.

## Release gate

- Passing isolated SQL tests and CI does not prove the hosted Data API Exposed schemas setting.
- Re-run CI after the final code or test change, and confirm the successful workflow run's head SHA exactly matches the latest maintenance-branch commit.
- Do not apply this draft to production, deploy, or merge until the dashboard checks above and a final production read-only permission/owner audit have been completed and explicitly approved.
