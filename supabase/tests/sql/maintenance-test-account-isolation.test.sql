\set ON_ERROR_STOP on

-- Standalone disposable PostgreSQL harness for the test-account isolation draft.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(COALESCE(
    NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',
    NULLIF(current_setting('request.jwt.claim.sub',true),'')
  ),'')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;

CREATE FUNCTION public.is_admin()
RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    COALESCE(
      NULLIF(current_setting('request.jwt.claims',true),'')::jsonb->>'sub',
      NULLIF(current_setting('request.jwt.claim.sub',true),'')
    )='00000000-0000-4000-8000-000000000001',false
  )
$$;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

CREATE TABLE public.profiles(id uuid PRIMARY KEY,nickname text,role text NOT NULL);
CREATE TABLE public.visitor_accounts(
  id uuid PRIMARY KEY REFERENCES public.profiles(id),
  active boolean NOT NULL,
  is_active boolean NOT NULL
);
CREATE TABLE public.competition_registrations(id uuid PRIMARY KEY);
CREATE TABLE public.competition_waitlist(id uuid PRIMARY KEY);
CREATE TABLE public.competition_attendance(
  id uuid PRIMARY KEY,user_id uuid NOT NULL,status text,
  points_awarded integer,completion_points_awarded integer
);
GRANT SELECT,INSERT,UPDATE,DELETE ON
  public.profiles,public.visitor_accounts,
  public.competition_registrations,public.competition_waitlist,public.competition_attendance
TO authenticated;

