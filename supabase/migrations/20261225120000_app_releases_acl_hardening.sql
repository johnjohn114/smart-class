-- Forward-only least-privilege repair for the live app_releases table.
-- Preserve the table, rows, constraints, indexes, triggers and existing RLS policies.
-- service_role is intentionally untouched pending a separate dependency review.

DO $$
BEGIN
  IF to_regclass('public.app_releases') IS NULL THEN
    RAISE EXCEPTION 'public.app_releases must exist before ACL hardening';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN
    RAISE EXCEPTION 'Supabase client roles anon and authenticated must exist';
  END IF;
END
$$;

-- Remove table-level grants, including any inherited PUBLIC grant, before
-- restoring only the operations required by the public release center/admin UI.
REVOKE ALL PRIVILEGES ON TABLE public.app_releases FROM PUBLIC, anon, authenticated;

-- Remove independent column-level grants as well; table-level REVOKE does not
-- clear privileges that may have been granted on individual columns.
REVOKE ALL PRIVILEGES (
  id,
  version_code,
  version_name,
  release_notes,
  apk_url,
  published,
  created_at,
  published_at,
  created_by
) ON TABLE public.app_releases FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE public.app_releases TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON TABLE public.app_releases TO authenticated;
