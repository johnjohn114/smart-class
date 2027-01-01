-- Isolated regression test for exact Production admin_apply_competition_rewards
-- and check_activity_badges bodies. Disposable PostgreSQL fixtures only.
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL, growth_points integer DEFAULT 0, growth_level text DEFAULT 'newbie');
CREATE TABLE public.competition_attendance(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, registration_id uuid NOT NULL,
 user_id uuid NOT NULL, status text NOT NULL, checked_in_at timestamptz,
 points_awarded integer DEFAULT 0, completion_points_awarded integer DEFAULT 0, updated_at timestamptz DEFAULT now()
);
CREATE TABLE public.competition_reward_rules(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, reward_type text NOT NULL,
 reward_value integer, badge_id uuid, title text NOT NULL, description text, enabled boolean DEFAULT true, created_at timestamptz DEFAULT now()
);
CREATE TABLE public.competition_reward_grants(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, reward_rule_id uuid NOT NULL,
 user_id uuid NOT NULL, granted_at timestamptz DEFAULT now(), UNIQUE(reward_rule_id,user_id)
);
CREATE TABLE public.user_activity_badges(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, badge_id uuid NOT NULL,
 unlocked_at timestamptz DEFAULT now(), UNIQUE(user_id,badge_id)
);
CREATE TABLE public.activity_badges(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text NOT NULL, title text NOT NULL,
 description text, icon text DEFAULT '🏅', requirement_type text NOT NULL,
 requirement_value integer DEFAULT 1, active boolean DEFAULT true, created_at timestamptz DEFAULT now()
);
CREATE TABLE public.growth_point_transactions(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, amount integer NOT NULL,
 reason text NOT NULL, source_type text DEFAULT 'manual', source_id text, source_key text,
 admin_user_id uuid, created_at timestamptz DEFAULT now()
);
CREATE TABLE public.growth_levels(code text PRIMARY KEY, name text NOT NULL, min_points integer NOT NULL,
 icon text DEFAULT '⭐', sort_order integer DEFAULT 0);
INSERT INTO public.profiles(id,role,growth_points,growth_level) VALUES
 ('63000000-0000-4000-8000-000000000001','admin',0,'newbie'),
 ('63000000-0000-4000-8000-000000000002','member',0,'newbie'),
 ('63000000-0000-4000-8000-000000000003','member',0,'newbie');
INSERT INTO public.competition_attendance(competition_id,registration_id,user_id,status,points_awarded)
VALUES
 ('73000000-0000-4000-8000-000000000001','83000000-0000-4000-8000-000000000001','63000000-0000-4000-8000-000000000002','checked_in',5),
 ('73000000-0000-4000-8000-000000000001','83000000-0000-4000-8000-000000000002','63000000-0000-4000-8000-000000000003','no_show',0);
INSERT INTO public.competition_reward_rules(id,competition_id,reward_type,reward_value,title,enabled)
VALUES
 ('93000000-0000-4000-8000-000000000001','73000000-0000-4000-8000-000000000001','points',30,'活動獎勵積分',true),
 ('93000000-0000-4000-8000-000000000002','73000000-0000-4000-8000-000000000001','badge',NULL,'活動徽章獎勵',true),
 ('93000000-0000-4000-8000-000000000003','73000000-0000-4000-8000-000000000001','points',99,'停用規則',false);
UPDATE public.competition_reward_rules SET badge_id='a3000000-0000-4000-8000-000000000001'
WHERE id='93000000-0000-4000-8000-000000000002';
INSERT INTO public.activity_badges(id,code,title,requirement_type,requirement_value,active)
VALUES ('a3000000-0000-4000-8000-000000000002','first-activity','首次參與','first_activity',1,true);
INSERT INTO public.growth_levels(code,name,min_points,sort_order) VALUES
 ('newbie','新手',0,0),('bronze','銅級',20,1);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$auth$;
-- Exact Production body copied from pg_get_functiondef.
CREATE OR REPLACE FUNCTION public.check_activity_badges(p_user_id uuid DEFAULT auth.uid())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
declare
  v_user uuid:=coalesce(p_user_id,auth.uid());
  v_count integer; v_points integer; v_no_show integer; v_unlocked integer:=0; b record;
begin
  if v_user is null then raise exception '請先登入'; end if;
  if p_user_id is not null and p_user_id<>auth.uid() and not exists(select 1 from public.profiles where id=auth.uid() and role='admin') then raise exception '沒有權限'; end if;
  select count(*) into v_count from public.competition_attendance where user_id=v_user and status in ('checked_in','late');
  select coalesce(sum(points_awarded)+sum(completion_points_awarded),0) into v_points from public.competition_attendance where user_id=v_user;
  select count(*) into v_no_show from public.competition_attendance where user_id=v_user and status='no_show';
  for b in select * from public.activity_badges where active=true loop
    if (b.requirement_type='first_activity' and v_count>=1)
       or (b.requirement_type='activity_count' and v_count>=b.requirement_value)
       or (b.requirement_type='total_points' and v_points>=b.requirement_value)
       or (b.requirement_type='perfect_attendance' and v_count>=b.requirement_value and v_no_show=0) then
      insert into public.user_activity_badges(user_id,badge_id) values(v_user,b.id) on conflict do nothing;
      if found then v_unlocked:=v_unlocked+1; end if;
    end if;
  end loop;
  return jsonb_build_object('success',true,'new_badges',v_unlocked,'activity_count',v_count,'activity_points',v_points);
