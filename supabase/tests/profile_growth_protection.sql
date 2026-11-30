-- Read-only regression assertions for the profile growth protection fix.
DO $test$
BEGIN
  IF has_function_privilege('anon',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must not execute award_growth_points';
  END IF;
  IF has_function_privilege('authenticated',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must not execute award_growth_points';
  END IF;
  IF NOT has_function_privilege('service_role',
       'public.award_growth_points(uuid,integer,text,text,text,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must retain award_growth_points execution';
  END IF;

  IF has_function_privilege('anon',
       'public.refresh_growth_level(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must not execute refresh_growth_level';
  END IF;
  IF has_function_privilege('authenticated',
       'public.refresh_growth_level(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'authenticated must not execute refresh_growth_level';
  END IF;
  IF NOT has_function_privilege('service_role',
       'public.refresh_growth_level(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role must retain refresh_growth_level execution';
  END IF;
END;
$test$;
