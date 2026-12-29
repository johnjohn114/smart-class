-- Isolated behavior tests for four Growth RPC bodies copied from the
-- read-only Production catalog on 2026-12-29.
-- Run in a fresh PostgreSQL 17 database as postgres:
-- psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f this-file.sql
-- This includes the existing authorization fixture/migration, then replaces
-- only the four placeholder RPC bodies with the reviewed Production bodies.
-- No Production data or schema is accessed by this test.

\ir growth-function-authorization.test.sql

-- Extend the disposable fixture to match the current Production columns used
-- by the copied RPC bodies.
ALTER TABLE public.growth_activity_days
  ADD COLUMN source text NOT NULL DEFAULT 'visit',
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(),
  ADD CONSTRAINT ci_growth_activity_days_user_date_uq UNIQUE(user_id,activity_date);

ALTER TABLE public.growth_rewards
  ADD COLUMN redeemed_count integer NOT NULL DEFAULT 0,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();

ALTER TABLE public.growth_reward_redemptions
  ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid(),
  ADD COLUMN user_id uuid NOT NULL,
  ADD COLUMN point_cost integer NOT NULL DEFAULT 0,
  ADD COLUMN status text NOT NULL DEFAULT 'redeemed',
  ADD COLUMN coupon_id uuid,
  ADD COLUMN created_at timestamptz NOT NULL DEFAULT now();

CREATE TABLE public.coupons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  title text NOT NULL,
  description text,
  code text NOT NULL,
  discount text,
  expires_at timestamptz,
  used boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  usage_condition text,
  used_at timestamptz
);

INSERT INTO public.profiles(id,role,growth_points,growth_level,nickname)
VALUES ('00000000-0000-4000-8000-000000000004','visitor',50,'newbie','Growth RPC test');

-- Exact current Production definition: admin_adjust_growth_points(uuid,integer,text)
DROP FUNCTION IF EXISTS public.admin_adjust_growth_points(uuid,integer,text);
CREATE FUNCTION public.admin_adjust_growth_points(p_user_id uuid, p_amount integer, p_reason text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
begin
 if not public.is_admin() then raise exception '沒有管理員權限'; end if;
 if p_reason is null or trim(p_reason)='' then raise exception '請填寫調整原因'; end if;
 return public.award_growth_points(p_user_id,p_amount,p_reason,'admin',null,null,auth.uid());
end; $function$;

-- Exact current Production definition: record_growth_activity()
DROP FUNCTION IF EXISTS public.record_growth_activity();
CREATE FUNCTION public.record_growth_activity()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); d date:=current_date; streak integer:=0; days integer:=0; cur date; new_achievements integer:=0;
begin
 if uid is null then raise exception '請先登入'; end if;
 insert into public.growth_activity_days(user_id,activity_date,source) values(uid,d,'visit') on conflict do nothing;
 select count(*) into days from public.growth_activity_days where user_id=uid and activity_date >= date_trunc('month',current_date)::date;
 cur:=d; while exists(select 1 from public.growth_activity_days where user_id=uid and activity_date=cur) loop streak:=streak+1; cur:=cur-1; end loop;
 new_achievements:=public.check_growth_achievements(uid);
 return jsonb_build_object('active_days',days,'login_streak',streak,'new_achievements',new_achievements);
end; $function$;

