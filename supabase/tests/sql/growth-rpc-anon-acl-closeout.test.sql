-- Isolated ACL regression test for the candidate Growth RPC anonymous-access closeout.
-- Disposable PostgreSQL database only; never points at Supabase Production.
-- Run from repository root:
-- psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/sql/growth-rpc-anon-acl-closeout.test.sql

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

-- Create exact Production signatures as harmless SECURITY DEFINER stubs.
-- The test validates only EXECUTE ACL behavior, not the function business logic.
CREATE OR REPLACE FUNCTION public.admin_adjust_growth_points(uuid, integer, text)
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT 0';
CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';
CREATE OR REPLACE FUNCTION public.admin_reset_growth_member(uuid, text)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';
CREATE OR REPLACE FUNCTION public.check_activity_badges(uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';
CREATE OR REPLACE FUNCTION public.complete_growth_task(text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT true';
CREATE OR REPLACE FUNCTION public.record_growth_activity()
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';
CREATE OR REPLACE FUNCTION public.redeem_growth_reward(uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';
CREATE OR REPLACE FUNCTION public.use_growth_coupon(uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT ''{}''::jsonb';

-- Simulate the currently observed over-broad grants.
GRANT EXECUTE ON FUNCTION public.admin_adjust_growth_points(uuid, integer, text)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_apply_competition_rewards(uuid)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_reset_growth_member(uuid, text)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_activity_badges(uuid)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_growth_activity()
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.redeem_growth_reward(uuid)
  TO PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.use_growth_coupon(uuid)
  TO PUBLIC, anon, authenticated, service_role;

-- Apply twice to prove the forward-only candidate is idempotent.
\\ir ../../candidate_sql/growth_rpc_anon_acl_closeout.sql
\\ir ../../candidate_sql/growth_rpc_anon_acl_closeout.sql

DO $assert_acl$
DECLARE
  signature text;
  target_signatures text[] := ARRAY[
    'public.admin_adjust_growth_points(uuid,integer,text)',
    'public.admin_apply_competition_rewards(uuid)',
    'public.admin_reset_growth_member(uuid,text)',
    'public.check_activity_badges(uuid)',
    'public.complete_growth_task(text)',
    'public.record_growth_activity()',
    'public.redeem_growth_reward(uuid)',
    'public.use_growth_coupon(uuid)'
  ];
  routine_oid oid;
  public_execute boolean;
BEGIN
  FOREACH signature IN ARRAY target_signatures LOOP
    routine_oid := to_regprocedure(signature);
    IF routine_oid IS NULL THEN
      RAISE EXCEPTION 'FAIL: missing test routine %', signature;
    END IF;

    IF has_function_privilege('anon', routine_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'FAIL: anon retains EXECUTE on %', signature;
    END IF;
    IF NOT has_function_privilege('authenticated', routine_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'FAIL: authenticated lost EXECUTE on %', signature;
    END IF;
    IF NOT has_function_privilege('service_role', routine_oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'FAIL: service_role lost EXECUTE on %', signature;
    END IF;

    SELECT EXISTS (
      SELECT 1
      FROM pg_catalog.aclexplode(
        coalesce((SELECT p.proacl FROM pg_catalog.pg_proc p WHERE p.oid=routine_oid),
                 pg_catalog.acldefault('f', (SELECT p.proowner FROM pg_catalog.pg_proc p WHERE p.oid=routine_oid)))
      ) acl
      WHERE acl.grantee = 0
        AND acl.privilege_type = 'EXECUTE'
    ) INTO public_execute;

    IF public_execute THEN
      RAISE EXCEPTION 'FAIL: PUBLIC retains EXECUTE on %', signature;
    END IF;
  END LOOP;
END
$assert_acl$;

SELECT 'PASS: Growth RPC candidate removes anon/PUBLIC EXECUTE and preserves authenticated/service_role access; repeat application is safe.' AS result;
