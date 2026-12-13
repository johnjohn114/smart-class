-- Disposable PostgreSQL regression test for the foundational profile migration.
\set ON_ERROR_STOP on
BEGIN;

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

\ir ../../migrations/20261030000100_profiles_foundation.sql

INSERT INTO auth.users(id,email) VALUES
 ('10000000-0000-4000-8000-000000000001','member@example.test'),
 ('10000000-0000-4000-8000-000000000002','admin@example.test');

-- Auth/service-owned provisioning creates profile rows.
INSERT INTO public.profiles(id,role) VALUES
 ('10000000-0000-4000-8000-000000000001','visitor'),
 ('10000000-0000-4000-8000-000000000002','admin');

DO $assert$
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
  IF NOT public.is_admin() IS FALSE THEN
    RAISE EXCEPTION 'is_admin() must be false without an authenticated admin JWT';
  END IF;
END
$assert$;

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

ROLLBACK;
