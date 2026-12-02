-- Run after the anon SECURITY DEFINER ACL migration in a disposable database.
DO $assert$
BEGIN
  IF has_function_privilege('anon','public.admin_test_fixture()','EXECUTE') THEN
    RAISE EXCEPTION 'anon still has execute on admin SECURITY DEFINER RPC';
  END IF;
  IF NOT has_function_privilege('authenticated','public.admin_test_fixture()','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated admin RPC grant was not preserved';
  END IF;
  IF has_function_privilege('anon','public.complete_growth_task(text)','EXECUTE') THEN
    RAISE EXCEPTION 'anon still has execute on member-only growth RPC';
  END IF;
  IF NOT has_function_privilege('authenticated','public.complete_growth_task(text)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated growth RPC grant was not preserved';
  END IF;
  IF NOT has_function_privilege('anon','public.increment_download_count(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'public download count RPC unexpectedly became private';
  END IF;
  IF has_function_privilege('anon','public.ensure_visitor_profile()','EXECUTE')
     OR has_function_privilege('authenticated','public.ensure_visitor_profile()','EXECUTE') THEN
    RAISE EXCEPTION 'trigger-only function still has direct API execution';
  END IF;
END
$assert$;
