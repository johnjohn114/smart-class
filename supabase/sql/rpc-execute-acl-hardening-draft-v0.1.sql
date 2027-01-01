-- RPC EXECUTE ACL hardening draft v0.1
-- REVIEW / ISOLATED-TEST DRAFT ONLY. DO NOT RUN AGAINST PRODUCTION.
-- Preconditions: apply and validate the private maintenance schema and RPC guards
-- in an isolated database first. This file changes grants only; it does not
-- replace function bodies, deploy migrations, or change GitHub Pages.
--
-- Intended policy for the 17 reviewed SECURITY DEFINER RPCs:
--   PUBLIC       : no EXECUTE
--   anon         : no EXECUTE
--   authenticated: EXECUTE
--   service_role : EXECUTE
--
-- Keep the explicit authenticated/service_role grants because revoking PUBLIC
-- removes inherited EXECUTE for every role. This draft intentionally does not
-- change schema-wide/default privileges or unrelated functions.

BEGIN;

DO $preflight$
DECLARE
  target regprocedure;
  targets regprocedure[] := ARRAY[
    'public.checkin_competition(uuid, text)'::regprocedure,
    'public.join_competition_waitlist(uuid, text)'::regprocedure,
    'public.complete_growth_task(text)'::regprocedure,
    'public.record_growth_activity()'::regprocedure,
    'public.redeem_growth_reward(uuid)'::regprocedure,
    'public.use_growth_coupon(uuid)'::regprocedure,
    'public.create_cash_order(uuid, integer, text)'::regprocedure,
    'public.close_my_support_ticket(uuid)'::regprocedure,
    'public.increment_download_count(uuid)'::regprocedure,
    'public.admin_promote_competition_waitlist(uuid)'::regprocedure,
    'public.admin_settle_competition(uuid)'::regprocedure,
    'public.admin_mark_competition_member_attendance(uuid, uuid, text, text)'::regprocedure,
    'public.admin_grant_competition_reward(uuid, text, text, text, integer, uuid)'::regprocedure,
    'public.admin_reset_growth_member(uuid, text)'::regprocedure,
    'public.admin_adjust_growth_points(uuid, integer, text)'::regprocedure,
    'public.admin_upsert_video(jsonb)'::regprocedure,
    'public.admin_delete_video(uuid)'::regprocedure
  ];
  function_source text;
BEGIN
  IF pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: private maintenance helper is missing';
  END IF;

  FOREACH target IN ARRAY targets LOOP
    IF NOT EXISTS (
      SELECT 1
      FROM pg_catalog.pg_proc p
      WHERE p.oid = target
        AND p.prosecdef IS TRUE
        AND pg_catalog.pg_get_userbyid(p.proowner) = 'postgres'
    ) THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: expected postgres-owned SECURITY DEFINER function %', target;
    END IF;

    SELECT pg_catalog.pg_get_functiondef(target::oid) INTO function_source;
    IF position('MAINTENANCE_ACTIVE' IN function_source) = 0 THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: maintenance guard missing from %', target;
    END IF;
  END LOOP;

  SELECT pg_catalog.pg_get_functiondef(
    'public.increment_download_count(uuid)'::regprocedure::oid
  ) INTO function_source;
  IF position('auth.uid()' IN function_source) = 0
     OR position('IS NULL' IN upper(function_source)) = 0 THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: increment_download_count must reject unauthenticated calls before ACL hardening';
  END IF;
END
$preflight$;

