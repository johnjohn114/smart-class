-- Disposable PostgreSQL regression test for the full public schema baseline.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE TABLE auth.users (
  id uuid PRIMARY KEY,
  email text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated, service_role;

\ir ../../migrations/20261030000000_public_schema_baseline.sql

DO $baseline_assertions$
DECLARE
  app_tables integer;
  rls_tables integer;
  policies integer;
  functions integer;
  triggers integer;
  indexes integer;
BEGIN
  SELECT count(*) INTO app_tables
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relkind='r';
  SELECT count(*) INTO rls_tables
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relkind='r' AND c.relrowsecurity;
  SELECT count(*) INTO policies
  FROM pg_policy p JOIN pg_class c ON c.oid=p.polrelid
  JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public';
  SELECT count(*) INTO functions
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.prokind='f';
  SELECT count(*) INTO triggers
  FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
  JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND NOT t.tgisinternal;
  SELECT count(*) INTO indexes FROM pg_indexes WHERE schemaname='public';

  IF app_tables <> 44 THEN RAISE EXCEPTION 'Expected 44 public tables, got %', app_tables; END IF;
  IF rls_tables <> 44 THEN RAISE EXCEPTION 'Expected RLS enabled on 44 tables, got %', rls_tables; END IF;
  IF policies <> 98 THEN RAISE EXCEPTION 'Expected 98 public policies, got %', policies; END IF;
  IF functions <> 38 THEN RAISE EXCEPTION 'Expected 38 public functions, got %', functions; END IF;
  IF triggers <> 7 THEN RAISE EXCEPTION 'Expected 7 public triggers, got %', triggers; END IF;
  IF indexes <> 109 THEN RAISE EXCEPTION 'Expected 109 public indexes, got %', indexes; END IF;
  IF has_function_privilege('anon','public.is_admin()','EXECUTE') THEN
    RAISE EXCEPTION 'anon unexpectedly has EXECUTE on is_admin()';
  END IF;
  IF NOT has_function_privilege('authenticated','public.is_admin()','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must have EXECUTE on is_admin()';
  END IF;
END
$baseline_assertions$;

INSERT INTO auth.users(id,email) VALUES
 ('10000000-0000-4000-8000-000000000001','member@example.test'),
 ('10000000-0000-4000-8000-000000000002','admin@example.test');

INSERT INTO public.profiles(id,role) VALUES
 ('10000000-0000-4000-8000-000000000001','visitor'),
 ('10000000-0000-4000-8000-000000000002','admin');

DO $profile_assertions$
DECLARE
  member_row public.profiles%ROWTYPE;
BEGIN
  SELECT * INTO member_row FROM public.profiles
  WHERE id='10000000-0000-4000-8000-000000000001';
  IF member_row.member_no <> 1 THEN
    RAISE EXCEPTION 'Expected first member number 1, got %', member_row.member_no;
  END IF;
  IF member_row.nickname <> 'member' THEN
    RAISE EXCEPTION 'Expected nickname from email prefix, got %', member_row.nickname;
  END IF;
  IF public.is_admin() IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'is_admin() must be false without an authenticated admin JWT';
  END IF;
END
$profile_assertions$;

SET request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
SET ROLE authenticated;
DO $member_permissions$
BEGIN
  UPDATE public.profiles SET nickname='Updated nickname'
  WHERE id='10000000-0000-4000-8000-000000000001';
  IF NOT FOUND THEN RAISE EXCEPTION 'Member could not update own nickname'; END IF;

  BEGIN
    UPDATE public.profiles SET role='admin'
    WHERE id='10000000-0000-4000-8000-000000000001';
    RAISE EXCEPTION 'Member unexpectedly changed own role';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'Member unexpectedly changed own role' THEN RAISE; END IF;
    IF SQLERRM <> 'You are not allowed to modify protected profile fields.' THEN RAISE; END IF;
  END;

  BEGIN
    UPDATE public.profiles SET growth_points=99
    WHERE id='10000000-0000-4000-8000-000000000001';
    RAISE EXCEPTION 'Member unexpectedly changed growth points';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'Member unexpectedly changed growth points' THEN RAISE; END IF;
    IF SQLERRM <> 'You are not allowed to modify protected profile fields.' THEN RAISE; END IF;
  END;
END
$member_permissions$;
RESET ROLE;

SET request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
SET ROLE authenticated;
DO $admin_check$
BEGIN
  IF public.is_admin() IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Admin JWT was not recognized by is_admin()';
  END IF;
END
$admin_check$;
RESET ROLE;

SELECT 'public schema baseline integration tests passed' AS result;
