-- Disposable PostgreSQL 17 fixtures for the explicit SECURITY DEFINER ACL candidate.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

-- Mirror every production signature covered by the candidate allowlists.
CREATE TYPE public.videos AS (id uuid);

DO $admin_fixtures$
DECLARE
  item record;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('admin_activity_analytics', '', 'jsonb', '''{}''::jsonb'),
      ('admin_adjust_growth_points', 'uuid,integer,text', 'integer', '1'),
      ('admin_cancel_order', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_complete_order', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_delete_growth_reward', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_delete_video', 'uuid', 'boolean', 'true'),
      ('admin_grant_competition_reward', 'uuid,text,text,text,integer,uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_mark_competition_attendance', 'uuid,text,text', 'jsonb', '''{}''::jsonb'),
      ('admin_mark_competition_member_attendance', 'uuid,uuid,text,text', 'jsonb', '''{}''::jsonb'),
      ('admin_mark_order_paid', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_promote_competition_waitlist', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_reset_growth_member', 'uuid,text', 'jsonb', '''{}''::jsonb'),
      ('admin_settle_competition', 'uuid', 'jsonb', '''{}''::jsonb'),
      ('admin_upsert_growth_reward', 'uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamp with time zone,timestamp with time zone,integer,boolean', 'jsonb', '''{}''::jsonb'),
      ('admin_upsert_video', 'jsonb', 'public.videos', 'NULL::public.videos')
    ) AS fixtures(function_name, arguments, return_type, result_expression)
  LOOP
    EXECUTE format(
      'CREATE OR REPLACE FUNCTION public.%I(%s) RETURNS %s LANGUAGE sql SECURITY DEFINER SET search_path = %L AS %L',
      item.function_name, item.arguments, item.return_type, '', 'SELECT ' || item.result_expression
    );
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION public.%I(%s) TO PUBLIC, anon, authenticated, service_role',
      item.function_name, item.arguments
    );
  END LOOP;
END
$admin_fixtures$;

-- Model the production call chain: an authenticated admin RPC invokes an
-- internal SECURITY DEFINER helper owned by the same role. API roles must not
-- be able to invoke the helper directly.
CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(p_competition_id uuid)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT pg_catalog.jsonb_build_object('internal_helper_called', true)
$$;
GRANT EXECUTE ON FUNCTION public.admin_apply_competition_rewards(uuid)
TO PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.admin_settle_competition(p_competition_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF pg_catalog.current_setting('request.jwt.claim.sub', true)
       IS DISTINCT FROM '00000000-0000-4000-8000-000000000001' THEN
    RAISE EXCEPTION 'only the test admin may settle competitions'
      USING ERRCODE = '42501';
  END IF;
  RETURN public.admin_apply_competition_rewards(p_competition_id);
END
$$;
GRANT EXECUTE ON FUNCTION public.admin_settle_competition(uuid)
TO PUBLIC, anon, authenticated, service_role;

-- An unreviewed future admin_* function must not be silently swept into the allowlist.
CREATE OR REPLACE FUNCTION public.admin_unreviewed_fixture()
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = '' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.admin_unreviewed_fixture() TO PUBLIC, anon, authenticated, service_role;

DO $member_fixtures$
DECLARE
  item record;
BEGIN
  FOR item IN
    SELECT * FROM (VALUES
      ('check_activity_badges', 'uuid', 'boolean'),
      ('checkin_competition', 'uuid,text', 'boolean'),
      ('close_my_support_ticket', 'uuid', 'boolean'),
      ('complete_growth_task', 'text', 'boolean'),
      ('create_cash_order', 'uuid,integer,text', 'boolean'),
      ('increment_download_count', 'uuid', 'void'),
      ('is_admin_user', '', 'boolean'),
      ('join_competition_waitlist', 'uuid,text', 'boolean'),
      ('record_growth_activity', '', 'boolean'),
      ('redeem_growth_reward', 'uuid', 'boolean'),
      ('use_growth_coupon', 'uuid', 'boolean')
    ) AS fixtures(function_name, arguments, return_type)
  LOOP
    IF item.return_type = 'void' THEN
      EXECUTE format(
        'CREATE OR REPLACE FUNCTION public.%I(%s) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = %L AS %L',
        item.function_name, item.arguments, '', 'BEGIN RETURN; END'
      );
    ELSE
      EXECUTE format(
        'CREATE OR REPLACE FUNCTION public.%I(%s) RETURNS %s LANGUAGE sql SECURITY DEFINER SET search_path = %L AS %L',
        item.function_name, item.arguments, item.return_type, '', 'SELECT true'
      );
    END IF;
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION public.%I(%s) TO PUBLIC, anon, authenticated, service_role',
      item.function_name, item.arguments
    );
  END LOOP;
END
$member_fixtures$;

DO $trigger_fixtures$
DECLARE
  fn_name text;
BEGIN
  FOREACH fn_name IN ARRAY ARRAY[
    'ensure_visitor_profile',
    'growth_registration_reward',
    'growth_result_reward',
    'check_competition_registration_rules',
    'assign_member_no_and_nickname'
  ] LOOP
    EXECUTE format(
      'CREATE OR REPLACE FUNCTION public.%I() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = %L AS %L',
      fn_name, '', 'BEGIN RETURN NEW; END'
    );
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION public.%I() TO PUBLIC, anon, authenticated, service_role',
      fn_name
    );
  END LOOP;
END
$trigger_fixtures$;
