-- Isolated regression test for the exact Production admin_mark_competition_member_attendance body.
-- This test uses disposable fixtures only; never run against Production.
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL, growth_points integer DEFAULT 0, growth_level text);
CREATE TABLE public.competitions(id uuid PRIMARY KEY, name text NOT NULL, checkin_points integer DEFAULT 0, completion_points integer DEFAULT 0);
CREATE TABLE public.competition_registrations(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, user_id uuid NOT NULL, status text NOT NULL, created_at timestamptz DEFAULT now());
CREATE TABLE public.competition_attendance(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, registration_id uuid NOT NULL, user_id uuid NOT NULL, status text NOT NULL, checked_in_at timestamptz, points_awarded integer DEFAULT 0, completion_points_awarded integer DEFAULT 0, note text, updated_at timestamptz DEFAULT now(), UNIQUE(competition_id,user_id));
CREATE TABLE public.growth_point_transactions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, amount integer, reason text, source_type text);
CREATE TABLE public.growth_levels(code text PRIMARY KEY, min_points integer NOT NULL);
INSERT INTO public.profiles(id,role,growth_points,growth_level) VALUES
 ('41000000-0000-4000-8000-000000000001','admin',0,'newbie'),
 ('41000000-0000-4000-8000-000000000002','member',0,'newbie'),
 ('41000000-0000-4000-8000-000000000003','member',0,'newbie');
INSERT INTO public.competitions(id,name,checkin_points) VALUES ('51000000-0000-4000-8000-000000000001','CI attendance',15);
INSERT INTO public.competition_registrations(competition_id,user_id,status) VALUES
 ('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000002','active'),
 ('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000003','active');
INSERT INTO public.growth_levels VALUES ('newbie',0),('bronze',10);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$auth$;
-- Exact Production body copied from pg_get_functiondef.
CREATE OR REPLACE FUNCTION public.admin_mark_competition_member_attendance(p_competition_id uuid,p_user_id uuid,p_status text,p_note text DEFAULT NULL::text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
declare
  v_admin uuid := auth.uid();
  v_reg public.competition_registrations%rowtype;
  v_att public.competition_attendance%rowtype;
  v_comp public.competitions%rowtype;
  v_points integer := 0;
  v_was_awarded integer := 0;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以修改簽到紀錄'; end if;
  if p_status not in ('checked_in','late','no_show','cancelled') then raise exception '無效的簽到狀態'; end if;
  select * into v_reg from public.competition_registrations where competition_id=p_competition_id and user_id=p_user_id and status in ('active','approved') order by created_at desc limit 1;
  if not found then raise exception '此會員尚未完成活動報名'; end if;
  select * into v_comp from public.competitions where id=p_competition_id;
  if not found then raise exception '找不到活動'; end if;
  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=p_user_id for update;
  if not found then
    v_points := case when p_status in ('checked_in','late') then greatest(coalesce(v_comp.checkin_points,0),0) else 0 end;
    insert into public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded,note)
    values(p_competition_id,v_reg.id,p_user_id,p_status,case when p_status in ('checked_in','late') then now() else null end,v_points,nullif(trim(coalesce(p_note,'')),''))
    returning * into v_att;
  else
    if p_status in ('checked_in','late') and coalesce(v_att.points_awarded,0)=0 then
      v_points := greatest(coalesce(v_comp.checkin_points,0),0);
      update public.competition_attendance set status=p_status,checked_in_at=coalesce(checked_in_at,now()),points_awarded=v_points,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=v_att.id returning * into v_att;
    else
      update public.competition_attendance set status=p_status,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=v_att.id returning * into v_att;
    end if;
  end if;
  if v_points > 0 then
    update public.profiles set growth_points=coalesce(growth_points,0)+v_points where id=p_user_id;
    begin
      insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(p_user_id,v_points,'活動簽到：' || v_comp.name,'activity_checkin');
    exception when others then null; end;
    update public.profiles p
      set growth_level = coalesce((select gl.code from public.growth_levels gl where gl.min_points <= p.growth_points order by gl.min_points desc limit 1), p.growth_level, 'newbie')
      where p.id=p_user_id;
  end if;
  return jsonb_build_object('success',true,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_att.points_awarded);
end;
$function$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.admin_mark_competition_member_attendance(uuid,uuid,text,text) TO PUBLIC;
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.admin_mark_competition_member_attendance('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000002','checked_in',NULL);
  RAISE EXCEPTION 'anon unexpectedly changed attendance';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='anon unexpectedly changed attendance' THEN RAISE; END IF; END;
END $anon$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','41000000-0000-4000-8000-000000000002',false);
DO $member$
BEGIN
 BEGIN
  PERFORM public.admin_mark_competition_member_attendance('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000003','checked_in',NULL);
  RAISE EXCEPTION 'member unexpectedly changed attendance';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM='member unexpectedly changed attendance' THEN RAISE; END IF; END;
END $member$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','41000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v jsonb;
BEGIN
 v:=public.admin_mark_competition_member_attendance('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000002','checked_in','admin check-in');
 IF v->>'status'<>'checked_in' OR (v->>'points_awarded')::integer<>15 THEN RAISE EXCEPTION 'admin attendance update failed'; END IF;
 v:=public.admin_mark_competition_member_attendance('51000000-0000-4000-8000-000000000001','41000000-0000-4000-8000-000000000002','late','repeat update');
 IF v->>'status'<>'late' OR (v->>'points_awarded')::integer<>15 THEN RAISE EXCEPTION 'repeat attendance update changed awarded points'; END IF;
END $admin$;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT growth_points FROM public.profiles WHERE id='41000000-0000-4000-8000-000000000002')<>15 THEN RAISE EXCEPTION 'check-in points were duplicated or missing'; END IF;
 IF (SELECT count(*) FROM public.growth_point_transactions WHERE user_id='41000000-0000-4000-8000-000000000002')<>1 THEN RAISE EXCEPTION 'point transaction count mismatch'; END IF;
END $verify$;
SELECT 'PASS: exact Production admin attendance RPC enforces admin-only access and avoids duplicate points' AS result;
