-- Forward-only authorization repair for the download counter RPC.
-- The maintenance subsystem is not installed in every environment yet.
-- Until its trusted helper exists, this RPC fails closed for counter updates;
-- the frontend may still continue the actual file download after logging a warning.
-- This migration changes no rows or table ACLs.

BEGIN;

DO $preflight$
DECLARE
  v_function_owner name;
  v_private_owner name;
  v_helper_oid oid := pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)');
BEGIN
  IF pg_catalog.to_regprocedure('public.increment_download_count(uuid)') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: public.increment_download_count(uuid) is required';
  END IF;
  IF pg_catalog.to_regclass('public.download_files') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL
     OR pg_catalog.to_regclass('public.visitor_accounts') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: download_files, profiles, and visitor_accounts are required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.download_files'::regclass
      AND attname = 'published' AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.download_files'::regclass
      AND attname = 'download_count' AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.download_files'::regclass
      AND attname = 'updated_at' AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.profiles'::regclass
      AND attname = 'role' AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.visitor_accounts'::regclass
      AND attname = 'active' AND NOT attisdropped
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_attribute
    WHERE attrelid = 'public.visitor_accounts'::regclass
      AND attname = 'is_active' AND NOT attisdropped
  ) THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: expected authorization/counter columns are missing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'service_role')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'postgres') THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: expected Supabase roles are required';
  END IF;

  SELECT pg_catalog.pg_get_userbyid(p.proowner)
    INTO v_function_owner
    FROM pg_catalog.pg_proc p
   WHERE p.oid = pg_catalog.to_regprocedure('public.increment_download_count(uuid)');
  IF v_function_owner <> 'postgres' THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: increment_download_count owner must be postgres';
  END IF;

  SELECT pg_catalog.pg_get_userbyid(n.nspowner)
    INTO v_private_owner
    FROM pg_catalog.pg_namespace n
   WHERE n.nspname = 'private';
  IF v_private_owner IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: private schema must exist and be owned by postgres';
  END IF;

  -- If the maintenance helper is already installed, require its exact
  -- SECURITY DEFINER/owner/search_path/ACL contract before depending on it.
  IF v_helper_oid IS NOT NULL AND NOT EXISTS (
    SELECT 1
      FROM pg_catalog.pg_proc p
     WHERE p.oid = v_helper_oid
       AND pg_catalog.pg_get_userbyid(p.proowner) = 'postgres'
       AND p.prosecdef IS TRUE
       AND p.proconfig @> ARRAY['search_path=""']
       AND pg_catalog.pg_get_function_result(p.oid) = 'boolean'
       AND pg_catalog.has_function_privilege('postgres', p.oid, 'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
       AND NOT pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ) THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: maintenance helper security contract differs';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_maintenance_active boolean;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1
      FROM public.profiles AS p
     WHERE p.id = v_user_id
       AND p.role = 'admin'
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

  -- Use dynamic SQL so the RPC can be installed before the separate
  -- maintenance subsystem migration. Missing helper => fail closed.
  IF pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)') IS NULL THEN
    RAISE EXCEPTION USING
      ERRCODE = '55000',
      MESSAGE = 'MAINTENANCE_GUARD_UNAVAILABLE',
      DETAIL = 'downloads_app';
  END IF;

  EXECUTE 'SELECT private.maintenance_scope_is_active($1)'
     INTO v_maintenance_active
    USING 'downloads_app';

  -- Only an explicit FALSE means maintenance is inactive. TRUE or NULL
  -- must block the counter update (fail closed).
  IF v_maintenance_active IS DISTINCT FROM FALSE THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'downloads_app';
  END IF;

  UPDATE public.download_files
     SET download_count = COALESCE(download_count, 0) + 1,
         updated_at = pg_catalog.now()
   WHERE id = p_file_id
     AND published IS TRUE;
END;
$function$;

-- The counter is a user-facing RPC, not a service-role maintenance endpoint.
REVOKE ALL ON FUNCTION public.increment_download_count(uuid)
  FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid)
  TO authenticated;

COMMIT;
