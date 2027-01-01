-- Disposable PostgreSQL fixture for app_releases ACL and RLS tests.
\set ON_ERROR_STOP on

CREATE EXTENSION IF NOT EXISTS pgcrypto;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticator') THEN
    CREATE ROLE authenticator NOINHERIT LOGIN PASSWORD 'authenticator';
  END IF;
END
$roles$;

ALTER ROLE authenticator LOGIN NOINHERIT PASSWORD 'authenticator';
GRANT anon, authenticated TO authenticator;

CREATE SCHEMA auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(COALESCE(
    NULLIF(current_setting('request.jwt.claims', true), '')::jsonb->>'sub',
    NULLIF(current_setting('request.jwt.claim.sub', true), '')
  ), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
REVOKE ALL ON FUNCTION auth.uid() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  role text NOT NULL CHECK (role IN ('admin', 'visitor'))
);

GRANT SELECT ON TABLE public.profiles TO authenticated;

CREATE TABLE public.app_releases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  version_code integer NOT NULL UNIQUE CHECK (version_code > 0),
  version_name text NOT NULL,
  release_notes text NOT NULL DEFAULT '',
  apk_url text NOT NULL,
  published boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  published_at timestamptz,
  created_by uuid
);

ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Public can read published app releases"
  ON public.app_releases FOR SELECT TO anon, authenticated
  USING (published = true);

CREATE POLICY "Admins can read all app releases"
  ON public.app_releases FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  );

CREATE POLICY "Admins can insert app releases"
  ON public.app_releases FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
    AND (created_by IS NULL OR created_by = auth.uid())
  );

CREATE POLICY "Admins can update app releases"
  ON public.app_releases FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  );

CREATE POLICY "Admins can delete app releases"
  ON public.app_releases FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid() AND p.role = 'admin')
  );

-- Reproduce the excessive client ACL observed in the read-only production audit.
GRANT ALL PRIVILEGES ON TABLE public.app_releases TO anon, authenticated;

-- Seed independent PUBLIC and column-level grants as well. These must be
-- cleared by the forward migration, not merely hidden by table-level REVOKE.
GRANT ALL PRIVILEGES ON TABLE public.app_releases TO PUBLIC;
GRANT INSERT (version_code) ON TABLE public.app_releases TO PUBLIC;
GRANT UPDATE (version_name) ON TABLE public.app_releases TO anon;
GRANT SELECT (release_notes) ON TABLE public.app_releases TO authenticated;

INSERT INTO public.profiles (id, role) VALUES
  ('00000000-0000-4000-8000-000000000001', 'admin'),
  ('00000000-0000-4000-8000-000000000002', 'visitor');

INSERT INTO public.app_releases
  (version_code, version_name, release_notes, apk_url, published)
VALUES
  (100, 'Published test release', 'Public release notes', 'https://example.invalid/app-100.apk', true),
  (99, 'Draft test release', 'Private draft notes', 'https://example.invalid/app-99.apk', false);

-- Deliberately do not grant table access to authenticator directly. PostgREST
-- switches to anon/authenticated after validating the JWT role claim.
