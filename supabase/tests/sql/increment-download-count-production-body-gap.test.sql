-- psql is invoked with -v ON_ERROR_STOP=1 by the workflow.

-- Isolated reproduction of the exact current Production function body.
-- This intentionally proves the current authorization gap; it is NOT a
-- remediation test and must never be run against Production.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
END
$roles$;

CREATE TABLE public.download_files (
  id uuid PRIMARY KEY,
  published boolean NOT NULL DEFAULT true,
  download_count integer,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.download_files(id, published, download_count)
VALUES ('10000000-0000-4000-8000-000000000001', true, 0);

-- Body copied from pg_get_functiondef() in the linked Production project.
CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE public.download_files
  SET
    download_count = COALESCE(download_count, 0) + 1,
    updated_at = now()
  WHERE id = p_file_id
    AND published = true;
END;
$function$;

-- PostgreSQL's default function ACL includes PUBLIC EXECUTE.
SET ROLE anon;
SELECT public.increment_download_count('10000000-0000-4000-8000-000000000001');
RESET ROLE;

DO $confirm_gap$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'Expected to reproduce anonymous counter mutation';
  END IF;
END
$confirm_gap$;

SELECT 'CONFIRMED: exact Production body permits anon to increment a published file counter' AS result;


-- Proposed isolated remediation contract (NOT a Production migration).
-- Supabase auth.uid() is represented by the standard JWT-sub claim setting.
DO $auth_fixture$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$auth_fixture$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $auth$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$auth$;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  role text NOT NULL DEFAULT 'member'
);
CREATE TABLE public.visitor_accounts (
  id uuid PRIMARY KEY REFERENCES public.profiles(id),
  active boolean NOT NULL,
  is_active boolean NOT NULL
);
INSERT INTO public.profiles(id, role) VALUES
  ('20000000-0000-4000-8000-000000000002', 'visitor'),
  ('20000000-0000-4000-8000-000000000003', 'visitor'),
  ('20000000-0000-4000-8000-000000000004', 'member'),
  ('20000000-0000-4000-8000-000000000005', 'admin');
INSERT INTO public.visitor_accounts(id, active, is_active) VALUES
  ('20000000-0000-4000-8000-000000000002', true, true),
  ('20000000-0000-4000-8000-000000000003', false, false),
  -- Even matching flags must not grant the counter to a non-visitor profile.
  ('20000000-0000-4000-8000-000000000004', true, true);

CREATE SCHEMA IF NOT EXISTS private;
CREATE OR REPLACE FUNCTION private.maintenance_scope_is_active(p_scope text)
RETURNS boolean LANGUAGE sql STABLE AS $scope$
  SELECT false
$scope$;

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles AS p
     WHERE p.id = v_user_id AND p.role = 'admin'
  ) AND NOT EXISTS (
    SELECT 1
      FROM public.profiles AS p
      JOIN public.visitor_accounts AS va ON va.id = p.id
     WHERE p.id = v_user_id
       AND p.role = 'visitor'
       AND va.active IS TRUE
       AND va.is_active IS TRUE
  ) THEN
    RAISE EXCEPTION 'Active visitor account or administrator required'
      USING ERRCODE = '42501';
  END IF;

  IF private.maintenance_scope_is_active('downloads_app') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'downloads_app';
  END IF;

  UPDATE public.download_files
  SET download_count = COALESCE(download_count, 0) + 1,
      updated_at = now()
  WHERE id = p_file_id AND published = true;
END;
$function$;

REVOKE ALL ON FUNCTION public.increment_download_count(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.increment_download_count(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO authenticated;

DO $acl_contract$
BEGIN
  IF has_function_privilege('anon', 'public.increment_download_count(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must not have EXECUTE after hardening';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.increment_download_count(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must retain EXECUTE';
  END IF;
END
$acl_contract$;

-- Active visitor account is allowed.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
SELECT public.increment_download_count('10000000-0000-4000-8000-000000000001');
RESET ROLE;

DO $active_visitor_contract$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'Active visitor counter increment should succeed';
  END IF;
END
$active_visitor_contract$;

-- Disabled visitor and ordinary member are denied without counter mutation.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000003', false);
DO $disabled_visitor_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Disabled visitor unexpectedly incremented counter';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$disabled_visitor_denial$;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000004', false);
DO $ordinary_member_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Ordinary member unexpectedly incremented counter';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$ordinary_member_denial$;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000005', false);
SELECT public.increment_download_count('10000000-0000-4000-8000-000000000001');
RESET ROLE;

DO $authorized_roles_contract$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 3 THEN
    RAISE EXCEPTION 'Only active visitor and admin increments should succeed';
  END IF;
END
$authorized_roles_contract$;

-- Anonymous role cannot execute the function after the proposed ACL change.
SET ROLE anon;
DO $anon_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'anon unexpectedly executed increment_download_count';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$anon_denial$;
RESET ROLE;

SELECT 'PASS: proposed auth guard and ACL deny anon while authenticated succeeds' AS result;
