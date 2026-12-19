-- Disposable regression fixture for the competition registration serialization migration.
-- Run as postgres in a fresh PostgreSQL 17 database from the repository root.
-- This file never connects to hosted Supabase.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$roles$;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY,email text);
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;

CREATE TABLE public.profiles(
  id uuid PRIMARY KEY REFERENCES auth.users(id),
  role text NOT NULL DEFAULT 'member',
  member_no integer,
  nickname text
);
CREATE TABLE public.competitions(
  id uuid PRIMARY KEY,
  name text NOT NULL,
  published boolean NOT NULL DEFAULT true,
  registration_deadline timestamptz,
  registration_capacity integer,
  registration_approval boolean NOT NULL DEFAULT false,
  waitlist_enabled boolean NOT NULL DEFAULT true
);
CREATE TABLE public.competition_registrations(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES public.competitions(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  member_no integer,
  nickname text NOT NULL,
  email text,
  note text,
  status text NOT NULL DEFAULT 'active',
  custom_fields jsonb NOT NULL DEFAULT '{}'::jsonb,
  cancelled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(competition_id,user_id)
);
CREATE TABLE public.competition_waitlist(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES public.competitions(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  member_no integer,
  nickname text,
  email text,
  note text,
  position integer NOT NULL,
  status text NOT NULL DEFAULT 'waiting'
    CHECK(status IN ('waiting','promoted','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  promoted_at timestamptz,
  UNIQUE(competition_id,user_id)
);

-- The migration replaces this trigger function with the serialized version.
CREATE OR REPLACE FUNCTION public.check_competition_registration_rules()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$ BEGIN RETURN NEW; END $$;
CREATE TRIGGER competition_registration_rules
BEFORE INSERT OR UPDATE ON public.competition_registrations
FOR EACH ROW EXECUTE FUNCTION public.check_competition_registration_rules();

\ir ../../migrations/202611290001_competition_registration_capacity_serialization.sql

INSERT INTO auth.users(id,email) VALUES
 ('00000000-0000-4000-8000-000000000001','member1@example.test'),
 ('00000000-0000-4000-8000-000000000002','member2@example.test'),
 ('00000000-0000-4000-8000-000000000003','admin@example.test'),
 ('00000000-0000-4000-8000-000000000004','member4@example.test');
INSERT INTO public.profiles(id,role,member_no,nickname) VALUES
 ('00000000-0000-4000-8000-000000000001','member',1,'會員一'),
 ('00000000-0000-4000-8000-000000000002','member',2,'會員二'),
 ('00000000-0000-4000-8000-000000000003','admin',3,'管理員'),
 ('00000000-0000-4000-8000-000000000004','member',4,'會員四');

-- Capacity enforcement, approval status, and cancellation seat release.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval)
VALUES('10000000-0000-4000-8000-000000000001','容量測試',1,false);
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','會員一','active');
DO $capacity_reject$
BEGIN
  BEGIN
    INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
    VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','會員二','active');
    RAISE EXCEPTION 'expected capacity rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected capacity rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%名額已滿%' THEN RAISE; END IF;
  END;
END
$capacity_reject$;
UPDATE public.competition_registrations
SET status='cancelled',cancelled_at=now()
WHERE competition_id='10000000-0000-4000-8000-000000000001'
  AND user_id='00000000-0000-4000-8000-000000000001';
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','會員二','active');
DO $approved_status$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000001'
        AND user_id='00000000-0000-4000-8000-000000000002') <> 'approved' THEN
    RAISE EXCEPTION 'registration trigger did not return approved status';
  END IF;
END
$approved_status$;

-- Approval mode still returns pending, and the deadline is enforced.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval,registration_deadline)
VALUES('10000000-0000-4000-8000-000000000002','審核測試',3,true,now()+interval '1 day');
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000004','會員四','active');
DO $pending_status$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000002'
        AND user_id='00000000-0000-4000-8000-000000000004') <> 'pending' THEN
    RAISE EXCEPTION 'registration trigger did not return pending status';
  END IF;
END
$pending_status$;
UPDATE public.competitions SET registration_deadline=now()-interval '1 second'
WHERE id='10000000-0000-4000-8000-000000000002';

-- Existing member edits and admin review remain valid after the deadline.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
UPDATE public.competition_registrations
SET note='截止後仍可修改既有資料'
WHERE competition_id='10000000-0000-4000-8000-000000000002'
  AND user_id='00000000-0000-4000-8000-000000000004';
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
UPDATE public.competition_registrations
SET status='approved'
WHERE competition_id='10000000-0000-4000-8000-000000000002'
  AND user_id='00000000-0000-4000-8000-000000000004';
