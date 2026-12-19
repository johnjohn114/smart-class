-- Candidate only: do not apply to production until a separately approved,
-- correctly versioned migration is generated and the deployment gates are cleared.
-- Restrict direct API execution to reviewed SECURITY DEFINER RPC signatures.
-- The explicit signature allowlists prevent future functions from being silently
-- included merely because their names share an admin_ prefix.

DO $migration$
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
    'public.admin_upsert_video(jsonb)'
  ] LOOP
    v_function := to_regprocedure(v_signature);
    IF v_function IS NULL THEN
      RAISE EXCEPTION 'Expected reviewed admin RPC is missing: %', v_signature;
    END IF;
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', v_function);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', v_function);
  END LOOP;

  -- Internal helper: admin_settle_competition() calls this as its SECURITY DEFINER owner.
  -- It is not an API endpoint and must not be directly executable by API roles.
  FOREACH v_signature IN ARRAY ARRAY[
    'public.admin_apply_competition_rewards(uuid)'
  ] LOOP
    v_function := to_regprocedure(v_signature);
    IF v_function IS NULL THEN
      RAISE EXCEPTION 'Expected internal SECURITY DEFINER helper is missing: %', v_signature;
    END IF;
    EXECUTE format(
      'REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',
      v_function
    );
  END LOOP;

  FOREACH v_signature IN ARRAY ARRAY[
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
      RAISE EXCEPTION 'Expected reviewed member RPC is missing: %', v_signature;
    END IF;
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', v_function);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', v_function);
  END LOOP;

  FOREACH v_signature IN ARRAY ARRAY[
    'public.ensure_visitor_profile()',
    'public.growth_registration_reward()',
    'public.growth_result_reward()',
    'public.check_competition_registration_rules()',
    'public.assign_member_no_and_nickname()'
  ] LOOP
    v_function := to_regprocedure(v_signature);
    IF v_function IS NULL THEN
      RAISE EXCEPTION 'Expected reviewed trigger function is missing: %', v_signature;
    END IF;
    EXECUTE format(
      'REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',
      v_function
    );
  END LOOP;
END
$migration$;
