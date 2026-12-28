-- Isolated regression test for the exact Production checkin_competition body.
-- Disposable PostgreSQL fixtures only. Never run this test against Production.
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, growth_points integer DEFAULT 0, growth_level text);
CREATE TABLE public.competitions(
 id uuid PRIMARY KEY, name text NOT NULL, published boolean NOT NULL DEFAULT true,
 checkin_enabled boolean NOT NULL DEFAULT true, checkin_code text NOT NULL,
 checkin_start_at timestamptz, checkin_end_at timestamptz, checkin_points integer DEFAULT 0
);
CREATE TABLE public.competition_registrations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, user_id uuid NOT NULL,
 status text NOT NULL, created_at timestamptz DEFAULT now()
);
CREATE TABLE public.competition_attendance(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, registration_id uuid NOT NULL,
 user_id uuid NOT NULL, status text NOT NULL, checked_in_at timestamptz,
 points_awarded integer DEFAULT 0, updated_at timestamptz DEFAULT now(), UNIQUE(competition_id,user_id)
);
CREATE TABLE public.growth_point_transactions(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, amount integer, reason text, source_type text
);
CREATE TABLE public.growth_levels(code text PRIMARY KEY, min_points integer NOT NULL);
CREATE TABLE public.growth_activity_calls(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY);
INSERT INTO public.profiles(id,growth_points,growth_level) VALUES
 ('62000000-0000-4000-8000-000000000001',0,'newbie'),
 ('62000000-0000-4000-8000-000000000002',0,'newbie'),
 ('62000000-0000-4000-8000-000000000003',0,'newbie');
INSERT INTO public.competitions(id,name,published,checkin_enabled,checkin_code,checkin_points)
VALUES ('72000000-0000-4000-8000-000000000001','CI checkin',true,true,'CI-2026',15);
INSERT INTO public.competition_registrations(competition_id,user_id,status) VALUES
 ('72000000-0000-4000-8000-000000000001','62000000-0000-4000-8000-000000000002','active');
INSERT INTO public.growth_levels VALUES ('newbie',0),('bronze',10);
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$auth$;
-- Test double only: verifies that the growth activity hook is called once.
CREATE OR REPLACE FUNCTION public.record_growth_activity()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $hook$
BEGIN INSERT INTO public.growth_activity_calls DEFAULT VALUES; END;
$hook$;
-- Exact Production body copied from pg_get_functiondef.
CREATE OR REPLACE FUNCTION public.checkin_competition(p_competition_id uuid, p_code text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
declare
  v_user uuid := auth.uid();
  v_comp public.competitions%rowtype;
  v_reg public.competition_registrations%rowtype;
  v_att public.competition_attendance%rowtype;
  v_points integer := 0;
  v_status text := 'checked_in';
begin
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  select * into v_comp from public.competitions where id=p_competition_id and published=true;
  if not found then raise exception '找不到已公布的活動'; end if;
  if not coalesce(v_comp.checkin_enabled,false) then raise exception '此活動尚未開放簽到'; end if;
  if coalesce(v_comp.checkin_code,'') <> coalesce(trim(p_code),'') then raise exception '簽到碼錯誤'; end if;
  if v_comp.checkin_start_at is not null and now() < v_comp.checkin_start_at then raise exception '尚未到簽到時間'; end if;
  if v_comp.checkin_end_at is not null and now() > v_comp.checkin_end_at then raise exception '簽到時間已結束'; end if;

  select * into v_reg from public.competition_registrations
  where competition_id=p_competition_id and user_id=v_user and status in ('active','approved')
  order by created_at desc limit 1;
  if not found then raise exception '請先完成活動報名'; end if;

  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=v_user;
  if found and v_att.status in ('checked_in','late') then
    return jsonb_build_object('success',true,'already',true,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_att.points_awarded);
  end if;

  v_points := greatest(coalesce(v_comp.checkin_points,0),0);
  if v_att.id is null then
    insert into public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded)
    values(v_comp.id,v_reg.id,v_user,v_status,now(),v_points)
    returning * into v_att;
  else
    update public.competition_attendance set registration_id=v_reg.id,status=v_status,checked_in_at=now(),points_awarded=v_points,updated_at=now() where id=v_att.id returning * into v_att;
  end if;

  if v_points > 0 then
    update public.profiles
      set growth_points = coalesce(growth_points,0) + v_points
      where id = v_user;
    begin
      insert into public.growth_point_transactions(user_id,amount,reason,source_type)
        values(v_user,v_points,'活動簽到：' || v_comp.name,'activity_checkin');
    exception when others then
      null;
    end;
    update public.profiles p
      set growth_level = coalesce((select gl.code from public.growth_levels gl where gl.min_points <= p.growth_points order by gl.min_points desc limit 1), p.growth_level, 'newbie')
      where p.id=v_user;
  end if;

  begin
    perform public.record_growth_activity();
  exception when others then
    null;
  end;

  return jsonb_build_object('success',true,'already',false,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_points);
