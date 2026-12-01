-- Behavioral regression checks for the dedicated growth reward admin fix.
-- Run after growth-function-authorization.test.sql and the new migration.
SELECT set_config('request.jwt.claim.sub','',false);
SET ROLE anon;
DO $anon_denied$
BEGIN
  IF has_function_privilege('anon','public.admin_delete_growth_reward(uuid)','EXECUTE')
     OR has_function_privilege('anon','public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamptz,timestamptz,integer,boolean)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon retains execute on growth reward admin RPCs';
  END IF;
END
$anon_denied$;
RESET ROLE;

-- Authenticated SQL role without a JWT identity must fail closed.
SET ROLE authenticated;
DO $missing_identity$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.admin_delete_growth_reward('00000000-0000-4000-8000-000000000010');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = '只有管理員可以刪除獎勵' THEN denied := true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: delete accepted NULL auth.uid()'; END IF;

  denied := false;
  BEGIN
    PERFORM public.admin_upsert_growth_reward(
      NULL,'null-identity','Null Identity',NULL,'star','test',5,NULL,NULL,NULL,NULL,
      NULL,NULL,NULL,NULL,NULL,NULL,1,true
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = '只有管理員可以管理獎勵' THEN denied := true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: upsert accepted NULL auth.uid()'; END IF;
END
$missing_identity$;
RESET ROLE;

-- Authenticated user ID with no matching profile produces NULL caller_role.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000099',false);
SET ROLE authenticated;
DO $null_role$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.admin_delete_growth_reward('00000000-0000-4000-8000-000000000010');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = '只有管理員可以刪除獎勵' THEN denied := true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: delete accepted NULL profile role'; END IF;
END
$null_role$;
RESET ROLE;

-- A normal member remains denied; a real admin remains functional (covered
-- by the preceding growth-function-authorization fixture's positive test).
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
SET ROLE authenticated;
DO $member_denied$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.admin_upsert_growth_reward(
      NULL,'member-attempt','Member Attempt',NULL,'star','test',5,NULL,NULL,NULL,NULL,
      NULL,NULL,NULL,NULL,NULL,NULL,1,true
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM = '只有管理員可以管理獎勵' THEN denied := true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: member executed admin upsert'; END IF;
END
$member_denied$;
RESET ROLE;

\echo 'PASS: growth reward admin null-guard behavioral tests'
