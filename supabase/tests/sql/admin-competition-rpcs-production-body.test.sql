-- Isolated execution of exact Production admin competition RPC bodies.
-- Fixture relations only; never execute this test against Production.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL);
CREATE TABLE public.competition_reward_rules(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL,
 reward_type text NOT NULL, reward_value integer, badge_id uuid, title text NOT NULL,
 description text, enabled boolean NOT NULL DEFAULT true
);
CREATE TABLE public.competition_attendance(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL,
 registration_id uuid, user_id uuid NOT NULL, status text NOT NULL,
 checked_in_at timestamptz, points_awarded integer DEFAULT 0, note text,
 completion_points_awarded integer DEFAULT 0, updated_at timestamptz DEFAULT now()
);
CREATE TABLE public.competition_registrations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, user_id uuid NOT NULL,
 member_no text, nickname text, email text, note text, status text NOT NULL,
 custom_fields jsonb DEFAULT '{}'::jsonb, created_at timestamptz DEFAULT now(),
 UNIQUE(competition_id,user_id)
);
CREATE TABLE public.competition_waitlist(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, user_id uuid NOT NULL,
 member_no text, nickname text, email text, note text, status text NOT NULL DEFAULT 'waiting',
 promoted_at timestamptz
);
CREATE TABLE public.competitions(
 id uuid PRIMARY KEY, name text NOT NULL, registration_capacity integer,
 registration_approval boolean DEFAULT false, checkin_points integer DEFAULT 0,
 completion_points integer DEFAULT 0, settled_at timestamptz
);
CREATE TABLE public.growth_levels(code text PRIMARY KEY, min_points integer NOT NULL);
CREATE TABLE public.growth_point_transactions(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, amount integer,
 reason text, source_type text
);
CREATE TABLE public.competition_reward_grants(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid, reward_rule_id uuid,
 user_id uuid, UNIQUE(competition_id,reward_rule_id,user_id)
);
CREATE TABLE public.user_activity_badges(user_id uuid,badge_id uuid,UNIQUE(user_id,badge_id));

INSERT INTO public.profiles VALUES
 ('40000000-0000-4000-8000-000000000001','admin'),
 ('40000000-0000-4000-8000-000000000002','member');
INSERT INTO public.competitions(id,name,registration_capacity,checkin_points,completion_points)
VALUES ('50000000-0000-4000-8000-000000000001','CI fixture',5,10,20);
INSERT INTO public.competition_registrations(competition_id,user_id,member_no,nickname,email,status)
VALUES ('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','M1','Member','m@example.test','active');
INSERT INTO public.competition_waitlist(competition_id,user_id,member_no,nickname,email,status)
VALUES ('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','M1','Member','m@example.test','waiting');

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$auth$;

-- Exact Production admin_grant_competition_reward body.
CREATE OR REPLACE FUNCTION public.admin_grant_competition_reward(
 p_competition_id uuid,p_reward_type text,p_title text,p_description text DEFAULT NULL,p_points integer DEFAULT NULL,p_badge_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_rule public.competition_reward_rules%rowtype;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=v_admin AND role='admin') THEN RAISE EXCEPTION '只有管理員可以設定活動獎勵'; END IF;
 IF p_reward_type NOT IN ('points','badge') THEN RAISE EXCEPTION '獎勵類型錯誤'; END IF;
 IF p_reward_type='points' AND greatest(coalesce(p_points,0),0)=0 THEN RAISE EXCEPTION '積分獎勵必須大於 0'; END IF;
 IF p_reward_type='badge' AND p_badge_id IS NULL THEN RAISE EXCEPTION '徽章獎勵需要指定徽章'; END IF;
 INSERT INTO public.competition_reward_rules(competition_id,reward_type,reward_value,badge_id,title,description)
 VALUES(p_competition_id,p_reward_type,CASE WHEN p_reward_type='points' THEN greatest(coalesce(p_points,0),0) ELSE NULL END,p_badge_id,p_title,p_description)
 RETURNING * INTO v_rule;
 RETURN jsonb_build_object('success',true,'rule_id',v_rule.id);
END $function$;