end $function$;
-- Exact Production body copied from pg_get_functiondef.
CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(p_competition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
declare v_admin uuid:=auth.uid(); v_rule record; v_att record; v_granted integer:=0; v_points integer:=0; v_badges integer:=0;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以發放活動獎勵'; end if;
  for v_rule in select * from public.competition_reward_rules where competition_id=p_competition_id and enabled=true loop
    for v_att in select * from public.competition_attendance where competition_id=p_competition_id and status in ('checked_in','late') loop
      begin
        insert into public.competition_reward_grants(competition_id,reward_rule_id,user_id) values(p_competition_id,v_rule.id,v_att.user_id);
        if v_rule.reward_type='points' then
          update public.profiles set growth_points=coalesce(growth_points,0)+v_rule.reward_value where id=v_att.user_id;
          begin insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(v_att.user_id,v_rule.reward_value,'活動獎勵：'||v_rule.title,'activity_reward'); exception when others then null; end;
          v_points:=v_points+v_rule.reward_value;
        else
          insert into public.user_activity_badges(user_id,badge_id) values(v_att.user_id,v_rule.badge_id) on conflict do nothing;
          v_badges:=v_badges+1;
        end if;
        v_granted:=v_granted+1;
      exception when unique_violation then null;
      end;
    end loop;
  end loop;
  for v_att in select distinct user_id from public.competition_attendance where competition_id=p_competition_id and status in ('checked_in','late') loop
    perform public.check_activity_badges(v_att.user_id);
    update public.profiles p set growth_level=coalesce((select gl.code from public.growth_levels gl where gl.min_points<=p.growth_points order by gl.min_points desc limit 1),p.growth_level,'newbie') where p.id=v_att.user_id;
  end loop;
  return jsonb_build_object('success',true,'grants',v_granted,'points',v_points,'badges',v_badges);
end $function$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_apply_competition_rewards(uuid) TO PUBLIC;
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.admin_apply_competition_rewards('73000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'anon unexpectedly applied rewards';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='anon unexpectedly applied rewards' THEN RAISE; END IF;
 END;
END $anon$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','63000000-0000-4000-8000-000000000003',false);
DO $member$
BEGIN
 BEGIN
  PERFORM public.admin_apply_competition_rewards('73000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'member unexpectedly applied rewards';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='member unexpectedly applied rewards' THEN RAISE; END IF;
 END;
END $member$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','63000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v jsonb;
BEGIN
 v:=public.admin_apply_competition_rewards('73000000-0000-4000-8000-000000000001');
 IF v->>'success'<>'true' OR (v->>'grants')::integer<>2 OR (v->>'points')::integer<>30 OR (v->>'badges')::integer<>1 THEN
  RAISE EXCEPTION 'first reward application summary mismatch: %',v;
 END IF;
 v:=public.admin_apply_competition_rewards('73000000-0000-4000-8000-000000000001');
 IF v->>'success'<>'true' OR (v->>'grants')::integer<>0 OR (v->>'points')::integer<>0 OR (v->>'badges')::integer<>0 THEN
  RAISE EXCEPTION 'duplicate reward application was not idempotent: %',v;
 END IF;
END $admin$;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT growth_points FROM public.profiles WHERE id='63000000-0000-4000-8000-000000000002')<>30 THEN RAISE EXCEPTION 'reward points missing or duplicated'; END IF;
 IF (SELECT count(*) FROM public.growth_point_transactions WHERE user_id='63000000-0000-4000-8000-000000000002' AND source_type='activity_reward')<>1 THEN RAISE EXCEPTION 'reward transaction count mismatch'; END IF;
 IF (SELECT count(*) FROM public.competition_reward_grants WHERE user_id='63000000-0000-4000-8000-000000000002')<>2 THEN RAISE EXCEPTION 'expected exactly two reward grants'; END IF;
 IF (SELECT count(*) FROM public.competition_reward_grants WHERE user_id='63000000-0000-4000-8000-000000000003')<>0 THEN RAISE EXCEPTION 'no-show member received a reward'; END IF;
 IF (SELECT count(*) FROM public.user_activity_badges WHERE user_id='63000000-0000-4000-8000-000000000002' AND badge_id='a3000000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'reward badge missing or duplicated'; END IF;
 IF (SELECT count(*) FROM public.user_activity_badges WHERE user_id='63000000-0000-4000-8000-000000000002' AND badge_id='a3000000-0000-4000-8000-000000000002')<>1 THEN RAISE EXCEPTION 'activity achievement badge missing or duplicated'; END IF;
 IF (SELECT growth_level FROM public.profiles WHERE id='63000000-0000-4000-8000-000000000002')<>'bronze' THEN RAISE EXCEPTION 'growth level was not recalculated'; END IF;
END $verify$;
SELECT 'PASS: exact Production reward RPC and badge helper enforce admin-only access and prevent duplicate points, grants, and badges' AS result;
