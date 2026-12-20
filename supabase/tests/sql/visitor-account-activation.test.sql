-- Disposable integration test for visitor activation RLS gates.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

DROP TABLE IF EXISTS public.member_data CASCADE;
DROP TABLE IF EXISTS public.visitor_accounts CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;

CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL);
CREATE TABLE public.visitor_accounts(
  id uuid PRIMARY KEY,
  active boolean NOT NULL DEFAULT true,
  is_active boolean NOT NULL DEFAULT true
);
CREATE TABLE public.member_data(id bigserial PRIMARY KEY,user_id uuid NOT NULL,payload text);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_data ENABLE ROW LEVEL SECURITY;

-- The admin policy reads the caller's own profile to verify the role.
CREATE POLICY profiles_self_read_test ON public.profiles
  FOR SELECT TO authenticated USING (id=auth.uid());

CREATE POLICY visitor_admin_read ON public.visitor_accounts
  FOR SELECT TO authenticated USING (
    EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=auth.uid() AND p.role='admin')
  );
CREATE POLICY member_data_owner_read ON public.member_data
  FOR SELECT TO authenticated USING (user_id=auth.uid());

GRANT USAGE ON SCHEMA public, auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;
GRANT SELECT ON public.profiles, public.visitor_accounts, public.member_data TO authenticated;

INSERT INTO public.profiles(id,role) VALUES
 ('11111111-1111-4111-8111-111111111111','visitor'),
 ('22222222-2222-4222-8222-222222222222','member'),
 ('33333333-3333-4333-8333-333333333333','admin');
INSERT INTO public.visitor_accounts(id,active,is_active) VALUES
 ('11111111-1111-4111-8111-111111111111',true,true);
INSERT INTO public.member_data(user_id,payload) VALUES
 ('11111111-1111-4111-8111-111111111111','visitor row'),
 ('22222222-2222-4222-8222-222222222222','member row');

-- Minimal row types required by the copied production function declarations.
-- Inactive calls must exit at the guard before any business query is reached.
CREATE TABLE public.competitions(id uuid);
CREATE TABLE public.competition_registrations(id uuid);
CREATE TABLE public.competition_attendance(id uuid);
CREATE TABLE public.support_tickets(id uuid);
CREATE TABLE public.growth_tasks(id uuid);
CREATE TABLE public.products(id uuid);
CREATE TABLE public.orders(id uuid);
CREATE TABLE public.competition_waitlist(id uuid);
CREATE TABLE public.growth_rewards(id uuid);
CREATE TABLE public.coupons(id uuid);

\i supabase/migrations/202612200001_visitor_account_disable_enable.sql
\i supabase/migrations/202612200002_visitor_secdef_rpc_active_guard.sql
\i supabase/tests/sql/visitor-account-activation-business-fixture.sql
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>1 THEN RAISE EXCEPTION 'active visitor should see own row, got %',n; END IF;
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'active visitor should see own active account row, got %',n; END IF;
END $$;
COMMIT;

-- Exercise all nine RPCs through their normal business success paths.
-- All records are synthetic and exist only in this disposable database.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $success$
DECLARE
  v_json jsonb;
  v_bool boolean;
  v_count integer;
BEGIN
  v_json := public.checkin_competition('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','CI-CHECKIN');
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'checkin_competition did not succeed: %',v_json;
  END IF;
  v_bool := public.close_my_support_ticket('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee');
  IF v_bool IS DISTINCT FROM true THEN RAISE EXCEPTION 'close_my_support_ticket did not close the visitor ticket'; END IF;
  v_bool := public.complete_growth_task('ci-profile-complete');
  IF v_bool IS DISTINCT FROM true THEN RAISE EXCEPTION 'complete_growth_task did not complete the profile task'; END IF;
  v_json := public.create_cash_order('99999999-9999-4999-8999-999999999999',2,'isolated CI fixture only');
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE OR (v_json->>'total_amount')::numeric <> 25.00 THEN
    RAISE EXCEPTION 'create_cash_order did not return expected fixture order: %',v_json;
  END IF;
  v_json := public.join_competition_waitlist('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','isolated CI fixture');
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE OR v_json->>'status' <> 'waiting' THEN
    RAISE EXCEPTION 'join_competition_waitlist did not succeed: %',v_json;
  END IF;
  v_json := public.record_growth_activity();
  IF v_json IS NULL OR NOT (v_json ? 'active_days') THEN
    RAISE EXCEPTION 'record_growth_activity returned an unexpected result: %',v_json;
  END IF;
  v_json := public.redeem_growth_reward('77777777-7777-4777-8777-777777777777');
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE OR v_json->>'coupon_id' IS NULL THEN
    RAISE EXCEPTION 'redeem_growth_reward did not succeed: %',v_json;
  END IF;
  v_json := public.use_growth_coupon('55555555-5555-4555-8555-555555555555');
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'use_growth_coupon did not succeed: %',v_json;
  END IF;
  v_json := public.check_activity_badges();
  IF coalesce((v_json->>'success')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'check_activity_badges did not succeed: %',v_json;
  END IF;
END $success$;
COMMIT;

-- Verify the RPC-created synthetic order as the database test owner, not as
-- the authenticated API role (which intentionally has no direct table access).
DO $verify_order$
DECLARE v_count integer;
BEGIN
  SELECT count(*) INTO v_count FROM public.orders
  WHERE user_id='11111111-1111-4111-8111-111111111111' AND total_amount=25.00;
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'expected exactly one synthetic order for 25.00, found %',v_count;
  END IF;
END $verify_order$;

-- The explicit ACL migration must remove the default PUBLIC/anon API access.
DO $$
DECLARE
  v_signature text;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.check_activity_badges(uuid)',
    'public.checkin_competition(uuid,text)',
    'public.close_my_support_ticket(uuid)',
    'public.complete_growth_task(text)',
    'public.create_cash_order(uuid,integer,text)',
    'public.join_competition_waitlist(uuid,text)',
    'public.record_growth_activity()',
    'public.redeem_growth_reward(uuid)',
    'public.use_growth_coupon(uuid)'
  ] LOOP
    IF has_function_privilege('anon', v_signature, 'EXECUTE') THEN
      RAISE EXCEPTION 'anon must not execute %', v_signature;
    END IF;
    IF has_function_privilege('authenticated', v_signature, 'EXECUTE') IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'authenticated must execute %', v_signature;
    END IF;
    IF has_function_privilege('service_role', v_signature, 'EXECUTE') IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'service_role must execute %', v_signature;
    END IF;
  END LOOP;
