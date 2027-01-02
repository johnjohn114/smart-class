-- Forward-only authorization repair for the download counter RPC.
-- Apply only after confirming the live function/table definitions and reviewing
-- all trusted backend call sites. This migration changes no rows or table ACLs.

BEGIN;

DO $preflight$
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
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: Supabase anon/authenticated roles are required';
  END IF;
  IF pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: private.maintenance_scope_is_active(text) is required';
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

  IF private.maintenance_scope_is_active('downloads_app') THEN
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
