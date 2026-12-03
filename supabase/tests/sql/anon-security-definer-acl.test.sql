-- Run after the anon SECURITY DEFINER ACL migration in a disposable database.
DO $assert$
DECLARE
  fn_signature text;
BEGIN
  -- Every admin_* SECURITY DEFINER RPC keeps signed-in/backend access but is
  -- removed from anon. A second fixture guards the dynamic prefix matcher.
  FOREACH fn_signature IN ARRAY ARRAY[
    'public.admin_test_fixture()',
    'public.admin_second_fixture()'
  ] LOOP
    IF has_function_privilege('anon',fn_signature,'EXECUTE') THEN
      RAISE EXCEPTION 'anon still has execute on %', fn_signature;
    END IF;
    IF NOT has_function_privilege('authenticated',fn_signature,'EXECUTE')
       OR NOT has_function_privilege('service_role',fn_signature,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated/service_role grant missing on %', fn_signature;
    END IF;
  END LOOP;

  -- Cover every named member-only RPC in the migration's explicit allowlist.
  FOREACH fn_signature IN ARRAY ARRAY[
    'public.check_activity_badges()',
    'public.checkin_competition()',
    'public.close_my_support_ticket()',
    'public.complete_growth_task(text)',
    'public.create_cash_order()',
    'public.is_admin_user()',
    'public.join_competition_waitlist()',
    'public.record_growth_activity()',
    'public.redeem_growth_reward()',
    'public.use_growth_coupon()'
  ] LOOP
    IF has_function_privilege('anon',fn_signature,'EXECUTE') THEN
      RAISE EXCEPTION 'anon still has execute on member-only RPC %', fn_signature;
    END IF;
    IF NOT has_function_privilege('authenticated',fn_signature,'EXECUTE')
       OR NOT has_function_privilege('service_role',fn_signature,'EXECUTE') THEN
      RAISE EXCEPTION 'authenticated/service_role grant missing on member-only RPC %', fn_signature;
    END IF;
  END LOOP;

  -- This public download counter is intentionally retained for logged-out users.
  IF NOT has_function_privilege('anon','public.increment_download_count(uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.increment_download_count(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'public download count RPC unexpectedly became private';
  END IF;

  -- Trigger functions are invoked by table triggers and need no direct EXECUTE
  -- privilege for anon, authenticated, or service_role.
  FOREACH fn_signature IN ARRAY ARRAY[
    'public.ensure_visitor_profile()',
    'public.growth_registration_reward()',
    'public.growth_result_reward()',
    'public.check_competition_registration_rules()',
    'public.protect_profile_fields()',
    'public.assign_member_no_and_nickname()',
    'public.set_competition_publish_time()'
  ] LOOP
    IF has_function_privilege('anon',fn_signature,'EXECUTE')
       OR has_function_privilege('authenticated',fn_signature,'EXECUTE')
       OR has_function_privilege('service_role',fn_signature,'EXECUTE') THEN
      RAISE EXCEPTION 'trigger-only function still has direct API execution: %', fn_signature;
    END IF;
  END LOOP;
END
$assert$;
