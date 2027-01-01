-- Isolated tests for exact Production admin_grant_competition_reward and
-- admin_promote_competition_waitlist bodies. Never run against Production.
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;

CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL);
CREATE TABLE public.competition_reward_rules(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL,
 reward_type text NOT NULL,reward_value integer,badge_id uuid,title text NOT NULL,
 description text,enabled boolean NOT NULL DEFAULT true
);
CREATE TABLE public.competitions(
 id uuid PRIMARY KEY,name text NOT NULL,registration_capacity integer,
 registration_approval boolean DEFAULT false
);
CREATE TABLE public.competition_registrations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),competition_id uuid NOT NULL,user_id uuid NOT NULL,
 member_no text,nickname text,email text,note text,status text NOT NULL,
 custom_fields jsonb DEFAULT '{}'::jsonb,created_at timestamptz DEFAULT now(),
 UNIQUE(competition_id,user_id)
);
CREATE TABLE public.competition_waitlist(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),competition_id uuid NOT NULL,user_id uuid NOT NULL,
 member_no text,nickname text,email text,note text,status text NOT NULL DEFAULT 'waiting',
 promoted_at timestamptz
);

INSERT INTO public.profiles VALUES
 ('40000000-0000-4000-8000-000000000001','admin'),
 ('40000000-0000-4000-8000-000000000002','member');
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval)
VALUES ('50000000-0000-4000-8000-000000000001','CI competition',3,false);
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES ('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002','active');
INSERT INTO public.competition_waitlist(competition_id,user_id,member_no,nickname,email,status)
VALUES ('50000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000003','M3','Waitlisted','wait@example.test','waiting');

CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$auth$;

-- Exact Production body: admin_grant_competition_reward.
CREATE OR REPLACE FUNCTION public.admin_grant_competition_reward(
 p_competition_id uuid,p_reward_type text,p_title text,p_description text DEFAULT NULL,
 p_points integer DEFAULT NULL,p_badge_id uuid DEFAULT NULL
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

-- Exact Production body: admin_promote_competition_waitlist.
CREATE OR REPLACE FUNCTION public.admin_promote_competition_waitlist(p_waitlist_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_admin uuid:=auth.uid(); v_wait public.competition_waitlist%rowtype;
 v_comp public.competitions%rowtype; v_count integer; v_status text; v_reg public.competition_registrations%rowtype;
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
 VALUES(v_comp.id,v_wait.user_id,v_wait.member_no,v_wait.nickname,v_wait.email,v_wait.note,v_status,'{}'::jsonb)
 RETURNING * INTO v_reg;
 UPDATE public.competition_waitlist SET status='promoted',promoted_at=now() WHERE id=v_wait.id;
 RETURN jsonb_build_object('success',true,'registration_id',v_reg.id,'user_id',v_wait.user_id,'status',v_status);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION '此會員已經有報名紀錄';
END $function$;

GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_promote_competition_waitlist(uuid) TO PUBLIC;
-- The test caller must be able to resolve the waitlist ID argument; RPC internals remain SECURITY DEFINER.
GRANT SELECT ON public.competition_waitlist TO authenticated;

-- Anonymous cannot create reward rules.
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.admin_grant_competition_reward('50000000-0000-4000-8000-000000000001','points','bad',NULL,10,NULL);
  RAISE EXCEPTION 'anon unexpectedly created reward rule';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='anon unexpectedly created reward rule' THEN RAISE; END IF; END;
END $anon$;
RESET ROLE;

-- Member cannot create reward rules or promote waitlist entries.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000002',false);
DO $member$
BEGIN
 BEGIN
  PERFORM public.admin_grant_competition_reward('50000000-0000-4000-8000-000000000001','points','bad',NULL,10,NULL);
  RAISE EXCEPTION 'member unexpectedly created reward rule';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='member unexpectedly created reward rule' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.admin_promote_competition_waitlist((SELECT id FROM public.competition_waitlist LIMIT 1));
  RAISE EXCEPTION 'member unexpectedly promoted waitlist';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='member unexpectedly promoted waitlist' THEN RAISE; END IF; END;
END $member$;
RESET ROLE;

-- Admin can create rule and promote eligible waitlist member.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v jsonb; w uuid;
BEGIN
 v:=public.admin_grant_competition_reward('50000000-0000-4000-8000-000000000001','points','CI reward',NULL,10,NULL);
 IF coalesce((v->>'success')::boolean,false) IS NOT TRUE THEN RAISE EXCEPTION 'reward rule creation failed'; END IF;
 SELECT id INTO w FROM public.competition_waitlist LIMIT 1;
 v:=public.admin_promote_competition_waitlist(w);
 IF coalesce((v->>'success')::boolean,false) IS NOT TRUE OR v->>'status'<>'active' THEN RAISE EXCEPTION 'waitlist promotion failed'; END IF;
END
$admin$;
RESET ROLE;

DO $verify$
BEGIN
 IF (SELECT count(*) FROM public.competition_reward_rules)<>1 THEN RAISE EXCEPTION 'reward rule count mismatch'; END IF;
 IF (SELECT status FROM public.competition_waitlist LIMIT 1)<>'promoted' THEN RAISE EXCEPTION 'waitlist status not promoted'; END IF;
 IF (SELECT count(*) FROM public.competition_registrations WHERE user_id='40000000-0000-4000-8000-000000000003')<>1 THEN RAISE EXCEPTION 'promoted registration missing'; END IF;
END $verify$;

SELECT 'PASS: exact Production competition reward-rule and waitlist RPC bodies enforce admin-only writes' AS result;