END $$;

-- An active visitor must pass the activation guard for every RPC. The minimal
-- fixture intentionally omits unrelated business data; downstream domain errors
-- are acceptable here, but the disabled-account guard error is not.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$
DECLARE
  rpc_call text;
BEGIN
  FOREACH rpc_call IN ARRAY ARRAY[
    'SELECT public.checkin_competition(NULL::uuid, ''test'')',
    'SELECT public.close_my_support_ticket(NULL::uuid)',
    'SELECT public.complete_growth_task(''test'')',
    'SELECT public.create_cash_order(NULL::uuid, 1, NULL)',
    'SELECT public.join_competition_waitlist(NULL::uuid, NULL)',
    'SELECT public.record_growth_activity()',
    'SELECT public.redeem_growth_reward(NULL::uuid)',
    'SELECT public.use_growth_coupon(NULL::uuid)',
    'SELECT public.check_activity_badges()'
  ] LOOP
    BEGIN
      EXECUTE rpc_call;
    EXCEPTION WHEN OTHERS THEN
      IF SQLERRM LIKE '此帳號目前已停用%' THEN
        RAISE EXCEPTION 'active visitor was rejected by activation guard: %', rpc_call;
      END IF;
      -- Other errors originate after the activation guard and are expected
      -- because this fixture does not model every business table/column.
    END;
  END LOOP;
END $$;
COMMIT;

UPDATE public.visitor_accounts SET active=false,is_active=false
WHERE id='11111111-1111-4111-8111-111111111111';

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$ DECLARE n integer; rpc_call text; BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>0 THEN RAISE EXCEPTION 'inactive visitor must not see private rows, got %',n; END IF;
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'inactive visitor must still see own account status row, got %',n; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.visitor_accounts
    WHERE id='11111111-1111-4111-8111-111111111111'
      AND active IS FALSE AND is_active IS FALSE
  ) THEN
    RAISE EXCEPTION 'inactive visitor account status flags were not visible';
  END IF;
  IF public.is_visitor_account_active() THEN
    RAISE EXCEPTION 'inactive visitor must fail the active-account helper';
  END IF;

  -- Exercise all nine production function bodies. Each must reject before
  -- reaching its business queries or side effects.
  FOREACH rpc_call IN ARRAY ARRAY[
    'SELECT public.checkin_competition(NULL::uuid, ''test'')',
    'SELECT public.close_my_support_ticket(NULL::uuid)',
    'SELECT public.complete_growth_task(''test'')',
    'SELECT public.create_cash_order(NULL::uuid, 1, NULL)',
    'SELECT public.join_competition_waitlist(NULL::uuid, NULL)',
    'SELECT public.record_growth_activity()',
    'SELECT public.redeem_growth_reward(NULL::uuid)',
    'SELECT public.use_growth_coupon(NULL::uuid)',
    'SELECT public.check_activity_badges()'
  ] LOOP
    BEGIN
      EXECUTE rpc_call;
      RAISE EXCEPTION 'RPC unexpectedly succeeded: %', rpc_call;
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM NOT LIKE '此帳號目前已停用%' THEN
        RAISE;
      END IF;
    END;
  END LOOP;
END $$;
COMMIT;

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>1 THEN RAISE EXCEPTION 'non-visitor member access should remain intact, got %',n; END IF;
  IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION 'active member must pass helper'; END IF;
END $$;
COMMIT;

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'admin access should remain intact, got %',n; END IF;
  IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION 'admin must pass helper'; END IF;
END $$;
COMMIT;

DO $$
DECLARE guarded integer;
BEGIN
  SELECT count(*) INTO guarded
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public'
    AND p.proname IN (
      'checkin_competition','close_my_support_ticket','complete_growth_task',
      'create_cash_order','join_competition_waitlist','record_growth_activity',
      'redeem_growth_reward','use_growth_coupon','check_activity_badges'
    )
    AND p.prosrc LIKE '%public.is_visitor_account_active()%';
  IF guarded<>9 THEN RAISE EXCEPTION 'expected 9 guarded member RPCs, found %',guarded; END IF;
END $$;

SELECT 'visitor activation RLS and SECURITY DEFINER integration tests passed' AS result;
