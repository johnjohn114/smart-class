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

-- Exercise the actual trigger under member, anonymous, and trusted DB roles.
-- A temporary fixture avoids changing any persistent profile rows.
BEGIN;

CREATE TEMP TABLE profile_growth_guard_test (
  id uuid,
  role text,
  member_no text,
  created_at timestamptz,
  growth_points integer,
  growth_level text,
  nickname text
);

CREATE TRIGGER trg_test_protect_profile_fields
BEFORE UPDATE ON pg_temp.profile_growth_guard_test
FOR EACH ROW EXECUTE FUNCTION public.protect_profile_fields();

INSERT INTO pg_temp.profile_growth_guard_test
  (id, role, member_no, created_at, growth_points, growth_level, nickname)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'member', 'TEST-001',
   now(), 10, 'newbie', 'before');

GRANT SELECT, UPDATE ON TABLE pg_temp.profile_growth_guard_test TO authenticated, anon;

-- A normal authenticated member cannot change growth fields or identity fields,
-- but can still update an ordinary profile field.
SELECT set_config('request.jwt.claim.sub',
                  '11111111-1111-4111-8111-111111111111', true);
SET LOCAL ROLE authenticated;

DO $test$
BEGIN
  BEGIN
    UPDATE pg_temp.profile_growth_guard_test
       SET growth_points = 999
     WHERE id = '11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'expected growth_points update to be rejected';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'You are not allowed to modify protected profile fields.' THEN
      RAISE;
    END IF;
  END;

  BEGIN
    UPDATE pg_temp.profile_growth_guard_test
       SET role = 'admin'
     WHERE id = '11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'expected role update to be rejected';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'You are not allowed to modify protected profile fields.' THEN
      RAISE;
    END IF;
  END;

  UPDATE pg_temp.profile_growth_guard_test
     SET nickname = 'member-edit-ok'
   WHERE id = '11111111-1111-4111-8111-111111111111';
END;
$test$;

RESET ROLE;
SET LOCAL ROLE anon;

DO $test$
BEGIN
  BEGIN
    UPDATE pg_temp.profile_growth_guard_test
       SET growth_level = 'admin'
     WHERE id = '11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'expected anon growth_level update to be rejected';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM <> 'You are not allowed to modify protected profile fields.' THEN
      RAISE;
    END IF;
  END;
END;
$test$;

RESET ROLE;

-- Trusted database-owned SECURITY DEFINER execution must still be able to
-- update growth fields; this models the effective role used by reward helpers.
UPDATE pg_temp.profile_growth_guard_test
   SET growth_points = 15, growth_level = 'rookie'
 WHERE id = '11111111-1111-4111-8111-111111111111';

DO $test$
DECLARE
  v_points integer;
  v_level text;
  v_nickname text;
BEGIN
  SELECT growth_points, growth_level, nickname
    INTO v_points, v_level, v_nickname
    FROM pg_temp.profile_growth_guard_test
   WHERE id = '11111111-1111-4111-8111-111111111111';

  IF v_points <> 15 OR v_level <> 'rookie' OR v_nickname <> 'member-edit-ok' THEN
    RAISE EXCEPTION 'trusted growth update or member nickname update did not persist';
  END IF;
END;
$test$;

ROLLBACK;
