-- Read-only regression assertions for profile growth protection grants.
DO $test$
BEGIN
  IF has_function_privilege('anon',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'member-facing roles must not execute award_growth_points';
  END IF;
  IF NOT has_function_privilege('service_role',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must retain award_growth_points execution';
  END IF;

  IF has_function_privilege('anon', 'public.refresh_growth_level(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.refresh_growth_level(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'member-facing roles must not execute refresh_growth_level';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.refresh_growth_level(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must retain refresh_growth_level execution';
  END IF;

  IF has_function_privilege('anon', 'public.check_growth_achievements(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.check_growth_achievements(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'member-facing roles must not pass arbitrary user ids to check_growth_achievements';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.check_growth_achievements(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must retain check_growth_achievements execution';
  END IF;

  IF has_function_privilege('anon', 'public.growth_registration_reward()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.growth_registration_reward()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.growth_result_reward()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.growth_result_reward()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.check_competition_registration_rules()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.check_competition_registration_rules()', 'EXECUTE') THEN
    RAISE EXCEPTION 'trigger-only functions must not be directly executable by API roles';
  END IF;
END;
$test$;
