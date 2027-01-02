-- psql is invoked with -v ON_ERROR_STOP=1 by the workflow.

-- Isolated reproduction of the exact current Production function body.
-- This intentionally proves the current authorization gap; it is NOT a
-- remediation test and must never be run against Production.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='service_role') THEN
    CREATE ROLE service_role NOLOGIN;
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

-- Create the auth/profile fixtures required by the candidate forward migration.
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private AUTHORIZATION postgres;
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
  ('20000000-0000-4000-8000-000000000005', 'admin'),
  ('20000000-0000-4000-8000-000000000006', 'visitor'),
  ('20000000-0000-4000-8000-000000000007', 'visitor');
INSERT INTO public.visitor_accounts(id, active, is_active) VALUES
  ('20000000-0000-4000-8000-000000000002', true, true),
  ('20000000-0000-4000-8000-000000000003', false, false),
  ('20000000-0000-4000-8000-000000000004', true, true),
  ('20000000-0000-4000-8000-000000000006', true, false),
  ('20000000-0000-4000-8000-000000000007', false, true);

-- The helper is intentionally absent at install time. The RPC must install
-- safely, then fail closed without mutating counters until the maintenance
-- subsystem is installed.
\ir ../../migrations/202701020001_increment_download_count_auth_guard.sql

DO $missing_guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    WHERE p.oid = 'public.increment_download_count(uuid)'::regprocedure
      AND pg_get_userbyid(p.proowner) = 'postgres'
      AND p.prosecdef IS TRUE
      AND p.proconfig @> ARRAY['search_path=""']
  ) THEN
    RAISE EXCEPTION 'RPC must be SECURITY DEFINER, postgres-owned and use an empty search_path';
  END IF;
END
$missing_guard$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
DO $guard_unavailable$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'RPC unexpectedly succeeded without maintenance helper';
  EXCEPTION WHEN SQLSTATE '55000' THEN
    IF SQLERRM <> 'MAINTENANCE_GUARD_UNAVAILABLE' THEN RAISE; END IF;
  END;
END
$guard_unavailable$;
RESET ROLE;

DO $no_mutation_without_guard$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'Missing maintenance helper must not permit counter mutation';
  END IF;
END
$no_mutation_without_guard$;

-- Install the trusted helper as postgres with the same security contract as
-- the maintenance subsystem. Direct client EXECUTE remains revoked.
CREATE OR REPLACE FUNCTION private.maintenance_scope_is_active(p_scope text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $maintenance$
  SELECT CASE
    WHEN pg_catalog.current_setting('test.maintenance_downloads_app', true) = 'null' THEN NULL
    ELSE p_scope = 'downloads_app'
      AND COALESCE(pg_catalog.current_setting('test.maintenance_downloads_app', true), 'off') = 'on'
  END
$maintenance$;
REVOKE ALL ON FUNCTION private.maintenance_scope_is_active(text)
  FROM PUBLIC, anon, authenticated, service_role;

DO $helper_acl$
BEGIN
  IF has_function_privilege('postgres', 'private.maintenance_scope_is_active(text)', 'EXECUTE') IS NOT TRUE THEN
    RAISE EXCEPTION 'postgres must execute the maintenance helper';
  END IF;
  IF has_function_privilege('anon', 'private.maintenance_scope_is_active(text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'private.maintenance_scope_is_active(text)', 'EXECUTE')
     OR has_function_privilege('service_role', 'private.maintenance_scope_is_active(text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Client and service roles must not directly execute the maintenance helper';
  END IF;
END
$helper_acl$;

DO $rpc_acl$
BEGIN
  IF has_function_privilege('anon', 'public.increment_download_count(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must not have EXECUTE after hardening';
  END IF;
  IF has_function_privilege('service_role', 'public.increment_download_count(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must not have EXECUTE after hardening';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.increment_download_count(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must retain EXECUTE for in-function role validation';
  END IF;
END
$rpc_acl$;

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

-- Disabled visitor, mismatched visitor flags and ordinary member are denied.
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

SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000006', false);
DO $mismatched_active_flag_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Visitor with active=true/is_active=false unexpectedly incremented counter';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$mismatched_active_flag_denial$;

SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000007', false);
DO $mismatched_inactive_flag_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Visitor with active=false/is_active=true unexpectedly incremented counter';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$mismatched_inactive_flag_denial$;

SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
SELECT set_config('test.maintenance_downloads_app', 'on', false);
DO $maintenance_block$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'Active downloads maintenance unexpectedly allowed counter increment';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    IF SQLERRM <> 'MAINTENANCE_ACTIVE' THEN RAISE; END IF;
  END;
END
$maintenance_block$;
RESET ROLE;

DO $maintenance_no_mutation$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'Maintenance-blocked counter call changed the count';
  END IF;
END
$maintenance_no_mutation$;

-- A NULL maintenance-helper result is not proof that maintenance is inactive.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
SELECT set_config('test.maintenance_downloads_app', 'null', false);
DO $maintenance_null_block$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'NULL maintenance state unexpectedly allowed counter increment';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    IF SQLERRM <> 'MAINTENANCE_ACTIVE' THEN RAISE; END IF;
  END;
END
$maintenance_null_block$;
RESET ROLE;

DO $maintenance_null_no_mutation$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 2 THEN
    RAISE EXCEPTION 'NULL maintenance state must not change the counter';
  END IF;
END
$maintenance_null_no_mutation$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000005', false);
SELECT set_config('test.maintenance_downloads_app', 'off', false);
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

SET ROLE anon;
DO $anon_denial$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'anon unexpectedly executed increment_download_count';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$anon_denial$;
RESET ROLE;

SELECT 'PASS: missing guard fails closed; only active visitors and administrators can increment download counts' AS result;
