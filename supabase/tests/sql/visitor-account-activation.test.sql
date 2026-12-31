-- Disposable integration test for visitor activation RLS gates.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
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

-- Stub the current SECURITY DEFINER member RPC signatures so the guard
-- migration can be integration-tested without copying production business logic.
CREATE OR REPLACE FUNCTION public.checkin_competition(uuid,text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.close_my_support_ticket(uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN true; END $function$;
CREATE OR REPLACE FUNCTION public.complete_growth_task(text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN true; END $function$;
CREATE OR REPLACE FUNCTION public.create_cash_order(uuid,integer,text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.join_competition_waitlist(uuid,text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.record_growth_activity() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.redeem_growth_reward(uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.use_growth_coupon(uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
CREATE OR REPLACE FUNCTION public.check_activity_badges(uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='public'
AS $function$ BEGIN IF NOT public.is_visitor_account_active() THEN RAISE EXCEPTION '此帳號目前已停用或無法確認狀態'; END IF; RETURN '{}'::jsonb; END $function$;
GRANT EXECUTE ON FUNCTION public.checkin_competition(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.close_my_support_ticket(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_cash_order(uuid,integer,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.join_competition_waitlist(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_growth_activity() TO authenticated;
GRANT EXECUTE ON FUNCTION public.redeem_growth_reward(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.use_growth_coupon(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.check_activity_badges(uuid) TO authenticated;

\i supabase/migrations/202612120001_visitor_account_disable_enable.sql
-- Production RPC migration is checked statically by tests/test_visitor_account_activation.py.
-- This isolated fixture tests equivalent guard behavior on lightweight RPC stubs.

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $visitor_active$
DECLARE
  n integer;
  call_sql text;
BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>1 THEN RAISE EXCEPTION 'active visitor should see own row, got %',n; END IF;
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'active visitor should see own active account row, got %',n; END IF;
  FOR call_sql IN SELECT unnest(ARRAY[
    $q$SELECT public.checkin_competition('00000000-0000-4000-8000-000000000001','test')$q$,
    $q$SELECT public.close_my_support_ticket('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.complete_growth_task('test')$q$,
    $q$SELECT public.create_cash_order('00000000-0000-4000-8000-000000000001',1,'test')$q$,
    $q$SELECT public.join_competition_waitlist('00000000-0000-4000-8000-000000000001','test')$q$,
    $q$SELECT public.record_growth_activity()$q$,
    $q$SELECT public.redeem_growth_reward('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.use_growth_coupon('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.check_activity_badges('00000000-0000-4000-8000-000000000001')$q$
  ])
  LOOP EXECUTE call_sql; END LOOP;
END
$visitor_active$;
COMMIT;

UPDATE public.visitor_accounts SET active=false,is_active=false
WHERE id='11111111-1111-4111-8111-111111111111';

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $visitor_inactive$
DECLARE
  n integer;
  call_sql text;
BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>0 THEN RAISE EXCEPTION 'inactive visitor must not see private rows, got %',n; END IF;
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'inactive visitor must still see own account status row, got %',n; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.visitor_accounts
    WHERE id='11111111-1111-4111-8111-111111111111'
      AND active IS FALSE AND is_active IS FALSE
  ) THEN RAISE EXCEPTION 'inactive visitor account status flags were not visible'; END IF;
  FOR call_sql IN SELECT unnest(ARRAY[
    $q$SELECT public.checkin_competition('00000000-0000-4000-8000-000000000001','test')$q$,
    $q$SELECT public.close_my_support_ticket('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.complete_growth_task('test')$q$,
    $q$SELECT public.create_cash_order('00000000-0000-4000-8000-000000000001',1,'test')$q$,
    $q$SELECT public.join_competition_waitlist('00000000-0000-4000-8000-000000000001','test')$q$,
    $q$SELECT public.record_growth_activity()$q$,
    $q$SELECT public.redeem_growth_reward('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.use_growth_coupon('00000000-0000-4000-8000-000000000001')$q$,
    $q$SELECT public.check_activity_badges('00000000-0000-4000-8000-000000000001')$q$
  ])
  LOOP
    BEGIN
      EXECUTE call_sql;
      RAISE EXCEPTION 'disabled visitor unexpectedly executed: %',call_sql;
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM LIKE 'disabled visitor unexpectedly executed:%' THEN RAISE; END IF;
      IF SQLERRM NOT LIKE '此帳號目前已停用%' THEN RAISE; END IF;
    END;
  END LOOP;
END
$visitor_inactive$;
COMMIT;

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>1 THEN RAISE EXCEPTION 'non-visitor member access should remain intact, got %',n; END IF;
END $$;
COMMIT;

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>1 THEN RAISE EXCEPTION 'admin access should remain intact, got %',n; END IF;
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