DO $post_deadline_review$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000002'
        AND user_id='00000000-0000-4000-8000-000000000004') <> 'approved' THEN
    RAISE EXCEPTION 'admin review after deadline failed';
  END IF;
  IF (SELECT note FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000002'
        AND user_id='00000000-0000-4000-8000-000000000004') <> '截止後仍可修改既有資料' THEN
    RAISE EXCEPTION 'member edit after deadline failed';
  END IF;
END
$post_deadline_review$;

-- A member editing an already-approved row after the deadline must keep the
-- approved state (the frontend omits status for ordinary edits).
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
UPDATE public.competition_registrations
SET note='核准後截止日仍可修改資料'
WHERE competition_id='10000000-0000-4000-8000-000000000002'
  AND user_id='00000000-0000-4000-8000-000000000004';
DO $approved_edit_after_deadline$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000002'
        AND user_id='00000000-0000-4000-8000-000000000004') <> 'approved' THEN
    RAISE EXCEPTION 'editing approved registration changed its status';
  END IF;
END
$approved_edit_after_deadline$;

-- Even a status-preserving update cannot move a registration to another event.
INSERT INTO public.competitions(id,name,registration_capacity)
VALUES('10000000-0000-4000-8000-000000000006','不可轉移測試',5);
DO $immutable_registration$
BEGIN
  BEGIN
    UPDATE public.competition_registrations
       SET competition_id='10000000-0000-4000-8000-000000000006'
     WHERE competition_id='10000000-0000-4000-8000-000000000002'
       AND user_id='00000000-0000-4000-8000-000000000004';
    RAISE EXCEPTION 'expected immutable registration rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected immutable registration rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%不可變更報名所屬活動或會員%' THEN RAISE; END IF;
  END;
END
$immutable_registration$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $deadline_reject$
BEGIN
  BEGIN
    INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
    VALUES('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','會員一','active');
    RAISE EXCEPTION 'expected deadline rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected deadline rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%報名已截止%' THEN RAISE; END IF;
  END;
END
$deadline_reject$;

-- Reactivation must use the competition-first RPC; direct PATCH is rejected.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval,registration_deadline)
VALUES('10000000-0000-4000-8000-000000000008','安全重新報名測試',2,false,now()+interval '1 day');
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000008','00000000-0000-4000-8000-000000000001','會員一','active');
UPDATE public.competition_registrations SET status='cancelled',cancelled_at=now()
WHERE competition_id='10000000-0000-4000-8000-000000000008'
  AND user_id='00000000-0000-4000-8000-000000000001';
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $direct_reactivation_rejected$
BEGIN
  BEGIN
    UPDATE public.competition_registrations SET status='active',cancelled_at=NULL
    WHERE competition_id='10000000-0000-4000-8000-000000000008'
      AND user_id='00000000-0000-4000-8000-000000000001';
    RAISE EXCEPTION 'expected direct reactivation rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected direct reactivation rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%請使用安全的重新報名流程%' THEN RAISE; END IF;
  END;
END
$direct_reactivation_rejected$;
DO $serialized_reactivation$
DECLARE result jsonb;
BEGIN
  result:=public.reactivate_competition_registration(
    '10000000-0000-4000-8000-000000000008','會員一','重新報名測試','{"division":"A"}'::jsonb
  );
  IF (result->>'status')<>'approved' THEN RAISE EXCEPTION 'serialized reactivation status mismatch'; END IF;
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000008'
        AND user_id='00000000-0000-4000-8000-000000000001')<>'approved' THEN
    RAISE EXCEPTION 'serialized reactivation did not update the row';
  END IF;
  IF (SELECT cancelled_at FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000008'
        AND user_id='00000000-0000-4000-8000-000000000001') IS NOT NULL THEN
    RAISE EXCEPTION 'serialized reactivation did not clear cancelled_at';
  END IF;
  IF (SELECT custom_fields FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000008'
        AND user_id='00000000-0000-4000-8000-000000000001')<>'{"division":"A"}'::jsonb THEN
    RAISE EXCEPTION 'serialized reactivation did not save custom fields';
  END IF;
END
$serialized_reactivation$;

-- Waitlist idempotency, cancelled-row reactivation, promotion and trigger status.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval)
VALUES('10000000-0000-4000-8000-000000000003','候補測試',1,false);
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','會員一','active');