DO $acl$
DECLARE
  target regprocedure;
  targets regprocedure[] := ARRAY[
    'public.checkin_competition(uuid, text)'::regprocedure,
    'public.join_competition_waitlist(uuid, text)'::regprocedure,
    'public.complete_growth_task(text)'::regprocedure,
    'public.record_growth_activity()'::regprocedure,
    'public.redeem_growth_reward(uuid)'::regprocedure,
    'public.use_growth_coupon(uuid)'::regprocedure,
    'public.create_cash_order(uuid, integer, text)'::regprocedure,
    'public.close_my_support_ticket(uuid)'::regprocedure,
    'public.increment_download_count(uuid)'::regprocedure,
    'public.admin_promote_competition_waitlist(uuid)'::regprocedure,
    'public.admin_settle_competition(uuid)'::regprocedure,
    'public.admin_mark_competition_member_attendance(uuid, uuid, text, text)'::regprocedure,
    'public.admin_grant_competition_reward(uuid, text, text, text, integer, uuid)'::regprocedure,
    'public.admin_reset_growth_member(uuid, text)'::regprocedure,
    'public.admin_adjust_growth_points(uuid, integer, text)'::regprocedure,
    'public.admin_upsert_video(jsonb)'::regprocedure,
    'public.admin_delete_video(uuid)'::regprocedure
  ];
BEGIN
  FOREACH target IN ARRAY targets LOOP
    EXECUTE format('REVOKE ALL PRIVILEGES ON FUNCTION %s FROM PUBLIC', target);
    EXECUTE format('REVOKE ALL PRIVILEGES ON FUNCTION %s FROM anon', target);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', target);
  END LOOP;
END
$acl$;

DO $verify$
DECLARE
  target regprocedure;
  targets regprocedure[] := ARRAY[
    'public.checkin_competition(uuid, text)'::regprocedure,
    'public.join_competition_waitlist(uuid, text)'::regprocedure,
    'public.complete_growth_task(text)'::regprocedure,
    'public.record_growth_activity()'::regprocedure,
    'public.redeem_growth_reward(uuid)'::regprocedure,
    'public.use_growth_coupon(uuid)'::regprocedure,
    'public.create_cash_order(uuid, integer, text)'::regprocedure,
    'public.close_my_support_ticket(uuid)'::regprocedure,
    'public.increment_download_count(uuid)'::regprocedure,
    'public.admin_promote_competition_waitlist(uuid)'::regprocedure,
    'public.admin_settle_competition(uuid)'::regprocedure,
    'public.admin_mark_competition_member_attendance(uuid, uuid, text, text)'::regprocedure,
    'public.admin_grant_competition_reward(uuid, text, text, text, integer, uuid)'::regprocedure,
    'public.admin_reset_growth_member(uuid, text)'::regprocedure,
    'public.admin_adjust_growth_points(uuid, integer, text)'::regprocedure,
    'public.admin_upsert_video(jsonb)'::regprocedure,
    'public.admin_delete_video(uuid)'::regprocedure
  ];
BEGIN
  FOREACH target IN ARRAY targets LOOP
    IF pg_catalog.has_function_privilege('anon', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'ACL_VERIFY_FAILED: anon still has EXECUTE on %', target;
    END IF;
    IF NOT pg_catalog.has_function_privilege('authenticated', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'ACL_VERIFY_FAILED: authenticated lost EXECUTE on %', target;
    END IF;
    IF NOT pg_catalog.has_function_privilege('service_role', target, 'EXECUTE') THEN
      RAISE EXCEPTION 'ACL_VERIFY_FAILED: service_role lost EXECUTE on %', target;
    END IF;
  END LOOP;
END
$verify$;

COMMIT;

-- Post-apply review query (run separately in the isolated test database):
-- SELECT p.oid::regprocedure AS function_name,
--        has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
--        has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
--        has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_execute
-- FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
-- WHERE n.nspname = 'public'
--   AND p.proname IN (
--     'checkin_competition','join_competition_waitlist','complete_growth_task',
--     'record_growth_activity','redeem_growth_reward','use_growth_coupon',
--     'create_cash_order','close_my_support_ticket','increment_download_count',
--     'admin_promote_competition_waitlist','admin_settle_competition',
--     'admin_mark_competition_member_attendance','admin_grant_competition_reward',
--     'admin_reset_growth_member','admin_adjust_growth_points',
--     'admin_upsert_video','admin_delete_video'
--   )
-- ORDER BY 1;