-- Exact current Production definition: redeem_growth_reward(uuid)
DROP FUNCTION IF EXISTS public.redeem_growth_reward(uuid);
CREATE FUNCTION public.redeem_growth_reward(p_reward_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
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

  select * into r from public.growth_rewards
  where id=p_reward_id and enabled=true
  for update;
  if r.id is null then raise exception '找不到可兌換的獎勵'; end if;

  if r.available_from is not null and r.available_from > now_ts then
    raise exception '此獎勵尚未開始兌換';
  end if;
  if r.available_until is not null and r.available_until < now_ts then
    raise exception '此獎勵已結束兌換';
  end if;

  select * into p from public.profiles where id=uid for update;
  if p.id is null then raise exception '找不到會員'; end if;
  if coalesce(p.growth_points,0) < r.point_cost then
    raise exception '積分不足，還需要 % 點', r.point_cost-coalesce(p.growth_points,0);
  end if;

  select exists(
    select 1 from public.growth_levels g
    where g.code=r.min_level
      and g.min_points <= coalesce(p.growth_points,0)
  ) into level_ok;
  if r.min_level is not null and not level_ok then
    raise exception '會員等級不足，需達到 %', r.min_level;
  end if;

  if r.required_achievement_id is not null then
    select exists(
      select 1 from public.growth_user_achievements
      where user_id=uid and achievement_id=r.required_achievement_id
    ) into unlocked;
    if not unlocked then raise exception '尚未解鎖指定成就'; end if;
  end if;

  select count(*) into user_count
  from public.growth_reward_redemptions
  where reward_id=r.id and user_id=uid and status='redeemed';
  if r.user_limit is not null and user_count >= r.user_limit then
    raise exception '已達此獎勵的個人兌換上限';
  end if;
  if r.total_limit is not null and coalesce(r.redeemed_count,0) >= r.total_limit then
    raise exception '此獎勵已兌換完畢';
  end if;

  new_points := coalesce(p.growth_points,0) - r.point_cost;
  perform public.award_growth_points(
    uid,-r.point_cost,'兌換獎勵：'||r.title,'reward',r.id::text,
    'reward:'||r.id::text||':'||uid::text||':'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS'),null
  );

  coupon_code := upper(substr(regexp_replace(coalesce(r.code,'REWARD'),'[^A-Za-z0-9]','','g'),1,12))
    || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  if r.coupon_expires_days is not null then
    coupon_expires := now_ts + make_interval(days=>r.coupon_expires_days);
  elsif r.available_until is not null then
    coupon_expires := r.available_until;
  end if;

  insert into public.coupons(user_id,title,description,code,discount,expires_at)
  values(
    uid,
    coalesce(nullif(r.coupon_title,''),r.title),
    coalesce(r.coupon_description,r.description),
    coupon_code,
    r.coupon_discount,
    coupon_expires
  ) returning id into coupon;

  insert into public.growth_reward_redemptions(reward_id,user_id,point_cost,status,coupon_id)
  values(r.id,uid,r.point_cost,'redeemed',coupon);

  update public.growth_rewards
  set redeemed_count=coalesce(redeemed_count,0)+1, updated_at=now()
  where id=r.id;

  insert into public.notifications(user_id,title,content,type)
  values(uid,'🎁 獎勵兌換成功','你已使用 '||r.point_cost||' 點兌換「'||r.title||'」，優惠券已加入「我的 → 我的優惠券」。','優惠券');

  return jsonb_build_object(
    'success',true,
    'reward_id',r.id,
    'coupon_id',coupon,
    'remaining_points',new_points,
    'category',r.category
  );
end;
$function$;

-- Exact current Production definition: use_growth_coupon(uuid)
DROP FUNCTION IF EXISTS public.use_growth_coupon(uuid);
CREATE FUNCTION public.use_growth_coupon(p_coupon_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_coupon public.coupons%rowtype;
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'error', '請先登入');
  end if;
  select * into v_coupon from public.coupons where id=p_coupon_id for update;
  if not found then return jsonb_build_object('success', false, 'error', '找不到這張優惠券'); end if;
  if v_coupon.user_id <> v_user_id then return jsonb_build_object('success', false, 'error', '無權使用這張優惠券'); end if;
  if v_coupon.used then return jsonb_build_object('success', false, 'error', '這張優惠券已使用'); end if;
  if v_coupon.expires_at is not null and v_coupon.expires_at < now() then return jsonb_build_object('success', false, 'error', '這張優惠券已過期'); end if;
  update public.coupons set used=true, used_at=now() where id=v_coupon.id;
  insert into public.notifications(user_id,title,content,type)
  values(v_user_id,'🎟️ 優惠券已使用','你已使用優惠券：'||coalesce(v_coupon.title,v_coupon.code),'優惠券');
  return jsonb_build_object('success',true,'coupon_id',v_coupon.id,'code',v_coupon.code,'used_at',now());
end;
$function$;

-- Dropping fixture stubs resets ACLs. Reapply the intended post-hardening
-- API allowlist to the copied Production bodies explicitly.
REVOKE EXECUTE ON FUNCTION public.admin_adjust_growth_points(uuid,integer,text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.record_growth_activity() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.redeem_growth_reward(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.use_growth_coupon(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_adjust_growth_points(uuid,integer,text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_growth_activity() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.redeem_growth_reward(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.use_growth_coupon(uuid) TO authenticated, service_role;

INSERT INTO public.growth_achievements(id,active,achievement_type,requirement_count,reward_points,title)
VALUES ('00000000-0000-4000-8000-000000000030',true,'active_days',1,3,'CI activity achievement');

-- record_growth_activity: identity guard, one row per day, achievement/points
-- side effects, and repeat-call idempotency.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $record_activity$
DECLARE payload jsonb;
BEGIN
  payload := public.record_growth_activity();
  IF (payload->>'active_days')::integer <> 1
     OR (payload->>'login_streak')::integer <> 1 THEN
    RAISE EXCEPTION 'FAIL: activity summary is incorrect: %', payload;
  END IF;
END
$record_activity$;
RESET ROLE;

DO $record_activity_side_effects$
BEGIN
  IF (SELECT count(*) FROM public.growth_activity_days
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND activity_date=current_date) <> 1 THEN
    RAISE EXCEPTION 'FAIL: first activity call did not create exactly one day row';
  END IF;
  IF (SELECT growth_points FROM public.profiles
      WHERE id='00000000-0000-4000-8000-000000000004') <> 58 THEN
    RAISE EXCEPTION 'FAIL: activity achievements did not award expected 8 points';
  END IF;
  IF (SELECT count(*) FROM public.growth_user_achievements
      WHERE user_id='00000000-0000-4000-8000-000000000004') <> 2 THEN
    RAISE EXCEPTION 'FAIL: activity did not unlock both eligible achievements';
  END IF;
  IF (SELECT count(*) FROM public.growth_point_transactions
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND source_type='achievement') <> 2 THEN
    RAISE EXCEPTION 'FAIL: activity achievement point transactions are missing';
  END IF;
END
$record_activity_side_effects$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $record_activity_repeat$
DECLARE payload jsonb;
BEGIN
  payload := public.record_growth_activity();
  IF (payload->>'new_achievements')::integer <> 0 THEN
    RAISE EXCEPTION 'FAIL: repeated same-day activity unlocked achievements again';
  END IF;
END
$record_activity_repeat$;
RESET ROLE;

DO $record_activity_repeat_side_effects$
BEGIN
  IF (SELECT count(*) FROM public.growth_activity_days
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND activity_date=current_date) <> 1
     OR (SELECT growth_points FROM public.profiles
         WHERE id='00000000-0000-4000-8000-000000000004') <> 58
     OR (SELECT count(*) FROM public.growth_point_transactions
         WHERE user_id='00000000-0000-4000-8000-000000000004'
           AND source_type='achievement') <> 2 THEN
    RAISE EXCEPTION 'FAIL: repeated activity call duplicated data or rewards';
  END IF;
END
$record_activity_repeat_side_effects$;

SELECT set_config('request.jwt.claim.sub','',false);
SET ROLE anon;
DO $record_activity_anon$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.record_growth_activity();
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE='42501' OR SQLERRM='請先登入' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: anonymous activity call was accepted'; END IF;
END
$record_activity_anon$;
RESET ROLE;

-- admin_adjust_growth_points: member denial, admin attribution, and reason
-- validation. Use a fresh target balance after the activity rewards above.
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',false);
SET ROLE authenticated;
DO $admin_adjust_member_denied$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.admin_adjust_growth_points(
      '00000000-0000-4000-8000-000000000004',9,'unauthorized adjustment'
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='沒有管理員權限' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: ordinary member adjusted another profile'; END IF;
END
$admin_adjust_member_denied$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
SET ROLE authenticated;
DO $admin_adjust_admin$
DECLARE new_balance integer; denied boolean := false;
BEGIN
  new_balance := public.admin_adjust_growth_points(
    '00000000-0000-4000-8000-000000000004',5,'CI admin adjustment'
  );
  IF new_balance <> 63 THEN
    RAISE EXCEPTION 'FAIL: admin adjustment returned unexpected balance %',new_balance;
  END IF;
  BEGIN
    PERFORM public.admin_adjust_growth_points(
      '00000000-0000-4000-8000-000000000004',5,'  '
    );
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='請填寫調整原因' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: blank admin adjustment reason was accepted'; END IF;
END
$admin_adjust_admin$;
RESET ROLE;

DO $admin_adjust_attribution$
BEGIN
  IF (SELECT count(*) FROM public.growth_point_transactions
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND source_type='admin'
        AND admin_user_id='00000000-0000-4000-8000-000000000001'
        AND reason='CI admin adjustment') <> 1 THEN
    RAISE EXCEPTION 'FAIL: admin adjustment attribution was not recorded';
  END IF;
  IF (SELECT growth_points FROM public.profiles
      WHERE id='00000000-0000-4000-8000-000000000004') <> 63 THEN
    RAISE EXCEPTION 'FAIL: blank reason changed the member balance';
  END IF;
END
$admin_adjust_attribution$;

-- Redeem a reward: enforce eligibility, deduct points once, create coupon and
-- redemption, increment reward counter, and notify the member.
INSERT INTO public.growth_rewards(
  id,code,title,description,icon,category,reward_type,point_cost,min_level,
  user_limit,total_limit,coupon_title,coupon_description,coupon_discount,
  coupon_expires_days,available_from,available_until,sort_order,enabled,redeemed_count
) VALUES
(
 '00000000-0000-4000-8000-000000000050','ci-reward','CI Reward','Reward test',
 '🎁','test','coupon',7,'newbie',1,3,'CI Coupon','Coupon description',
 '10% off',10,NULL,NULL,1,true,0
),
(
 '00000000-0000-4000-8000-000000000051','ci-expensive','CI Expensive','Insufficient points',
 '🎁','test','coupon',999,'newbie',1,1,'Too Expensive',NULL,NULL,
 10,NULL,NULL,2,true,0
);

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $redeem_reward_success$
DECLARE payload jsonb;
BEGIN
  payload := public.redeem_growth_reward('00000000-0000-4000-8000-000000000050');
  IF (payload->>'success')::boolean IS DISTINCT FROM true
     OR (payload->>'remaining_points')::integer <> 56 THEN
    RAISE EXCEPTION 'FAIL: reward redemption returned unexpected result: %',payload;
  END IF;
END
$redeem_reward_success$;
RESET ROLE;

DO $redeem_reward_side_effects$
DECLARE redeemed_coupon_id uuid;
BEGIN
  SELECT grr.coupon_id INTO redeemed_coupon_id
  FROM public.growth_reward_redemptions AS grr
  WHERE grr.reward_id='00000000-0000-4000-8000-000000000050'
    AND grr.user_id='00000000-0000-4000-8000-000000000004'
    AND grr.status='redeemed';
  IF redeemed_coupon_id IS NULL THEN RAISE EXCEPTION 'FAIL: redemption did not link a coupon'; END IF;
  IF (SELECT growth_points FROM public.profiles
      WHERE id='00000000-0000-4000-8000-000000000004') <> 56 THEN
    RAISE EXCEPTION 'FAIL: redemption did not deduct exactly 7 points';
  END IF;
  IF (SELECT count(*) FROM public.growth_point_transactions
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND source_type='reward' AND source_id='00000000-0000-4000-8000-000000000050'
        AND amount=-7) <> 1 THEN
    RAISE EXCEPTION 'FAIL: reward point transaction missing or duplicated';
  END IF;
  IF (SELECT redeemed_count FROM public.growth_rewards
      WHERE id='00000000-0000-4000-8000-000000000050') <> 1 THEN
    RAISE EXCEPTION 'FAIL: reward redeemed_count was not incremented';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.coupons
    WHERE id=redeemed_coupon_id AND user_id='00000000-0000-4000-8000-000000000004'
      AND discount='10% off' AND expires_at>now()
  ) THEN RAISE EXCEPTION 'FAIL: reward coupon fields are incorrect'; END IF;
  IF (SELECT count(*) FROM public.notifications
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND title='🎁 獎勵兌換成功') <> 1 THEN
    RAISE EXCEPTION 'FAIL: reward redemption notification missing';
  END IF;
END
$redeem_reward_side_effects$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $redeem_reward_limits$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.redeem_growth_reward('00000000-0000-4000-8000-000000000050');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='已達此獎勵的個人兌換上限' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: per-user reward redemption limit was bypassed'; END IF;

  denied:=false;
  BEGIN
    PERFORM public.redeem_growth_reward('00000000-0000-4000-8000-000000000051');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '積分不足%' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: insufficient points were accepted'; END IF;
END
$redeem_reward_limits$;
RESET ROLE;

DO $redeem_reward_denied_side_effects$
BEGIN
  IF (SELECT growth_points FROM public.profiles
      WHERE id='00000000-0000-4000-8000-000000000004') <> 56
     OR (SELECT count(*) FROM public.growth_reward_redemptions
         WHERE user_id='00000000-0000-4000-8000-000000000004') <> 1
     OR (SELECT count(*) FROM public.coupons
         WHERE user_id='00000000-0000-4000-8000-000000000004') <> 1 THEN
    RAISE EXCEPTION 'FAIL: denied reward redemption changed points or created records';
  END IF;
END
$redeem_reward_denied_side_effects$;

SELECT set_config('request.jwt.claim.sub','',false);
SET ROLE anon;
DO $redeem_reward_anon$
DECLARE denied boolean := false;
BEGIN
  BEGIN
    PERFORM public.redeem_growth_reward('00000000-0000-4000-8000-000000000050');
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE='42501' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: anonymous reward redemption was accepted'; END IF;
END
$redeem_reward_anon$;
RESET ROLE;

-- use_growth_coupon: owner-only, expiry, one-time use, and notification.
INSERT INTO public.coupons(id,user_id,title,code,expires_at,used)
VALUES
 ('00000000-0000-4000-8000-000000000060','00000000-0000-4000-8000-000000000004','Own coupon','OWN-1',now()+interval '1 day',false),
 ('00000000-0000-4000-8000-000000000061','00000000-0000-4000-8000-000000000003','Other coupon','OTHER-1',now()+interval '1 day',false),
 ('00000000-0000-4000-8000-000000000062','00000000-0000-4000-8000-000000000004','Expired coupon','EXPIRED-1',now()-interval '1 day',false),
 ('00000000-0000-4000-8000-000000000063','00000000-0000-4000-8000-000000000004','Used coupon','USED-1',now()+interval '1 day',true);

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000004',false);
SET ROLE authenticated;
DO $use_coupon$
DECLARE payload jsonb; denied_count integer:=0;
BEGIN
  payload:=public.use_growth_coupon('00000000-0000-4000-8000-000000000060');
  IF (payload->>'success')::boolean IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FAIL: member could not use own valid coupon: %',payload;
  END IF;

  payload:=public.use_growth_coupon('00000000-0000-4000-8000-000000000060');
  IF (payload->>'success')::boolean IS DISTINCT FROM false
     OR payload->>'error' <> '這張優惠券已使用' THEN
    RAISE EXCEPTION 'FAIL: used coupon was accepted again: %',payload;
  END IF;

  payload:=public.use_growth_coupon('00000000-0000-4000-8000-000000000061');
  IF (payload->>'success')::boolean IS DISTINCT FROM false
     OR payload->>'error' <> '無權使用這張優惠券' THEN
    RAISE EXCEPTION 'FAIL: member used a coupon belonging to another user: %',payload;
  END IF;

  payload:=public.use_growth_coupon('00000000-0000-4000-8000-000000000062');
  IF (payload->>'success')::boolean IS DISTINCT FROM false
     OR payload->>'error' <> '這張優惠券已過期' THEN
    RAISE EXCEPTION 'FAIL: expired coupon was accepted: %',payload;
  END IF;
END
$use_coupon$;
RESET ROLE;

DO $use_coupon_side_effects$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.coupons
    WHERE id='00000000-0000-4000-8000-000000000060'
      AND used=true AND used_at IS NOT NULL
  ) THEN RAISE EXCEPTION 'FAIL: valid coupon was not marked used'; END IF;
  IF (SELECT used FROM public.coupons
      WHERE id='00000000-0000-4000-8000-000000000061') THEN
    RAISE EXCEPTION 'FAIL: another user''s coupon was modified'; END IF;
  IF (SELECT used FROM public.coupons
      WHERE id='00000000-0000-4000-8000-000000000062') THEN
    RAISE EXCEPTION 'FAIL: expired coupon was modified'; END IF;
  IF (SELECT count(*) FROM public.notifications
      WHERE user_id='00000000-0000-4000-8000-000000000004'
        AND title='🎟️ 優惠券已使用') <> 1 THEN
    RAISE EXCEPTION 'FAIL: coupon-use notification missing or duplicated'; END IF;
END
$use_coupon_side_effects$;

SELECT set_config('request.jwt.claim.sub','',false);
SET ROLE anon;
DO $use_coupon_anon$
DECLARE denied boolean:=false;
BEGIN
  BEGIN
    PERFORM public.use_growth_coupon('00000000-0000-4000-8000-000000000060');
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE='42501' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: anon retained coupon-use EXECUTE'; END IF;
END
$use_coupon_anon$;
RESET ROLE;

-- Authenticated SQL role with no user identity reaches the body-level guard.
SET ROLE authenticated;
DO $missing_identity$
DECLARE payload jsonb; denied boolean:=false;
BEGIN
  BEGIN
    PERFORM public.record_growth_activity();
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='請先登入' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: record activity accepted NULL auth.uid()'; END IF;

  denied:=false;
  BEGIN
    PERFORM public.redeem_growth_reward('00000000-0000-4000-8000-000000000050');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='請先登入' THEN denied:=true; ELSE RAISE; END IF;
  END;
  IF NOT denied THEN RAISE EXCEPTION 'FAIL: reward redemption accepted NULL auth.uid()'; END IF;

  payload:=public.use_growth_coupon('00000000-0000-4000-8000-000000000060');
  IF (payload->>'success')::boolean IS DISTINCT FROM false
     OR payload->>'error' <> '請先登入' THEN
    RAISE EXCEPTION 'FAIL: coupon use did not reject NULL auth.uid(): %',payload;
  END IF;
END
$missing_identity$;
RESET ROLE;

DO $acl$
BEGIN
  IF has_function_privilege('anon','public.record_growth_activity()','EXECUTE')
     OR has_function_privilege('anon','public.redeem_growth_reward(uuid)','EXECUTE')
     OR has_function_privilege('anon','public.use_growth_coupon(uuid)','EXECUTE')
     OR has_function_privilege('anon','public.admin_adjust_growth_points(uuid,integer,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon retains Growth RPC EXECUTE after hardening migration';
  END IF;
  IF NOT has_function_privilege('authenticated','public.record_growth_activity()','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.redeem_growth_reward(uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.use_growth_coupon(uuid)','EXECUTE')
     OR NOT has_function_privilege('authenticated','public.admin_adjust_growth_points(uuid,integer,text)','EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: authenticated Growth RPC allowlist is incomplete';
  END IF;
END
$acl$;

SELECT 'PASS: four current Production Growth RPC bodies passed isolated behavior tests' AS result;