end;
$function$;
GRANT USAGE ON SCHEMA auth TO anon,authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.checkin_competition(uuid,text) TO PUBLIC;
SET ROLE anon;
DO $anon$
BEGIN
 BEGIN
  PERFORM public.checkin_competition('72000000-0000-4000-8000-000000000001','CI-2026');
  RAISE EXCEPTION 'anon unexpectedly checked in';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='anon unexpectedly checked in' THEN RAISE; END IF;
 END;
END $anon$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','62000000-0000-4000-8000-000000000003',false);
DO $unregistered$
BEGIN
 BEGIN
  PERFORM public.checkin_competition('72000000-0000-4000-8000-000000000001','CI-2026');
  RAISE EXCEPTION 'unregistered member unexpectedly checked in';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='unregistered member unexpectedly checked in' THEN RAISE; END IF;
 END;
END $unregistered$;
SELECT set_config('request.jwt.claim.sub','62000000-0000-4000-8000-000000000002',false);
DO $wrong_code$
BEGIN
 BEGIN
  PERFORM public.checkin_competition('72000000-0000-4000-8000-000000000001','WRONG');
  RAISE EXCEPTION 'wrong code unexpectedly accepted';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM='wrong code unexpectedly accepted' THEN RAISE; END IF;
 END;
END $wrong_code$;
DO $valid_checkin$
DECLARE v jsonb;
BEGIN
 v:=public.checkin_competition('72000000-0000-4000-8000-000000000001',' CI-2026 ');
 IF v->>'success'<>'true' OR v->>'already'<>'false' OR v->>'status'<>'checked_in' OR (v->>'points_awarded')::integer<>15 THEN
  RAISE EXCEPTION 'valid member check-in failed: %',v;
 END IF;
 v:=public.checkin_competition('72000000-0000-4000-8000-000000000001','CI-2026');
 IF v->>'success'<>'true' OR v->>'already'<>'true' THEN RAISE EXCEPTION 'duplicate check-in was not idempotent: %',v; END IF;
END $valid_checkin$;
RESET ROLE;
DO $verify$
BEGIN
 IF (SELECT growth_points FROM public.profiles WHERE id='62000000-0000-4000-8000-000000000002')<>15 THEN RAISE EXCEPTION 'check-in points duplicated or missing'; END IF;
 IF (SELECT count(*) FROM public.growth_point_transactions WHERE user_id='62000000-0000-4000-8000-000000000002' AND source_type='activity_checkin')<>1 THEN RAISE EXCEPTION 'check-in transaction count mismatch'; END IF;
 IF (SELECT count(*) FROM public.competition_attendance WHERE user_id='62000000-0000-4000-8000-000000000002' AND status='checked_in')<>1 THEN RAISE EXCEPTION 'attendance row missing or duplicated'; END IF;
 IF (SELECT count(*) FROM public.growth_activity_calls)<>1 THEN RAISE EXCEPTION 'growth activity hook should run exactly once'; END IF;
 IF (SELECT growth_level FROM public.profiles WHERE id='62000000-0000-4000-8000-000000000002')<>'bronze' THEN RAISE EXCEPTION 'growth level was not recalculated'; END IF;
END $verify$;
SELECT 'PASS: exact Production self-check-in RPC validates login, registration and code, awards once, and blocks duplicate check-in' AS result;
