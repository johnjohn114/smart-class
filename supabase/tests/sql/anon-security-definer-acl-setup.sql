-- Fixtures for anon SECURITY DEFINER ACL migration test; disposable DB only.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

CREATE OR REPLACE FUNCTION public.admin_test_fixture()
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.admin_test_fixture() TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.complete_growth_task(p_task_code text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text) TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT';
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.ensure_visitor_profile()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS 'BEGIN RETURN NEW; END';
GRANT EXECUTE ON FUNCTION public.ensure_visitor_profile() TO PUBLIC, anon, authenticated;

-- Exercise the complete member-only function-name allowlist used by the migration.
DO $member_fixtures$
DECLARE fn_name text;
BEGIN
  FOREACH fn_name IN ARRAY ARRAY[
    'check_activity_badges',
    'checkin_competition',
    'close_my_support_ticket',
    'create_cash_order',
    'is_admin_user',
    'join_competition_waitlist',
    'record_growth_activity',
    'redeem_growth_reward',
    'use_growth_coupon'
  ] LOOP
    EXECUTE format(
      'CREATE OR REPLACE FUNCTION public.%I() RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path TO %L AS %L',
      fn_name, '', 'SELECT true'
    );
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION public.%I() TO PUBLIC, anon, authenticated, service_role',
      fn_name
    );
  END LOOP;
END
$member_fixtures$;

CREATE OR REPLACE FUNCTION public.admin_second_fixture()
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.admin_second_fixture() TO PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION public.admin_test_fixture() TO service_role;
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.ensure_visitor_profile() TO service_role;

-- Exercise every trigger-only function name covered by the migration.
DO $trigger_fixtures$
DECLARE fn_name text;
BEGIN
  FOREACH fn_name IN ARRAY ARRAY[
    'growth_registration_reward',
    'growth_result_reward',
    'check_competition_registration_rules',
    'protect_profile_fields',
    'assign_member_no_and_nickname',
    'set_competition_publish_time'
  ] LOOP
    EXECUTE format(
      'CREATE OR REPLACE FUNCTION public.%I() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO %L AS %L',
      fn_name, '', 'BEGIN RETURN NEW; END'
    );
    EXECUTE format(
      'GRANT EXECUTE ON FUNCTION public.%I() TO PUBLIC, anon, authenticated, service_role',
      fn_name
    );
  END LOOP;
END
$trigger_fixtures$;