-- Member two has a historical cancelled registration. Promotion must reactivate
-- that row instead of violating UNIQUE (competition_id, user_id).
UPDATE public.competitions SET registration_capacity=2
WHERE id='10000000-0000-4000-8000-000000000003';
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000002','會員二舊暱稱','active');
UPDATE public.competition_registrations
SET status='cancelled', cancelled_at=now()
WHERE competition_id='10000000-0000-4000-8000-000000000003'
  AND user_id='00000000-0000-4000-8000-000000000002';
UPDATE public.competitions SET registration_capacity=1
WHERE id='10000000-0000-4000-8000-000000000003';
-- A profile without a nickname must not create an unpromotable waitlist row.
UPDATE public.profiles SET nickname=NULL
WHERE id='00000000-0000-4000-8000-000000000004';
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
DO $waitlist_nickname_required$
BEGIN
  BEGIN
    PERFORM public.join_competition_waitlist('10000000-0000-4000-8000-000000000003',NULL);
    RAISE EXCEPTION 'expected missing nickname rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected missing nickname rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%請先設定會員暱稱%' THEN RAISE; END IF;
  END;
END
$waitlist_nickname_required$;
UPDATE public.profiles SET nickname='會員四'
WHERE id='00000000-0000-4000-8000-000000000004';

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
DO $waitlist_flow$
DECLARE first_join jsonb; second_join jsonb; wait_id uuid;
BEGIN
  first_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003',NULL);
  second_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003',NULL);
  IF coalesce((first_join->>'position')::integer,0)<>1
     OR coalesce((second_join->>'already')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'waitlist join is not idempotent or position is incorrect';
  END IF;
  wait_id:=(first_join->>'waitlist_id')::uuid;
  second_join:=public.leave_competition_waitlist('10000000-0000-4000-8000-000000000003');
  IF coalesce((second_join->>'success')::boolean,false) IS NOT TRUE
     OR (SELECT status FROM public.competition_waitlist WHERE id=wait_id)<>'cancelled' THEN
    RAISE EXCEPTION 'member waitlist cancellation failed';
  END IF;
  second_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003','重新加入');
  IF (second_join->>'status')<>'waiting'
     OR (SELECT note FROM public.competition_waitlist WHERE id=wait_id)<>'重新加入' THEN
    RAISE EXCEPTION 'cancelled waitlist entry did not reactivate';
  END IF;
  -- Simulate a legacy waitlist row with missing snapshot fields.
  UPDATE public.competition_waitlist
     SET nickname=NULL, member_no=NULL, email=NULL
   WHERE id=wait_id;

  UPDATE public.competition_registrations SET status='cancelled'
  WHERE competition_id='10000000-0000-4000-8000-000000000003'
    AND user_id='00000000-0000-4000-8000-000000000001';
  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
  first_join:=public.admin_promote_competition_waitlist(wait_id);
  IF (first_join->>'status')<>'approved' THEN
    RAISE EXCEPTION 'promotion did not return trigger-normalized approved status';
  END IF;
  IF (SELECT status FROM public.competition_waitlist WHERE id=wait_id)<>'promoted' THEN
    RAISE EXCEPTION 'waitlist row was not marked promoted';
  END IF;
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002')<>'approved' THEN
    RAISE EXCEPTION 'promoted registration was not approved';
  END IF;
  IF (SELECT count(*) FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002')<>1 THEN
    RAISE EXCEPTION 'promotion duplicated an existing registration row';
  END IF;
  IF (SELECT cancelled_at FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002') IS NOT NULL THEN
    RAISE EXCEPTION 'promotion did not clear cancelled_at on reactivation';
  END IF;
  IF (SELECT nickname FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002')<>'會員二'
     OR (SELECT member_no FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002')<>2 THEN
    RAISE EXCEPTION 'promotion did not fall back to current profile fields';
  END IF;
END
$waitlist_flow$;

-- Unlimited competitions do not get a false full-capacity rejection.
INSERT INTO public.competitions(id,name,registration_capacity)
VALUES('10000000-0000-4000-8000-000000000004','不限名額',NULL);
INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
VALUES('10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','會員一','active'),
      ('10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000002','會員二','active');

-- Zero capacity is treated as unlimited by registration, so it must not
-- expose a meaningless waitlist or allow an admin promotion.
INSERT INTO public.competitions(id,name,registration_capacity,waitlist_enabled)
VALUES('10000000-0000-4000-8000-000000000007','零名額代表不限額',0,true);
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
DO $zero_capacity_waitlist$
BEGIN
  BEGIN
    PERFORM public.join_competition_waitlist('10000000-0000-4000-8000-000000000007',NULL);
    RAISE EXCEPTION 'expected zero-capacity waitlist rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected zero-capacity waitlist rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%沒有設定有限名額%' THEN RAISE; END IF;
  END;
END
$zero_capacity_waitlist$;

-- SECURITY DEFINER waitlist RPCs are not executable by anonymous callers.
DO $waitlist_rpc_acl$
BEGIN
  IF has_function_privilege('anon','public.join_competition_waitlist(uuid,text)','EXECUTE')
     OR has_function_privilege('anon','public.leave_competition_waitlist(uuid)','EXECUTE')
     OR has_function_privilege('anon','public.admin_promote_competition_waitlist(uuid)','EXECUTE')
     OR has_function_privilege('anon','public.reactivate_competition_registration(uuid,text,text,jsonb)','EXECUTE') THEN
    RAISE EXCEPTION 'anonymous role unexpectedly has waitlist RPC execute privilege';
  END IF;
  IF NOT has_function_privilege('authenticated','public.join_competition_waitlist(uuid,text)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.leave_competition_waitlist(uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_promote_competition_waitlist(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'authenticated role is missing waitlist RPC execute privilege';
  END IF;
END
$waitlist_rpc_acl$;


-- True two-session race: only one of two simultaneous members may take the
-- final seat. dblink sessions use the same isolated CI database, never hosted
-- Supabase. A short BEFORE INSERT pause makes the overlap deterministic.
CREATE EXTENSION IF NOT EXISTS dblink;
CREATE OR REPLACE FUNCTION public.test_pause_competition_registration_race()
RETURNS trigger LANGUAGE plpgsql AS $q$
BEGIN
  IF NEW.competition_id='10000000-0000-4000-8000-000000000005' THEN
    PERFORM pg_sleep(1);
  END IF;
  RETURN NEW;
END;
$q$;
CREATE TRIGGER a_test_pause_registration_race
BEFORE INSERT ON public.competition_registrations
FOR EACH ROW EXECUTE FUNCTION public.test_pause_competition_registration_race();

INSERT INTO public.competitions(id,name,registration_capacity)
VALUES('10000000-0000-4000-8000-000000000005','同時搶最後名額',1);

SELECT dblink_connect(
  'registration_race_1',
  'host=127.0.0.1 port=5432 dbname=competition_registration_test user=postgres password=postgres'
);
SELECT dblink_connect(
  'registration_race_2',
  'host=127.0.0.1 port=5432 dbname=competition_registration_test user=postgres password=postgres'
);
SELECT dblink_exec('registration_race_1',
  'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000001''');
SELECT dblink_exec('registration_race_2',
  'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000002''');

SELECT dblink_send_query(
  'registration_race_1',
  $q$WITH ins AS (
      INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
      VALUES('10000000-0000-4000-8000-000000000005','00000000-0000-4000-8000-000000000001','會員一','active')
      RETURNING 1
    ) SELECT count(*)::integer AS inserted FROM ins$q$
);
SELECT dblink_send_query(
  'registration_race_2',
  $q$WITH ins AS (
      INSERT INTO public.competition_registrations(competition_id,user_id,nickname,status)
      VALUES('10000000-0000-4000-8000-000000000005','00000000-0000-4000-8000-000000000002','會員二','active')
      RETURNING 1
    ) SELECT count(*)::integer AS inserted FROM ins$q$
);

CREATE TEMP TABLE registration_race_results(inserted integer NOT NULL);
INSERT INTO registration_race_results
SELECT inserted FROM dblink_get_result('registration_race_1',false) AS r(inserted integer);
INSERT INTO registration_race_results
SELECT inserted FROM dblink_get_result('registration_race_2',false) AS r(inserted integer);

DO $assert_single_winner$
DECLARE winners integer; total integer;
BEGIN
  SELECT coalesce(sum(inserted),0),count(*) INTO winners,total
  FROM registration_race_results;
  IF winners<>1 OR total<>1 THEN
    RAISE EXCEPTION 'expected exactly one successful concurrent registration; successes=%, results=%',winners,total;
  END IF;
  IF (SELECT count(*) FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000005'
        AND status IN ('active','pending','approved'))<>1 THEN
    RAISE EXCEPTION 'concurrent registration race overbooked the final seat';
  END IF;
END
$assert_single_winner$;

SELECT dblink_disconnect('registration_race_1');
SELECT dblink_disconnect('registration_race_2');
DROP TRIGGER a_test_pause_registration_race ON public.competition_registrations;
DROP FUNCTION public.test_pause_competition_registration_race();

\echo 'PASS: competition registration concurrency and single-winner regression checks'

