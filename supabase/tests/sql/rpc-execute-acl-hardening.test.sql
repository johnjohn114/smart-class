\set ON_ERROR_STOP on

-- Disposable PostgreSQL integration test for the 17 reviewed RPC EXECUTE ACLs.
-- This fixture is not a Supabase Production migration and must never be run there.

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

CREATE SCHEMA auth;
CREATE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated, service_role;

CREATE SCHEMA private AUTHORIZATION postgres;
CREATE FUNCTION private.maintenance_scope_is_active(p_scope text)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT false
$$;

CREATE TABLE public.download_files (
  id uuid PRIMARY KEY,
  published boolean NOT NULL DEFAULT true,
  download_count integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO public.download_files(id, published, download_count)
VALUES ('10000000-0000-4000-8000-000000000001', true, 0);

-- Minimal postgres-owned SECURITY DEFINER fixtures with the exact Production
-- signatures. The ACL draft preflight also requires a maintenance marker.
CREATE FUNCTION public.checkin_competition(uuid, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.join_competition_waitlist(uuid, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.complete_growth_task(text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.record_growth_activity() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.redeem_growth_reward(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.use_growth_coupon(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.create_cash_order(uuid, integer, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('store_support') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.close_my_support_ticket(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('store_support') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.increment_download_count(p_file_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'LOGIN_REQUIRED';
  END IF;
  IF private.maintenance_scope_is_active('downloads_app') THEN
    RAISE EXCEPTION 'MAINTENANCE_ACTIVE';
  END IF;
  UPDATE public.download_files
     SET download_count=download_count+1, updated_at=now()
   WHERE id=p_file_id AND published=true;
END $$;
CREATE FUNCTION public.admin_promote_competition_waitlist(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_settle_competition(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_mark_competition_member_attendance(uuid, uuid, text, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_grant_competition_reward(uuid, text, text, text, integer, uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('events_competitions') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_reset_growth_member(uuid, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_adjust_growth_points(uuid, integer, text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('membership_growth') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_upsert_video(jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('video_content') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;
CREATE FUNCTION public.admin_delete_video(uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF private.maintenance_scope_is_active('video_content') THEN RAISE EXCEPTION 'MAINTENANCE_ACTIVE'; END IF;
END $$;

-- Apply the exact ACL draft against disposable fixture functions only.
\ir ../../sql/rpc-execute-acl-hardening-draft-v0.1.sql

DO $verify_acl$
DECLARE
  target regprocedure;
  targets regprocedure[] := ARRAY[
    'public.checkin_competition(uuid,text)'::regprocedure,
    'public.join_competition_waitlist(uuid,text)'::regprocedure,
    'public.complete_growth_task(text)'::regprocedure,
    'public.record_growth_activity()'::regprocedure,
    'public.redeem_growth_reward(uuid)'::regprocedure,
    'public.use_growth_coupon(uuid)'::regprocedure,
    'public.create_cash_order(uuid,integer,text)'::regprocedure,
    'public.close_my_support_ticket(uuid)'::regprocedure,
    'public.increment_download_count(uuid)'::regprocedure,
    'public.admin_promote_competition_waitlist(uuid)'::regprocedure,
    'public.admin_settle_competition(uuid)'::regprocedure,
    'public.admin_mark_competition_member_attendance(uuid,uuid,text,text)'::regprocedure,
    'public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid)'::regprocedure,
    'public.admin_reset_growth_member(uuid,text)'::regprocedure,
    'public.admin_adjust_growth_points(uuid,integer,text)'::regprocedure,
    'public.admin_upsert_video(jsonb)'::regprocedure,
    'public.admin_delete_video(uuid)'::regprocedure
  ];
BEGIN
  IF cardinality(targets) <> 17 THEN RAISE EXCEPTION 'Expected exactly 17 RPC fixtures'; END IF;
  FOREACH target IN ARRAY targets LOOP
    IF has_function_privilege('anon', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'anon unexpectedly has EXECUTE on %', target;
    END IF;
    IF NOT has_function_privilege('authenticated', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated is missing EXECUTE on %', target;
    END IF;
    IF NOT has_function_privilege('service_role', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'service_role is missing EXECUTE on %', target;
    END IF;
    IF EXISTS (
      SELECT 1
      FROM pg_catalog.pg_proc p,
           LATERAL aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) a
      WHERE p.oid=target::oid AND a.grantee=0 AND a.privilege_type='EXECUTE'
    ) THEN
      RAISE EXCEPTION 'PUBLIC unexpectedly has EXECUTE on %', target;
    END IF;
  END LOOP;
END
$verify_acl$;

-- Verify that anon is denied by PostgreSQL itself, not just by a privilege query.
SET ROLE anon;
DO $anon_runtime$
BEGIN
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'TEST_FAILED: anon RPC invocation unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$anon_runtime$;
RESET ROLE;

-- Authenticated callers are granted EXECUTE, but the download counter still
-- rejects a missing identity in the function body.
SET ROLE authenticated;
DO $login_guard$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '', false);
  BEGIN
    PERFORM public.increment_download_count('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'TEST_FAILED: unauthenticated increment unexpectedly succeeded';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    IF SQLERRM <> 'LOGIN_REQUIRED' THEN RAISE; END IF;
  END;
END
$login_guard$;
RESET ROLE;

-- A signed-in member can increment a published file counter.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', false);
SELECT public.increment_download_count('10000000-0000-4000-8000-000000000001');
RESET ROLE;

DO $verify_download$
BEGIN
  IF (SELECT download_count FROM public.download_files
      WHERE id='10000000-0000-4000-8000-000000000001') <> 1 THEN
    RAISE EXCEPTION 'Authenticated download counter did not increment exactly once';
  END IF;
END
$verify_download$;

SELECT 'PASS: 17 RPC ACLs, anonymous denial, authenticated grant, and download login guard' AS result;
