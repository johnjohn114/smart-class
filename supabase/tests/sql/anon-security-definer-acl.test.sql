-- Run after anon-security-definer-acl-setup.sql and the candidate SQL in a disposable database.
DO $assert$
DECLARE
  v_signature text;
  v_function regprocedure;
BEGIN
  FOREACH v_signature IN ARRAY ARRAY[
    'public.admin_activity_analytics()',
    'public.admin_adjust_growth_points(uuid,integer,text)',
    'public.admin_cancel_order(uuid)',
    'public.admin_complete_order(uuid)',
    'public.admin_delete_growth_reward(uuid)',
    'public.admin_delete_video(uuid)',
    'public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid)',
    'public.admin_mark_competition_attendance(uuid,text,text)',
    'public.admin_mark_competition_member_attendance(uuid,uuid,text,text)',
    'public.admin_mark_order_paid(uuid)',
    'public.admin_promote_competition_waitlist(uuid)',
    'public.admin_reset_growth_member(uuid,text)',
    'public.admin_settle_competition(uuid)',
    'public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamp with time zone,timestamp with time zone,integer,boolean)',
    'public.admin_upsert_video(jsonb)',
    'public.check_activity_badges(uuid)',
    'public.checkin_competition(uuid,text)',
    'public.close_my_support_ticket(uuid)',
    'public.complete_growth_task(text)',
    'public.create_cash_order(uuid,integer,text)',
    'public.increment_download_count(uuid)',
    'public.is_admin_user()',
    'public.join_competition_waitlist(uuid,text)',
    'public.record_growth_activity()',
    'public.redeem_growth_reward(uuid)',
    'public.use_growth_coupon(uuid)'
  ] LOOP
    v_function := to_regprocedure(v_signature);
    IF v_function IS NULL THEN
      RAISE EXCEPTION 'Test fixture is missing %', v_signature;
    END IF;
    IF has_function_privilege('anon',v_function,'EXECUTE') THEN
      RAISE EXCEPTION 'anon still has EXECUTE on %', v_signature;
    END IF;
    IF NOT has_function_privilege('authenticated',v_function,'EXECUTE')
       OR NOT has_function_privilege('service_role',v_function,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated/service_role grant missing on %', v_signature;
    END IF;
  END LOOP;

  -- The internal helper is not directly executable by any API role.
  v_function := to_regprocedure('public.admin_apply_competition_rewards(uuid)');
  IF v_function IS NULL THEN
    RAISE EXCEPTION 'Internal competition reward helper fixture is missing';
  END IF;
  IF has_function_privilege('anon',v_function,'EXECUTE')
     OR has_function_privilege('authenticated',v_function,'EXECUTE')
     OR has_function_privilege('service_role',v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'Internal competition reward helper is directly executable by an API role';
  END IF;

  -- The public-facing settlement RPC remains available to authenticated callers;
  -- its body must enforce the admin check before invoking the internal helper.
  v_function := to_regprocedure('public.admin_settle_competition(uuid)');
  IF v_function IS NULL
     OR has_function_privilege('anon',v_function,'EXECUTE')
     OR NOT has_function_privilege('authenticated',v_function,'EXECUTE') THEN
    RAISE EXCEPTION 'admin_settle_competition API grants are incorrect';
  END IF;

  FOREACH v_signature IN ARRAY ARRAY[
    'public.ensure_visitor_profile()',
    'public.growth_registration_reward()',
    'public.growth_result_reward()',
    'public.check_competition_registration_rules()',
    'public.assign_member_no_and_nickname()'
  ] LOOP
    v_function := to_regprocedure(v_signature);
    IF v_function IS NULL THEN
      RAISE EXCEPTION 'Test fixture is missing trigger function %', v_signature;
    END IF;
    IF has_function_privilege('anon',v_function,'EXECUTE')
       OR has_function_privilege('authenticated',v_function,'EXECUTE')
       OR has_function_privilege('service_role',v_function,'EXECUTE') THEN
      RAISE EXCEPTION 'Trigger-only function still has direct API EXECUTE: %', v_signature;
    END IF;
  END LOOP;

  IF NOT has_function_privilege('anon','public.admin_unreviewed_fixture()','EXECUTE') THEN
    RAISE EXCEPTION 'An unreviewed admin_* function was unexpectedly changed';
  END IF;
END
$assert$;

-- Authenticated admin reaches the helper only through the guarded settlement RPC.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $admin_call$
DECLARE result jsonb;
BEGIN
  result := public.admin_settle_competition('00000000-0000-4000-8000-000000000099'::uuid);
  IF result->>'internal_helper_called' IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'Admin settlement did not reach its internal helper';
  END IF;
END
$admin_call$;
RESET ROLE;

-- A normal authenticated member cannot pass the guard.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $member_call$
BEGIN
  BEGIN
    PERFORM public.admin_settle_competition('00000000-0000-4000-8000-000000000099'::uuid);
    RAISE EXCEPTION 'Non-admin unexpectedly executed admin settlement';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$member_call$;
RESET ROLE;

SELECT 'explicit SECURITY DEFINER RPC ACL regression tests passed' AS result;