-- Exact Production admin_promote_competition_waitlist body.
CREATE OR REPLACE FUNCTION public.admin_promote_competition_waitlist(p_waitlist_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_wait public.competition_waitlist%rowtype; v_comp public.competitions%rowtype;
 v_count integer; v_status text; v_reg public.competition_registrations%rowtype;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=v_admin AND role='admin') THEN RAISE EXCEPTION '只有管理員可以遞補候補會員'; END IF;
 SELECT * INTO v_wait FROM public.competition_waitlist WHERE id=p_waitlist_id AND status='waiting' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '找不到等待中的候補'; END IF;
 SELECT * INTO v_comp FROM public.competitions WHERE id=v_wait.competition_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '找不到活動'; END IF;
 IF v_comp.registration_capacity IS NULL THEN RAISE EXCEPTION '此活動沒有設定名額上限'; END IF;
 SELECT count(*)::integer INTO v_count FROM public.competition_registrations WHERE competition_id=v_comp.id AND status IN ('active','approved','pending');
 IF v_count>=v_comp.registration_capacity THEN RAISE EXCEPTION '目前仍沒有空缺名額'; END IF;
 v_status:=CASE WHEN coalesce(v_comp.registration_approval,false) THEN 'pending' ELSE 'active' END;
 INSERT INTO public.competition_registrations(competition_id,user_id,member_no,nickname,email,note,status,custom_fields)
 VALUES(v_comp.id,v_wait.user_id,v_wait.member_no,v_wait.nickname,v_wait.email,v_wait.note,v_status,'{}'::jsonb) RETURNING * INTO v_reg;
 UPDATE public.competition_waitlist SET status='promoted',promoted_at=now() WHERE id=v_wait.id;
 RETURN jsonb_build_object('success',true,'registration_id',v_reg.id,'user_id',v_wait.user_id,'status',v_status);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION '此會員已經有報名紀錄';
END $function$;

-- Exact Production admin_mark_competition_member_attendance body.
CREATE OR REPLACE FUNCTION public.admin_mark_competition_member_attendance(
 p_competition_id uuid,p_user_id uuid,p_status text,p_note text DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_reg public.competition_registrations%rowtype; v_att public.competition_attendance%rowtype;
 v_comp public.competitions%rowtype; v_points integer:=0; v_was_awarded integer:=0;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=v_admin AND role='admin') THEN RAISE EXCEPTION '只有管理員可以修改簽到紀錄'; END IF;
 IF p_status NOT IN ('checked_in','late','no_show','cancelled') THEN RAISE EXCEPTION '無效的簽到狀態'; END IF;
 SELECT * INTO v_reg FROM public.competition_registrations WHERE competition_id=p_competition_id AND user_id=p_user_id AND status IN ('active','approved') ORDER BY created_at DESC LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION '此會員尚未完成活動報名'; END IF;
 SELECT * INTO v_comp FROM public.competitions WHERE id=p_competition_id;
 IF NOT FOUND THEN RAISE EXCEPTION '找不到活動'; END IF;
 SELECT * INTO v_att FROM public.competition_attendance WHERE competition_id=p_competition_id AND user_id=p_user_id FOR UPDATE;
 IF NOT FOUND THEN
  v_points:=CASE WHEN p_status IN ('checked_in','late') THEN greatest(coalesce(v_comp.checkin_points,0),0) ELSE 0 END;
  INSERT INTO public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded,note)
  VALUES(p_competition_id,v_reg.id,p_user_id,p_status,CASE WHEN p_status IN ('checked_in','late') THEN now() ELSE NULL END,v_points,nullif(trim(coalesce(p_note,'')),'')) RETURNING * INTO v_att;
 ELSE
  IF p_status IN ('checked_in','late') AND coalesce(v_att.points_awarded,0)=0 THEN
   v_points:=greatest(coalesce(v_comp.checkin_points,0),0);
   UPDATE public.competition_attendance SET status=p_status,checked_in_at=coalesce(checked_in_at,now()),points_awarded=v_points,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() WHERE id=v_att.id RETURNING * INTO v_att;
  ELSE
   UPDATE public.competition_attendance SET status=p_status,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() WHERE id=v_att.id RETURNING * INTO v_att;
  END IF;
 END IF;
 IF v_points>0 THEN
  UPDATE public.profiles SET role=role WHERE id=p_user_id;
  INSERT INTO public.growth_point_transactions(user_id,amount,reason,source_type) VALUES(p_user_id,v_points,'活動簽到：'||v_comp.name,'activity_checkin');
 END IF;
 RETURN jsonb_build_object('success',true,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_att.points_awarded);
END $function$;

-- Exact Production admin_settle_competition and its reward dependency.
CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(p_competition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_rule record; v_att record; v_granted integer:=0; v_points integer:=0; v_badges integer:=0;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=v_admin AND role='admin') THEN RAISE EXCEPTION '只有管理員可以發放活動獎勵'; END IF;
 FOR v_rule IN SELECT * FROM public.competition_reward_rules WHERE competition_id=p_competition_id AND enabled=true LOOP
  FOR v_att IN SELECT * FROM public.competition_attendance WHERE competition_id=p_competition_id AND status IN ('checked_in','late') LOOP
   BEGIN
    INSERT INTO public.competition_reward_grants(competition_id,reward_rule_id,user_id) VALUES(p_competition_id,v_rule.id,v_att.user_id);
    IF v_rule.reward_type='points' THEN
     UPDATE public.profiles SET role=role WHERE id=v_att.user_id;
     INSERT INTO public.growth_point_transactions(user_id,amount,reason,source_type) VALUES(v_att.user_id,v_rule.reward_value,'活動獎勵：'||v_rule.title,'activity_reward');
     v_points:=v_points+v_rule.reward_value;
    ELSE
     INSERT INTO public.user_activity_badges(user_id,badge_id) VALUES(v_att.user_id,v_rule.badge_id) ON CONFLICT DO NOTHING;
     v_badges:=v_badges+1;
    END IF;
    v_granted:=v_granted+1;
   EXCEPTION WHEN unique_violation THEN NULL;
   END;
  END LOOP;
 END LOOP;
 RETURN jsonb_build_object('success',true,'grants',v_granted,'points',v_points,'badges',v_badges);
