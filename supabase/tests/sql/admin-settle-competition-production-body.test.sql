-- Isolated regression test for the exact Production admin_settle_competition body.
-- Disposable PostgreSQL fixtures only. Never run this test against Production.
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL, growth_points integer DEFAULT 0, growth_level text);
CREATE TABLE public.competitions(id uuid PRIMARY KEY, name text NOT NULL, completion_points integer DEFAULT 0, settled_at timestamptz);
CREATE TABLE public.competition_registrations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, user_id uuid NOT NULL, status text NOT NULL);
CREATE TABLE public.competition_attendance(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, registration_id uuid NOT NULL, user_id uuid NOT NULL, status text NOT NULL, completion_points_awarded integer DEFAULT 0, note text, updated_at timestamptz DEFAULT now(), UNIQUE(competition_id,user_id));
CREATE TABLE public.growth_point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, amount integer, reason text, source_type text);
CREATE TABLE public.growth_levels(code text PRIMARY KEY, min_points integer NOT NULL);
CREATE TABLE public.reward_helper_calls(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, competition_id uuid NOT NULL);
INSERT INTO public.profiles(id,role,growth_points,growth_level) VALUES
 ('61000000-0000-4000-8000-000000000001','admin',0,'newbie'),
 ('61000000-0000-4000-8000-000000000002','member',0,'newbie'),
 ('61000000-0000-4000-8000-000000000003','member',0,'newbie');
INSERT INTO public.competitions(id,name,completion_points) VALUES
 ('71000000-0000-4000-8000-000000000001','CI settlement',25);
INSERT INTO public.competition_registrations(competition_id,user_id,status) VALUES
 ('71000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000002','active'),
 ('71000000-0000-4000-8000-000000000001','61000000-0000-4000-8000-000000000003','approved');
INSERT INTO public.competition_attendance(competition_id,registration_id,user_id,status,completion_points_awarded)
SELECT r.competition_id,r.id,r.user_id,'checked_in',0
FROM public.competition_registrations r
WHERE r.user_id='61000000-0000-4000-8000-000000000002';
INSERT INTO public.growth_levels VALUES ('newbie',0),('bronze',20);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$auth$;
-- Test double for the reward helper: verifies it is called once, but does not
-- claim to reproduce the helper's actual reward-distribution implementation.
CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(p_competition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $helper$
BEGIN
 INSERT INTO public.reward_helper_calls(competition_id) VALUES(p_competition_id);
 RETURN jsonb_build_object('success',true,'test_double',true);
END;
$helper$;
-- Exact Production body copied from pg_get_functiondef.
CREATE OR REPLACE FUNCTION public.admin_settle_competition(p_competition_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
 v_admin uuid:=auth.uid();
 v_comp public.competitions%rowtype;
 v_reg record;
 v_att public.competition_attendance%rowtype;
 v_completion integer;
 v_completed integer:=0;
 v_no_show integer:=0;
 v_points integer:=0;
 v_reward jsonb;
begin
 if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以結算活動'; end if;
 select * into v_comp from public.competitions where id=p_competition_id for update;
 if not found then raise exception '找不到活動'; end if;
 if v_comp.settled_at is not null then return jsonb_build_object('success',true,'already',true,'settled_at',v_comp.settled_at); end if;
 v_completion:=greatest(coalesce(v_comp.completion_points,0),0);
 for v_reg in select r.* from public.competition_registrations r where r.competition_id=p_competition_id and r.status in ('active','approved') loop
  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=v_reg.user_id for update;
  if not found then
   insert into public.competition_attendance(competition_id,registration_id,user_id,status,note) values(p_competition_id,v_reg.id,v_reg.user_id,'no_show','活動結算自動判定未到') returning * into v_att;
   v_no_show:=v_no_show+1;
  elsif v_att.status in ('checked_in','late') then
   if v_completion>0 and coalesce(v_att.completion_points_awarded,0)=0 then
    update public.competition_attendance set completion_points_awarded=v_completion,updated_at=now() where id=v_att.id;
    update public.profiles set growth_points=coalesce(growth_points,0)+v_completion where id=v_reg.user_id;
    begin insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(v_reg.user_id,v_completion,'活動完成：'||v_comp.name,'activity_completion'); exception when others then null; end;
    update public.profiles p set growth_level=coalesce((select gl.code from public.growth_levels gl where gl.min_points<=p.growth_points order by gl.min_points desc limit 1),p.growth_level,'newbie') where p.id=v_reg.user_id;
    v_points:=v_points+v_completion;
   end if;
   v_completed:=v_completed+1;
  end if;
 end loop;
 update public.competitions set settled_at=now() where id=p_competition_id;
 v_reward:=public.admin_apply_competition_rewards(p_competition_id);
 return jsonb_build_object('success',true,'already',false,'completed',v_completed,'no_show',v_no_show,'completion_points',v_points,'rewards',v_reward,'settled_at',now());
end $function$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_settle_competition(uuid) TO PUBLIC;
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.admin_settle_competition('71000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'anon unexpectedly settled competition';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='anon unexpectedly settled competition' THEN RAISE; END IF;
 END;
END $anon$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000002',false);
DO $member$
BEGIN
 BEGIN
  PERFORM public.admin_settle_competition('71000000-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'member unexpectedly settled competition';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='member unexpectedly settled competition' THEN RAISE; END IF;
 END;
END $member$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v jsonb;
BEGIN
 v:=public.admin_settle_competition('71000000-0000-4000-8000-000000000001');
 IF v->>'success'<>'true' OR v->>'already'<>'false' THEN RAISE EXCEPTION 'first settlement did not complete'; END IF;
 IF (v->>'completed')::integer<>1 OR (v->>'no_show')::integer<>1 OR (v->>'completion_points')::integer<>25 THEN RAISE EXCEPTION 'first settlement summary mismatch: %',v; END IF;
 v:=public.admin_settle_competition('71000000-0000-4000-8000-000000000001');
 IF v->>'success'<>'true' OR v->>'already'<>'true' THEN RAISE EXCEPTION 'repeat settlement was not recognized: %',v; END IF;
END $admin$;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT growth_points FROM public.profiles WHERE id='61000000-0000-4000-8000-000000000002')<>25 THEN RAISE EXCEPTION 'completion points were duplicated or missing'; END IF;
 IF (SELECT count(*) FROM public.growth_point_transactions WHERE user_id='61000000-0000-4000-8000-000000000002' AND source_type='activity_completion')<>1 THEN RAISE EXCEPTION 'completion transaction count mismatch'; END IF;
 IF (SELECT status FROM public.competition_attendance WHERE user_id='61000000-0000-4000-8000-000000000003')<>'no_show' THEN RAISE EXCEPTION 'missing attendance was not marked no_show'; END IF;
 IF (SELECT count(*) FROM public.reward_helper_calls WHERE competition_id='71000000-0000-4000-8000-000000000001')<>1 THEN RAISE EXCEPTION 'reward helper was called more than once'; END IF;
 IF (SELECT settled_at FROM public.competitions WHERE id='71000000-0000-4000-8000-000000000001') IS NULL THEN RAISE EXCEPTION 'competition settled_at was not set'; END IF;
END $verify$;
SELECT 'PASS: exact Production settlement RPC enforces admin-only access, awards once, marks no-show, and blocks repeat settlement' AS result;