CREATE SCHEMA private AUTHORIZATION postgres;
CREATE FUNCTION private.activity_public_leaderboard_rows()
RETURNS TABLE(nickname text,attended_count integer,activity_points integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$ SELECT 'member'::text,0,0 $$;
GRANT EXECUTE ON FUNCTION private.activity_public_leaderboard_rows() TO anon,authenticated;

\ir ../../sql/maintenance-private-schema-rpc-draft-v0.1.sql
\ir ../../sql/maintenance-test-account-isolation-draft-v0.1.sql

INSERT INTO public.profiles(id,nickname,role) VALUES
 ('00000000-0000-4000-8000-000000000001','admin','admin'),
 ('00000000-0000-4000-8000-000000000002','test','visitor'),
 ('00000000-0000-4000-8000-000000000003','ordinary visitor','visitor'),
 ('00000000-0000-4000-8000-000000000004','ordinary member','member');
INSERT INTO public.visitor_accounts(id,active,is_active) VALUES
 ('00000000-0000-4000-8000-000000000002',true,true),
 ('00000000-0000-4000-8000-000000000003',true,true);

-- Admin designates exactly the already-confirmed nickname=test visitor.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
SELECT public.maintenance_test_account_set('00000000-0000-4000-8000-000000000002');

-- Admin creates two isolated test fixtures and passes only their opaque IDs
-- to later simulated requests through test-session settings.
DO $test_fixture_create$
DECLARE
  first_result jsonb;
  second_result jsonb;
BEGIN
  first_result := public.maintenance_test_competition_create('isolated test competition');
  second_result := public.maintenance_test_competition_create('isolated waitlist competition');
  PERFORM set_config('test.registration_competition_id', first_result #>> '{data,competition_id}', false);
  PERFORM set_config('test.waitlist_competition_id', second_result #>> '{data,competition_id}', false);
END
$test_fixture_create$;
RESET ROLE;

-- Start event maintenance in a local scope. Production event records are now blocked.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
DO $activate_maintenance$
DECLARE
  result jsonb;
BEGIN
  result := public.maintenance_event_create(jsonb_build_object(
    'title','Test-only maintenance window',
    'message','CI isolated test window',
    'internal_note',NULL,
    'is_global',false,
    'scope_codes',jsonb_build_array('events_competitions'),
    'starts_at',to_char((now()-interval '1 minute') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'ends_at',to_char((now()+interval '1 hour') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'status','scheduled',
    'reason','test-account integration fixture',
    'idempotency_key','00000000-0000-4000-8000-000000000021'
  ));
  IF result->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'maintenance activation failed'; END IF;
END
$activate_maintenance$;
RESET ROLE;

-- Test account can use the test-only flow, not production event records.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
SET ROLE authenticated;
DO $test_account_flow$
DECLARE
  access_result jsonb;
  list_result jsonb;
  listed_count integer;
  first_test_id uuid := current_setting('test.registration_competition_id')::uuid;
  second_test_id uuid := current_setting('test.waitlist_competition_id')::uuid;
  reg_result jsonb;
  wait_result jsonb;
  checkin_result jsonb;
  production_reg_count bigint;
  production_wait_count bigint;
  production_attendance_count bigint;
BEGIN
  access_result := public.maintenance_test_access();
  IF access_result #>> '{data,allowed}' IS DISTINCT FROM 'true'
     OR access_result #>> '{data,role}' IS DISTINCT FROM 'test_account' THEN
    RAISE EXCEPTION 'designated test account should be allowed in maintenance test area';
  END IF;

  list_result := public.maintenance_test_competitions_list();
  IF list_result->>'ok' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'designated test account could not list isolated competitions';
  END IF;
  SELECT count(*) INTO listed_count
    FROM pg_catalog.jsonb_array_elements(list_result #> '{data,competitions}') AS item
   WHERE item->>'competition_id' IN (first_test_id::text, second_test_id::text);
  IF listed_count <> 2 THEN
    RAISE EXCEPTION 'test competition list did not return both admin-created fixtures';
  END IF;

  reg_result := public.maintenance_test_register(first_test_id);
  wait_result := public.maintenance_test_join_waitlist(second_test_id);
  checkin_result := public.maintenance_test_checkin(first_test_id);
  IF reg_result->>'ok' IS DISTINCT FROM 'true'
     OR wait_result->>'ok' IS DISTINCT FROM 'true'
     OR checkin_result->>'ok' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'test-only registration, waitlist or check-in failed';
  END IF;

  SELECT count(*) INTO production_reg_count FROM public.competition_registrations;
  SELECT count(*) INTO production_wait_count FROM public.competition_waitlist;
  SELECT count(*) INTO production_attendance_count FROM public.competition_attendance;
  IF production_reg_count<>0 OR production_wait_count<>0 OR production_attendance_count<>0 THEN
    RAISE EXCEPTION 'test-only flow modified production event tables';
  END IF;
END
$test_account_flow$;
RESET ROLE;

-- Verify isolated records as the database owner, not through client table grants.
DO $isolated_rows_verified$
BEGIN
  IF (SELECT count(*) FROM private.maintenance_test_registrations
       WHERE user_id='00000000-0000-4000-8000-000000000002')<>1
     OR (SELECT count(*) FROM private.maintenance_test_waitlist
       WHERE user_id='00000000-0000-4000-8000-000000000002')<>1
     OR (SELECT count(*) FROM private.maintenance_test_attendance
       WHERE user_id='00000000-0000-4000-8000-000000000002')<>1 THEN
    RAISE EXCEPTION 'isolated test records were not created as expected';
  END IF;
END
$isolated_rows_verified$;

-- Ordinary visitor and ordinary member are denied, even while maintenance is active.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
SET ROLE authenticated;
DO $ordinary_visitor_denied$
BEGIN
  IF (public.maintenance_test_access() #>> '{data,allowed}') IS DISTINCT FROM 'false' THEN
    RAISE EXCEPTION 'ordinary visitor was allowed into test area';
  END IF;
  BEGIN
    PERFORM public.maintenance_test_register(current_setting('test.registration_competition_id')::uuid);
    RAISE EXCEPTION 'ordinary visitor unexpectedly registered';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.maintenance_test_competitions_list();
    RAISE EXCEPTION 'ordinary visitor unexpectedly listed test competitions';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$ordinary_visitor_denied$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $ordinary_member_denied$
BEGIN
  IF (public.maintenance_test_access() #>> '{data,allowed}') IS DISTINCT FROM 'false' THEN
    RAISE EXCEPTION 'ordinary member was allowed into test area';
  END IF;
  BEGIN
    PERFORM public.maintenance_test_register((SELECT id FROM private.maintenance_test_competitions LIMIT 1));
    RAISE EXCEPTION 'ordinary member unexpectedly registered';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$ordinary_member_denied$;
RESET ROLE;

-- Disabled test account is denied immediately without deleting the designation.
UPDATE public.visitor_accounts
   SET active=false,is_active=false
 WHERE id='00000000-0000-4000-8000-000000000002';
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
SET ROLE authenticated;
DO $disabled_test_account_denied$
BEGIN
  IF (public.maintenance_test_access() #>> '{data,allowed}') IS DISTINCT FROM 'false' THEN
    RAISE EXCEPTION 'disabled designated account was allowed';
  END IF;
  BEGIN
    PERFORM public.maintenance_test_register((SELECT id FROM private.maintenance_test_competitions LIMIT 1));
    RAISE EXCEPTION 'disabled designated account unexpectedly registered';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.maintenance_test_competitions_list();
    RAISE EXCEPTION 'disabled designated account unexpectedly listed test competitions';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$disabled_test_account_denied$;
RESET ROLE;

-- Even an administrator cannot write test-member records through the production tables.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
DO $production_write_stays_blocked$
BEGIN
  BEGIN
    INSERT INTO public.competition_registrations(id)
    VALUES('10000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'administrator bypassed production maintenance guard';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    IF SQLERRM <> 'MAINTENANCE_ACTIVE' THEN RAISE; END IF;
  END;
END
$production_write_stays_blocked$;
RESET ROLE;

-- No client role has direct write access to the private test data tables.
DO $private_table_acl$
BEGIN
  IF has_function_privilege('anon','public.maintenance_test_competitions_list()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.maintenance_test_competitions_list()','EXECUTE')
     OR has_table_privilege('authenticated','private.maintenance_test_registrations','INSERT')
     OR has_table_privilege('authenticated','private.maintenance_test_waitlist','INSERT')
     OR has_table_privilege('authenticated','private.maintenance_test_attendance','INSERT')
     OR has_table_privilege('anon','private.maintenance_test_registrations','SELECT') THEN
    RAISE EXCEPTION 'client received direct private test-table privileges';
  END IF;
END
$private_table_acl$;

\echo 'PASS: maintenance test-account isolation and production data protection'
