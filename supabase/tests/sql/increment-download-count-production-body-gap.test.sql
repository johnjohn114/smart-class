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
