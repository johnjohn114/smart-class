-- Restrict SECURITY DEFINER RPCs that are intended for signed-in users.
-- The published download page requires a member session before invoking
-- increment_download_count, so anonymous execution is not required.
-- Trigger functions are not RPC entry points.

DO $migration$
DECLARE
  fn record;
BEGIN
  -- Admin RPCs: retain authenticated/service_role access; the function bodies
  -- continue to enforce the admin role.
  FOR fn IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.prosecdef
      AND p.proname LIKE 'admin\_%' ESCAPE '\'
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', fn.oid::regprocedure);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', fn.oid::regprocedure);
  END LOOP;

  -- Member-only RPCs. Revoke the inherited PUBLIC grant and anon grant while
  -- explicitly preserving authenticated and service_role execution.
  FOR fn IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.prosecdef
      AND p.proname = ANY (ARRAY[
        'check_activity_badges',
        'checkin_competition',
        'close_my_support_ticket',
        'complete_growth_task',
        'create_cash_order',
        'increment_download_count',
        'is_admin_user',
        'join_competition_waitlist',
        'record_growth_activity',
        'redeem_growth_reward',
        'use_growth_coupon'
      ])
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', fn.oid::regprocedure);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', fn.oid::regprocedure);
  END LOOP;

  -- Trigger functions are callable by triggers without direct EXECUTE grants.
  FOR fn IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.proname = ANY (ARRAY[
        'ensure_visitor_profile',
        'growth_registration_reward',
        'growth_result_reward',
        'check_competition_registration_rules',
        'protect_profile_fields',
        'assign_member_no_and_nickname',
        'set_competition_publish_time'
      ])
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role', fn.oid::regprocedure);
  END LOOP;
END
$migration$;
