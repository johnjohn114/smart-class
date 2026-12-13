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

\i supabase/migrations/202612120001_visitor_account_disable_enable.sql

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

UPDATE public.visitor_accounts SET active=false,is_active=false
WHERE id='11111111-1111-4111-8111-111111111111';

BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',true);
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM public.member_data;
  IF n<>0 THEN RAISE EXCEPTION 'inactive visitor must not see private rows, got %',n; END IF;
  SELECT count(*) INTO n FROM public.visitor_accounts;
  IF n<>0 THEN RAISE EXCEPTION 'inactive visitor must not see account row, got %',n; END IF;
END $$;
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

SELECT 'visitor activation RLS integration tests passed' AS result;