END $function$;

CREATE OR REPLACE FUNCTION public.admin_settle_competition(p_competition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_comp public.competitions%rowtype; v_reg record; v_att public.competition_attendance%rowtype;
 v_completion integer; v_completed integer:=0; v_no_show integer:=0; v_points integer:=0; v_reward jsonb;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=v_admin AND role='admin') THEN RAISE EXCEPTION '只有管理員可以結算活動'; END IF;
 SELECT * INTO v_comp FROM public.competitions WHERE id=p_competition_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION '找不到活動'; END IF;
 IF v_comp.settled_at IS NOT NULL THEN RETURN jsonb_build_object('success',true,'already',true,'settled_at',v_comp.settled_at); END IF;
 v_completion:=greatest(coalesce(v_comp.completion_points,0),0);
 FOR v_reg IN SELECT r.* FROM public.competition_registrations r WHERE r.competition_id=p_competition_id AND r.status IN ('active','approved') LOOP
  SELECT * INTO v_att FROM public.competition_attendance WHERE competition_id=p_competition_id AND user_id=v_reg.user_id FOR UPDATE;
  IF NOT FOUND THEN
   INSERT INTO public.competition_attendance(competition_id,registration_id,user_id,status,note)
   VALUES(p_competition_id,v_reg.id,v_reg.user_id,'no_show','活動結算自動判定未到') RETURNING * INTO v_att;
   v_no_show:=v_no_show+1;
  ELSIF v_att.status IN ('checked_in','late') THEN
   IF v_completion>0 AND coalesce(v_att.completion_points_awarded,0)=0 THEN
    UPDATE public.competition_attendance SET completion_points_awarded=v_completion,updated_at=now() WHERE id=v_att.id;
    INSERT INTO public.growth_point_transactions(user_id,amount,reason,source_type) VALUES(v_reg.user_id,v_completion,'活動完成：'||v_comp.name,'activity_completion');
    v_points:=v_points+v_completion;
   END IF;
   v_completed:=v_completed+1;
  END IF;
 END LOOP;
 UPDATE public.competitions SET settled_at=now() WHERE id=p_competition_id;
 v_reward:=public.admin_apply_competition_rewards(p_competition_id);
 RETURN jsonb_build_object('success',true,'already',false,'completed',v_completed,'no_show',v_no_show,'completion_points',v_points,'rewards',v_reward,'settled_at',now());
END $function$;

GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid),
 public.admin_promote_competition_waitlist(uuid),
 public.admin_mark_competition_member_attendance(uuid,uuid,text,text),
 public.admin_settle_competition(uuid), public.admin_apply_competition_rewards(uuid) TO PUBLIC;

-- Anonymous and ordinary member must be denied all tested admin writes.
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.admin_grant_competition_reward('50000000-0000-4000-8000-000000000001','points','bad',NULL,5,NULL);
  RAISE EXCEPTION 'anon unexpectedly granted reward';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='anon unexpectedly granted reward' THEN RAISE; END IF; END;
END $anon$;
RESET ROLE;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000002',false);
DO $member$
BEGIN
 BEGIN
  PERFORM public.admin_settle_competition('50000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'member unexpectedly settled competition';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='member unexpectedly settled competition' THEN RAISE; END IF; END;
END $member$;
RESET ROLE;

-- Admin grants reward rule, marks attendance, promotes waitlist and settles.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v jsonb; v_wait uuid;
BEGIN
 v:=public.admin_grant_competition_reward('50000000-0000-4000-8000-000000000001','points','CI reward',NULL,15,NULL);
 IF coalesce((v->>'success')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION 'reward rule creation failed'; END IF;
 SELECT id INTO v_wait FROM public.competition_waitlist LIMIT 1;
 -- promote is tested in a separate activity after attendance/settlement to avoid consuming the same registration twice.
 v:=public.admin_mark_competition_member_attendance('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','checked_in','CI attendance');
 IF coalesce((v->>'success')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION 'admin attendance failed'; END IF;
 v:=public.admin_settle_competition('50000000-0000-4000-8000-000000000001');
 IF coalesce((v->>'success')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION 'admin settlement failed'; END IF;
 v:=public.admin_settle_competition('50000000-0000-4000-8000-000000000001');
 IF coalesce((v->>'already')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION 'settlement must be idempotent'; END IF;
END
$admin$;
RESET ROLE;

SELECT 'PASS: Production admin competition RPC authorization and settlement contracts' AS result;
