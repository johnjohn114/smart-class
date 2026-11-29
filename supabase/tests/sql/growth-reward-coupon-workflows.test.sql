-- Isolated regression test for the production growth reward coupon RPCs.
-- Run only in a fresh disposable PostgreSQL database as postgres.
-- The two RPC bodies below mirror the current production definitions; no
-- connection to the hosted Supabase project is made by this test.

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS dblink;
CREATE SCHEMA auth;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

CREATE TABLE auth.users (id uuid PRIMARY KEY);
CREATE TABLE public.visitor_accounts (id uuid PRIMARY KEY REFERENCES auth.users(id));

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id),
  growth_points integer NOT NULL DEFAULT 0,
  growth_level text NOT NULL DEFAULT 'newbie'
);
CREATE TABLE public.growth_levels (
  code text PRIMARY KEY,
  min_points integer NOT NULL
);
CREATE TABLE public.growth_achievements (
  id uuid PRIMARY KEY
);
CREATE TABLE public.growth_user_achievements (
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  PRIMARY KEY(user_id,achievement_id)
);
CREATE TABLE public.growth_point_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  amount integer NOT NULL,
  reason text NOT NULL,
  source_type text,
  source_id text,
  source_key text UNIQUE,
  admin_user_id uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.growth_rewards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL UNIQUE,
  title text NOT NULL,
  description text,
  icon text NOT NULL DEFAULT '🎁',
  category text NOT NULL DEFAULT 'other',
  reward_type text NOT NULL DEFAULT 'coupon' CHECK (reward_type='coupon'),
  point_cost integer NOT NULL CHECK (point_cost>0),
  min_level text,
  required_achievement_id uuid,
  user_limit integer,
  total_limit integer,
  coupon_title text,
  coupon_description text,
  coupon_discount text,
  coupon_expires_days integer,
  available_from timestamptz,
  available_until timestamptz,
  redeemed_count integer NOT NULL DEFAULT 0,
  sort_order integer NOT NULL DEFAULT 0,
  enabled boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.coupons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.visitor_accounts(id),
  title text NOT NULL,
  description text,
  code text NOT NULL,
  discount text,
  expires_at timestamptz,
  used boolean NOT NULL DEFAULT false,
  used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.growth_reward_redemptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reward_id uuid NOT NULL REFERENCES public.growth_rewards(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  point_cost integer NOT NULL CHECK(point_cost>0),
  status text NOT NULL DEFAULT 'redeemed' CHECK(status IN ('redeemed','cancelled')),
  coupon_id uuid REFERENCES public.coupons(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  title text NOT NULL,
  content text NOT NULL,
  type text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.award_growth_points(
  p_user_id uuid,p_amount integer,p_reason text,p_source_type text DEFAULT 'manual',
  p_source_id text DEFAULT NULL,p_source_key text DEFAULT NULL,p_admin_user_id uuid DEFAULT NULL
) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE v_points integer;
BEGIN
  IF p_user_id IS NULL OR p_amount=0 THEN RAISE EXCEPTION '積分資料無效'; END IF;
  SELECT growth_points INTO v_points FROM public.profiles WHERE id=p_user_id FOR UPDATE;
  IF v_points IS NULL THEN RAISE EXCEPTION '找不到會員'; END IF;
  IF v_points+p_amount<0 THEN RAISE EXCEPTION '積分不足，無法扣除'; END IF;
  UPDATE public.profiles SET growth_points=v_points+p_amount WHERE id=p_user_id;
  INSERT INTO public.growth_point_transactions(user_id,amount,reason,source_type,source_id,source_key,admin_user_id)
  VALUES(p_user_id,p_amount,p_reason,p_source_type,p_source_id,p_source_key,p_admin_user_id);
  RETURN v_points+p_amount;
END;
$fn$;

-- Production RPC: redeem_growth_reward(uuid).
CREATE OR REPLACE FUNCTION public.redeem_growth_reward(p_reward_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  r public.growth_rewards%rowtype;
  p public.profiles%rowtype;
  unlocked boolean := false;
  user_count integer := 0;
  coupon uuid;
  new_points integer;
  coupon_code text;
  coupon_expires timestamptz;
  level_ok boolean := false;
  now_ts timestamptz := now();
begin
  if uid is null then raise exception '請先登入'; end if;
  select * into r from public.growth_rewards where id=p_reward_id and enabled=true for update;
  if r.id is null then raise exception '找不到可兌換的獎勵'; end if;
  if r.available_from is not null and r.available_from > now_ts then raise exception '此獎勵尚未開始兌換'; end if;
  if r.available_until is not null and r.available_until < now_ts then raise exception '此獎勵已結束兌換'; end if;
  select * into p from public.profiles where id=uid for update;
  if p.id is null then raise exception '找不到會員'; end if;
  if coalesce(p.growth_points,0) < r.point_cost then
    raise exception '積分不足，還需要 % 點', r.point_cost-coalesce(p.growth_points,0);
  end if;
  select exists(select 1 from public.growth_levels g where g.code=r.min_level
    and g.min_points <= coalesce(p.growth_points,0)) into level_ok;
  if r.min_level is not null and not level_ok then raise exception '會員等級不足，需達到 %', r.min_level; end if;
  if r.required_achievement_id is not null then
    select exists(select 1 from public.growth_user_achievements
      where user_id=uid and achievement_id=r.required_achievement_id) into unlocked;
    if not unlocked then raise exception '尚未解鎖指定成就'; end if;
  end if;
  select count(*) into user_count from public.growth_reward_redemptions
  where reward_id=r.id and user_id=uid and status='redeemed';
  if r.user_limit is not null and user_count >= r.user_limit then raise exception '已達此獎勵的個人兌換上限'; end if;
  if r.total_limit is not null and coalesce(r.redeemed_count,0) >= r.total_limit then raise exception '此獎勵已兌換完畢'; end if;
  new_points := coalesce(p.growth_points,0) - r.point_cost;
  perform public.award_growth_points(uid,-r.point_cost,'兌換獎勵：'||r.title,'reward',r.id::text,
    'reward:'||r.id::text||':'||uid::text||':'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS'),null);
  coupon_code := upper(substr(regexp_replace(coalesce(r.code,'REWARD'),'[^A-Za-z0-9]','','g'),1,12))
    || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  if r.coupon_expires_days is not null then
    coupon_expires := now_ts + make_interval(days=>r.coupon_expires_days);
  elsif r.available_until is not null then coupon_expires := r.available_until; end if;
  insert into public.coupons(user_id,title,description,code,discount,expires_at)
  values(uid,coalesce(nullif(r.coupon_title,''),r.title),coalesce(r.coupon_description,r.description),
    coupon_code,r.coupon_discount,coupon_expires) returning id into coupon;
  insert into public.growth_reward_redemptions(reward_id,user_id,point_cost,status,coupon_id)
  values(r.id,uid,r.point_cost,'redeemed',coupon);
  update public.growth_rewards set redeemed_count=coalesce(redeemed_count,0)+1,updated_at=now() where id=r.id;
  insert into public.notifications(user_id,title,content,type)
  values(uid,'🎁 獎勵兌換成功','你已使用 '||r.point_cost||' 點兌換「'||r.title||'」，優惠券已加入「我的 → 我的優惠券」。','優惠券');
  return jsonb_build_object('success',true,'reward_id',r.id,'coupon_id',coupon,
    'remaining_points',new_points,'category',r.category);
end;
$function$;

-- Production RPC: use_growth_coupon(uuid).
CREATE OR REPLACE FUNCTION public.use_growth_coupon(p_coupon_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_coupon public.coupons%rowtype;
begin
  if v_user_id is null then return jsonb_build_object('success',false,'error','請先登入'); end if;
  select * into v_coupon from public.coupons where id=p_coupon_id for update;
  if not found then return jsonb_build_object('success',false,'error','找不到這張優惠券'); end if;
  if v_coupon.user_id <> v_user_id then return jsonb_build_object('success',false,'error','無權使用這張優惠券'); end if;
  if v_coupon.used then return jsonb_build_object('success',false,'error','這張優惠券已使用'); end if;
  if v_coupon.expires_at is not null and v_coupon.expires_at < now()
    then return jsonb_build_object('success',false,'error','這張優惠券已過期'); end if;
  update public.coupons set used=true,used_at=now() where id=v_coupon.id;
  insert into public.notifications(user_id,title,content,type)
  values(v_user_id,'🎟️ 優惠券已使用','你已使用優惠券：'||coalesce(v_coupon.title,v_coupon.code),'優惠券');
  return jsonb_build_object('success',true,'coupon_id',v_coupon.id,'code',v_coupon.code,'used_at',now());
end;
$function$;

INSERT INTO public.growth_levels(code,min_points) VALUES('newbie',0),('active',10);
INSERT INTO auth.users(id) VALUES
 ('00000000-0000-4000-8000-000000000001'),
 ('00000000-0000-4000-8000-000000000002'),
 ('00000000-0000-4000-8000-000000000003'),
 ('00000000-0000-4000-8000-000000000004'),
 ('00000000-0000-4000-8000-000000000005');
INSERT INTO public.visitor_accounts(id) SELECT id FROM auth.users;
INSERT INTO public.profiles(id,growth_points,growth_level) VALUES
 ('00000000-0000-4000-8000-000000000001',100,'active'),
 ('00000000-0000-4000-8000-000000000002',5,'newbie'),
 ('00000000-0000-4000-8000-000000000003',100,'active'),
 ('00000000-0000-4000-8000-000000000004',100,'active'),
 ('00000000-0000-4000-8000-000000000005',100,'active');

INSERT INTO public.growth_rewards(id,code,title,point_cost,min_level,coupon_title,coupon_discount,coupon_expires_days)
VALUES
 ('10000000-0000-4000-8000-000000000001','TEST-SUCCESS','成功兌換測試',30,'newbie','測試優惠券','九折',30),
 ('10000000-0000-4000-8000-000000000002','TEST-INSUFFICIENT','積分不足測試',30,'newbie',null,null,30),
 ('10000000-0000-4000-8000-000000000003','TEST-USER-LIMIT','個人上限測試',10,'newbie',null,null,30),
 ('10000000-0000-4000-8000-000000000004','TEST-TOTAL-LIMIT','總量上限測試',10,'newbie',null,null,30),
 ('10000000-0000-4000-8000-000000000005','TEST-EXPIRED','過期券測試',10,'newbie',null,null,30);

UPDATE public.growth_rewards SET user_limit=1 WHERE id='10000000-0000-4000-8000-000000000003';
UPDATE public.growth_rewards SET total_limit=1,redeemed_count=1 WHERE id='10000000-0000-4000-8000-000000000004';
INSERT INTO public.growth_reward_redemptions(reward_id,user_id,point_cost,status)
VALUES('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000003',10,'redeemed');

-- Success: points, coupon, redemption row and reward counter move together.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $success$
DECLARE result jsonb; v_coupon_id uuid;
BEGIN
  result:=public.redeem_growth_reward('10000000-0000-4000-8000-000000000001');
  v_coupon_id:=(result->>'coupon_id')::uuid;
  IF result->>'success'<>'true'
     OR (SELECT growth_points FROM public.profiles WHERE id=auth.uid())<>70
     OR (SELECT count(*) FROM public.coupons WHERE id=v_coupon_id AND user_id=auth.uid() AND used=false)<>1
     OR (SELECT count(*) FROM public.growth_reward_redemptions WHERE reward_id='10000000-0000-4000-8000-000000000001' AND user_id=auth.uid() AND coupon_id=v_coupon_id AND status='redeemed')<>1
     OR (SELECT redeemed_count FROM public.growth_rewards WHERE id='10000000-0000-4000-8000-000000000001')<>1
     OR (SELECT count(*) FROM public.growth_point_transactions WHERE user_id=auth.uid() AND amount=-30)<>1 THEN
    RAISE EXCEPTION 'FAIL: successful redemption did not update points/coupon/ledger/counter consistently';
  END IF;
END
$success$;

-- Insufficient balance must fail atomically.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
DO $insufficient$
BEGIN
  BEGIN
    PERFORM public.redeem_growth_reward('10000000-0000-4000-8000-000000000002');
    RAISE EXCEPTION 'FAIL: insufficient balance was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='FAIL: insufficient balance was accepted' THEN RAISE; END IF;
  END;
  IF (SELECT growth_points FROM public.profiles WHERE id=auth.uid())<>5
     OR EXISTS(SELECT 1 FROM public.growth_reward_redemptions WHERE reward_id='10000000-0000-4000-8000-000000000002' AND user_id=auth.uid())
     OR EXISTS(SELECT 1 FROM public.coupons WHERE user_id=auth.uid()) THEN
    RAISE EXCEPTION 'FAIL: insufficient-balance attempt left partial changes';
  END IF;
END
$insufficient$;

-- Personal redemption limit.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
DO $user_limit$
BEGIN
  BEGIN
    PERFORM public.redeem_growth_reward('10000000-0000-4000-8000-000000000003');
    RAISE EXCEPTION 'FAIL: personal redemption limit was ignored';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='FAIL: personal redemption limit was ignored' THEN RAISE; END IF;
  END;
  IF (SELECT growth_points FROM public.profiles WHERE id=auth.uid())<>100 THEN
    RAISE EXCEPTION 'FAIL: personal-limit rejection changed points';
  END IF;
END
$user_limit$;

-- Global redemption limit.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
DO $total_limit$
BEGIN
  BEGIN
    PERFORM public.redeem_growth_reward('10000000-0000-4000-8000-000000000004');
    RAISE EXCEPTION 'FAIL: total redemption limit was ignored';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='FAIL: total redemption limit was ignored' THEN RAISE; END IF;
  END;
  IF (SELECT growth_points FROM public.profiles WHERE id=auth.uid())<>100 THEN
    RAISE EXCEPTION 'FAIL: total-limit rejection changed points';
  END IF;
END
$total_limit$;

-- Coupon use: owner mismatch, successful one-time use, duplicate use, expiry.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
DO $coupon_use$
DECLARE coupon_id uuid; result jsonb;
BEGIN
  SELECT id INTO coupon_id FROM public.coupons
  WHERE user_id=auth.uid() AND code LIKE 'TESTSUCCESS-%' LIMIT 1;
  IF coupon_id IS NULL THEN RAISE EXCEPTION 'FAIL: success coupon fixture missing'; END IF;

  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000005',false);
  result:=public.use_growth_coupon(coupon_id);
  IF result->>'success'<>'false' OR result->>'error'<>'無權使用這張優惠券' THEN
    RAISE EXCEPTION 'FAIL: another member used this coupon';
  END IF;

  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
  result:=public.use_growth_coupon(coupon_id);
  IF result->>'success'<>'true' OR NOT (SELECT used FROM public.coupons WHERE id=coupon_id) THEN
    RAISE EXCEPTION 'FAIL: coupon owner could not use their valid coupon';
  END IF;
  result:=public.use_growth_coupon(coupon_id);
  IF result->>'success'<>'false' OR result->>'error'<>'這張優惠券已使用' THEN
    RAISE EXCEPTION 'FAIL: coupon was usable more than once';
  END IF;

  INSERT INTO public.coupons(user_id,title,code,expires_at)
  VALUES(auth.uid(),'過期測試','EXPIRED-TEST',now()-interval '1 day') RETURNING id INTO coupon_id;
  result:=public.use_growth_coupon(coupon_id);
  IF result->>'success'<>'false' OR result->>'error'<>'這張優惠券已過期'
     OR (SELECT used FROM public.coupons WHERE id=coupon_id) THEN
    RAISE EXCEPTION 'FAIL: expired coupon was accepted or marked used';
  END IF;
END
$coupon_use$;

DO $final$
BEGIN
  IF (SELECT count(*) FROM public.notifications WHERE type='優惠券')<2 THEN
    RAISE EXCEPTION 'FAIL: expected redemption and use notifications';
  END IF;
END
$final$;


-- True multi-session concurrency checks (disposable CI database only).
-- dblink opens independent PostgreSQL sessions so FOR UPDATE contention is real.
INSERT INTO auth.users(id) VALUES
 ('00000000-0000-4000-8000-000000000006'),
 ('00000000-0000-4000-8000-000000000007');
INSERT INTO public.visitor_accounts(id)
SELECT id FROM auth.users
WHERE id IN (
 '00000000-0000-4000-8000-000000000006',
 '00000000-0000-4000-8000-000000000007'
);
INSERT INTO public.profiles(id,growth_points,growth_level) VALUES
 ('00000000-0000-4000-8000-000000000006',100,'active'),
 ('00000000-0000-4000-8000-000000000007',100,'active');

CREATE OR REPLACE FUNCTION public.test_redeem_result(p_reward_id uuid)
RETURNS jsonb LANGUAGE plpgsql
AS $test$
BEGIN
  RETURN public.redeem_growth_reward(p_reward_id);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success',false,'error',SQLERRM);
END;
$test$;

CREATE OR REPLACE FUNCTION public.test_pause_coupon_write()
RETURNS trigger LANGUAGE plpgsql
AS $test$
BEGIN
  PERFORM pg_sleep(1);
  RETURN NEW;
END;
$test$;

-- Hold the first redemption inside its transaction after it has locked the reward.
INSERT INTO public.growth_rewards(
  id,code,title,point_cost,min_level,total_limit,coupon_title,coupon_expires_days
) VALUES (
 '10000000-0000-4000-8000-000000000006',
 'RACE-REDEEM','並發兌換測試',10,'newbie',1,'並發測試券',30
);
CREATE TRIGGER test_pause_race_redemption
BEFORE INSERT ON public.coupons
FOR EACH ROW
WHEN (NEW.code LIKE 'RACEREDEEM-%')
EXECUTE FUNCTION public.test_pause_coupon_write();

DO $concurrent_redeem$
DECLARE
  result_a jsonb;
  result_b jsonb;
  success_count integer;
BEGIN
  PERFORM dblink_connect('redeem_a','dbname='||current_database());
  PERFORM dblink_connect('redeem_b','dbname='||current_database());
  PERFORM dblink_exec('redeem_a',
    'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000006''');
  PERFORM dblink_exec('redeem_b',
    'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000007''');

  IF dblink_send_query('redeem_a',
    $$SELECT public.test_redeem_result('10000000-0000-4000-8000-000000000006')$$) <> 1
     OR dblink_send_query('redeem_b',
    $$SELECT public.test_redeem_result('10000000-0000-4000-8000-000000000006')$$) <> 1 THEN
    RAISE EXCEPTION 'FAIL: could not start concurrent redemption sessions';
  END IF;

  SELECT result INTO result_a
  FROM dblink_get_result('redeem_a') AS t(result jsonb);
  SELECT result INTO result_b
  FROM dblink_get_result('redeem_b') AS t(result jsonb);

  success_count :=
    (CASE WHEN result_a->>'success'='true' THEN 1 ELSE 0 END) +
    (CASE WHEN result_b->>'success'='true' THEN 1 ELSE 0 END);

  IF success_count <> 1
     OR (SELECT redeemed_count FROM public.growth_rewards
         WHERE id='10000000-0000-4000-8000-000000000006') <> 1
     OR (SELECT count(*) FROM public.growth_reward_redemptions
         WHERE reward_id='10000000-0000-4000-8000-000000000006'
           AND status='redeemed') <> 1
     OR (SELECT count(*) FROM public.coupons
         WHERE title='並發測試券') <> 1
     OR (SELECT sum(growth_points) FROM public.profiles
         WHERE id IN (
           '00000000-0000-4000-8000-000000000006',
           '00000000-0000-4000-8000-000000000007'
         )) <> 190 THEN
    RAISE EXCEPTION 'FAIL: concurrent redemptions exceeded total_limit or left inconsistent data; results %, %',
      result_a,result_b;
  END IF;

  PERFORM dblink_disconnect('redeem_a');
  PERFORM dblink_disconnect('redeem_b');
END;
$concurrent_redeem$;

DROP TRIGGER test_pause_race_redemption ON public.coupons;

-- The same coupon must be consumable by only one of two simultaneous sessions.
INSERT INTO public.coupons(user_id,title,code,discount)
VALUES (
 '00000000-0000-4000-8000-000000000001',
 '並發使用測試券','RACE-USE','測試'
);
CREATE TRIGGER test_pause_race_coupon_use
BEFORE UPDATE ON public.coupons
FOR EACH ROW
WHEN (OLD.code='RACE-USE' AND OLD.used=false AND NEW.used=true)
EXECUTE FUNCTION public.test_pause_coupon_write();

DO $concurrent_use$
DECLARE
  coupon_id uuid;
  result_a jsonb;
  result_b jsonb;
  success_count integer;
BEGIN
  SELECT id INTO coupon_id FROM public.coupons WHERE code='RACE-USE';
  PERFORM dblink_connect('use_a','dbname='||current_database());
  PERFORM dblink_connect('use_b','dbname='||current_database());
  PERFORM dblink_exec('use_a',
    'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000001''');
  PERFORM dblink_exec('use_b',
    'SET request.jwt.claim.sub = ''00000000-0000-4000-8000-000000000001''');

  IF dblink_send_query('use_a',
    format('SELECT public.use_growth_coupon(%L::uuid)',coupon_id)) <> 1
     OR dblink_send_query('use_b',
    format('SELECT public.use_growth_coupon(%L::uuid)',coupon_id)) <> 1 THEN
    RAISE EXCEPTION 'FAIL: could not start concurrent coupon-use sessions';
  END IF;

  SELECT result INTO result_a
  FROM dblink_get_result('use_a') AS t(result jsonb);
  SELECT result INTO result_b
  FROM dblink_get_result('use_b') AS t(result jsonb);

  success_count :=
    (CASE WHEN result_a->>'success'='true' THEN 1 ELSE 0 END) +
    (CASE WHEN result_b->>'success'='true' THEN 1 ELSE 0 END);

  IF success_count <> 1
     OR (SELECT used FROM public.coupons WHERE id=coupon_id) IS DISTINCT FROM true
     OR (SELECT count(*) FROM public.notifications
         WHERE user_id='00000000-0000-4000-8000-000000000001'
           AND title='🎟️ 優惠券已使用'
           AND content LIKE '%並發使用測試券%') <> 1 THEN
    RAISE EXCEPTION 'FAIL: concurrent coupon use was not exactly-once; results %, %',
      result_a,result_b;
  END IF;

  PERFORM dblink_disconnect('use_a');
  PERFORM dblink_disconnect('use_b');
END;
$concurrent_use$;

DROP TRIGGER test_pause_race_coupon_use ON public.coupons;
DROP FUNCTION public.test_pause_coupon_write();
DROP FUNCTION public.test_redeem_result(uuid);

SELECT 'PASS: coupon redemption/use and multi-session concurrency regression scenarios' AS result;
