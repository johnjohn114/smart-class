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

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.download_files
  SET
    download_count = COALESCE(download_count, 0) + 1,
    updated_at = now()
  WHERE id = p_file_id
    AND published = true;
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

-- Authenticated users with a valid subject may increment the counter.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
SELECT public.increment_download_count('10000000-0000-4000-8000-000000000001');
RESET ROLE;

DO $authenticated_contract$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'Authenticated counter increment should succeed';
  END IF;
END
$authenticated_contract$;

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
