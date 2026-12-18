-- Growth RPC authorization hardening.
-- Definitions copied from the live catalog and reviewed on 2026-11-16.
-- This file is for isolated verification first; never auto-apply to production.
-- Growth RPC authorization hardening.
-- Definitions copied from the live catalog and reviewed on 2026-11-16.
-- This file is for isolated verification first; never auto-apply to production.
-- This historical migration was captured before later production hardening.
-- Refuse to overwrite newer guarded definitions; reconcile them explicitly.
DO $preflight$
DECLARE
  v_config text[];
  v_definition text;
BEGIN
  IF pg_catalog.to_regprocedure('public.admin_delete_growth_reward(uuid)') IS NOT NULL THEN
    SELECT proconfig, pg_catalog.pg_get_functiondef(oid)
      INTO v_config, v_definition
    FROM pg_catalog.pg_proc
    WHERE oid = 'public.admin_delete_growth_reward(uuid)'::regprocedure;
    IF coalesce(v_config @> ARRAY['search_path=""'], false)
       AND v_definition ILIKE '%caller_role IS DISTINCT FROM ''admin''%' THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: admin_delete_growth_reward already has newer hardening; reconcile before applying historical migration';
    END IF;
  END IF;

  IF pg_catalog.to_regprocedure('public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamptz,timestamptz,integer,boolean)') IS NOT NULL THEN
    SELECT proconfig, pg_catalog.pg_get_functiondef(oid)
      INTO v_config, v_definition
    FROM pg_catalog.pg_proc
    WHERE oid = 'public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamptz,timestamptz,integer,boolean)'::regprocedure;
    IF coalesce(v_config @> ARRAY['search_path=""'], false)
       AND v_definition ILIKE '%caller_role IS DISTINCT FROM ''admin''%' THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: admin_upsert_growth_reward already has newer hardening; reconcile before applying historical migration';
    END IF;
  END IF;

  IF pg_catalog.to_regprocedure('public.refresh_growth_level(uuid)') IS NOT NULL THEN
    SELECT proconfig, pg_catalog.pg_get_functiondef(oid)
      INTO v_config, v_definition
    FROM pg_catalog.pg_proc
    WHERE oid = 'public.refresh_growth_level(uuid)'::regprocedure;
    IF coalesce(v_config @> ARRAY['search_path=""'], false)
       AND v_definition ILIKE '%auth.uid() IS DISTINCT FROM p_user_id%' THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: refresh_growth_level already has newer authorization hardening; reconcile before applying historical migration';
    END IF;
  END IF;
END
$preflight$;

BEGIN;

-- PostgreSQL grants EXECUTE to PUBLIC on new functions by default. The live
-- project also has per-schema defaults granting anon/authenticated EXECUTE.
-- Remove both defaults for project-owned functions so future SECURITY DEFINER
-- routines do not become public RPCs before an explicit allowlist grant.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres
  REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_delete_growth_reward(p_reward_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = ''
AS $function$
DECLARE
  n integer := 0;
  caller_role text;
BEGIN
  SELECT p.role INTO caller_role
  FROM public.profiles AS p
  WHERE p.id = auth.uid()
  LIMIT 1;

  IF auth.uid() IS NULL OR caller_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION '只有管理員可以刪除獎勵';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.growth_rewards AS gr WHERE gr.id = p_reward_id) THEN
    RAISE EXCEPTION '找不到這個獎勵';
  END IF;

  SELECT count(*) INTO n
  FROM public.growth_reward_redemptions AS grr
  WHERE grr.reward_id = p_reward_id;

  IF n > 0 THEN
    UPDATE public.growth_rewards
    SET enabled = false, updated_at = pg_catalog.now()
    WHERE id = p_reward_id;
    RETURN pg_catalog.jsonb_build_object('success', true, 'action', 'disabled', 'redemptions', n);
  END IF;

  DELETE FROM public.growth_rewards WHERE id = p_reward_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION '獎勵刪除失敗';
  END IF;

  RETURN pg_catalog.jsonb_build_object('success', true, 'action', 'deleted', 'redemptions', 0);
END;
$function$;


CREATE OR REPLACE FUNCTION public.admin_upsert_growth_reward(p_reward_id uuid, p_code text, p_title text, p_description text, p_icon text, p_category text, p_point_cost integer, p_min_level text, p_required_achievement_id uuid, p_user_limit integer, p_total_limit integer, p_coupon_title text, p_coupon_description text, p_coupon_discount text, p_coupon_expires_days integer, p_available_from timestamp with time zone, p_available_until timestamp with time zone, p_sort_order integer, p_enabled boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path = ''
AS $function$
DECLARE
  caller_role text;
  row_data public.growth_rewards%ROWTYPE;
BEGIN
  SELECT p.role INTO caller_role
  FROM public.profiles AS p
  WHERE p.id = auth.uid()
  LIMIT 1;

  IF auth.uid() IS NULL OR caller_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION '只有管理員可以管理獎勵';
  END IF;

  IF coalesce(pg_catalog.btrim(p_code), '') = '' THEN
    RAISE EXCEPTION '獎勵代碼不可空白';
  END IF;
  IF coalesce(pg_catalog.btrim(p_title), '') = '' THEN
    RAISE EXCEPTION '獎勵名稱不可空白';
  END IF;
  IF p_point_cost IS NULL OR p_point_cost < 1 THEN
    RAISE EXCEPTION '所需積分必須大於 0';
  END IF;
  IF p_user_limit IS NOT NULL AND p_user_limit < 1 THEN
    RAISE EXCEPTION '每人兌換上限必須大於 0';
  END IF;
  IF p_total_limit IS NOT NULL AND p_total_limit < 1 THEN
    RAISE EXCEPTION '總兌換上限必須大於 0';
  END IF;
  IF p_coupon_expires_days IS NOT NULL AND p_coupon_expires_days < 1 THEN
    RAISE EXCEPTION '優惠券有效天數必須大於 0';
  END IF;
  IF p_available_from IS NOT NULL AND p_available_until IS NOT NULL
     AND p_available_from >= p_available_until THEN
    RAISE EXCEPTION '開始時間必須早於結束時間';
  END IF;

  IF p_reward_id IS NULL THEN
    INSERT INTO public.growth_rewards (
      code, title, description, icon, category, reward_type, point_cost,
      min_level, required_achievement_id, user_limit, total_limit,
      coupon_title, coupon_description, coupon_discount, coupon_expires_days,
      available_from, available_until, sort_order, enabled
    ) VALUES (
      p_code, p_title, p_description, p_icon, p_category, 'coupon',
      p_point_cost, p_min_level, p_required_achievement_id, p_user_limit,
      p_total_limit, p_coupon_title, p_coupon_description, p_coupon_discount,
      p_coupon_expires_days, p_available_from, p_available_until, p_sort_order,
      p_enabled
    ) RETURNING * INTO row_data;
  ELSE
    UPDATE public.growth_rewards
    SET code = p_code, title = p_title, description = p_description,
        icon = p_icon, category = p_category, reward_type = 'coupon',
        point_cost = p_point_cost, min_level = p_min_level,
        required_achievement_id = p_required_achievement_id,
        user_limit = p_user_limit, total_limit = p_total_limit,
        coupon_title = p_coupon_title, coupon_description = p_coupon_description,
        coupon_discount = p_coupon_discount, coupon_expires_days = p_coupon_expires_days,
        available_from = p_available_from, available_until = p_available_until,
        sort_order = p_sort_order, enabled = p_enabled,
        updated_at = pg_catalog.now()
    WHERE id = p_reward_id
    RETURNING * INTO row_data;

    IF row_data.id IS NULL THEN
      RAISE EXCEPTION '找不到這個獎勵';
    END IF;
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'success', true, 'id', row_data.id,
    'action', CASE WHEN p_reward_id IS NULL THEN 'created' ELSE 'updated' END
  );
END;
$function$;


CREATE OR REPLACE FUNCTION public._refresh_growth_level_internal(p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare lvl public.growth_levels%rowtype;
begin
 select * into lvl from public.growth_levels where min_points <= coalesce((select growth_points from public.profiles where id=p_user_id),0) order by min_points desc,sort_order desc limit 1;
 if lvl.code is null then lvl.code:='newbie'; end if;
 update public.profiles set growth_level=lvl.code where id=p_user_id;
 return lvl.code;
end; $function$;


CREATE OR REPLACE FUNCTION public.refresh_growth_level(p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null
     or (auth.uid() is distinct from p_user_id
         and not exists (
           select 1 from public.profiles
           where id = auth.uid() and role = 'admin'
         )) then
    raise exception '沒有權限更新此會員等級';
  end if;

  return public._refresh_growth_level_internal(p_user_id);
end;
$function$;


-- The live routine used an unqualified growth_tasks%ROWTYPE under
-- search_path=public. Pin the type and all relation references explicitly.
CREATE OR REPLACE FUNCTION public.complete_growth_task(p_task_code text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  uid uuid := auth.uid();
  t public.growth_tasks%rowtype;
  n integer := 0;
  cycle text;
  completed boolean := false;
begin
  if uid is null then raise exception '請先登入'; end if;

  select * into t
  from public.growth_tasks
  where code=p_task_code
    and active=true
    and (start_at is null or now()>=start_at)
    and (end_at is null or now()<=end_at);

  if t.id is null then raise exception '找不到任務'; end if;

  cycle := case
    when t.cycle_type='daily' then to_char(now(),'YYYY-MM-DD')
    when t.cycle_type='weekly' then to_char(date_trunc('week',now()),'YYYY-MM-DD')
    else 'once'
  end;

  select exists(
    select 1 from public.growth_user_tasks
    where user_id=uid and task_id=t.id
      and cycle_key=cycle and completed_at is not null
  ) into completed;

  if completed then return true; end if;

  if t.task_type='profile_complete' then
    select count(*) into n
    from public.profiles
    where id=uid and coalesce(nullif(trim(nickname),''),'')<>'';
  elsif t.task_type='first_registration' then
    select count(*) into n
    from public.competition_registrations
    where user_id=uid and status in ('active','pending','approved');
  elsif t.task_type='first_result' then
    select count(*) into n
    from public.competition_results r
    join public.competitions c on c.id=r.competition_id
    where r.user_id=uid and c.published=true;
  elsif t.task_type='registration_count' then
    select count(*) into n
    from public.competition_registrations
    where user_id=uid and status in ('active','pending','approved')
      and (t.cycle_type='one_time' or created_at >= case
        when t.cycle_type='daily' then date_trunc('day',now())
        else date_trunc('week',now()) end);
  elsif t.task_type='result_count' then
    select count(*) into n
    from public.competition_results r
    join public.competitions c on c.id=r.competition_id
    where r.user_id=uid and c.published=true
      and (t.cycle_type='one_time' or r.created_at >= case
        when t.cycle_type='daily' then date_trunc('day',now())
        else date_trunc('week',now()) end);
  end if;

  insert into public.growth_user_tasks(user_id,task_id,cycle_key,progress)
  values(uid,t.id,cycle,least(n,t.requirement_count))
  on conflict(user_id,task_id,cycle_key) do update
    set progress=excluded.progress;

  if n>=t.requirement_count then
    update public.growth_user_tasks
    set completed_at=now(),progress=t.requirement_count
    where user_id=uid and task_id=t.id
      and cycle_key=cycle and completed_at is null;

    if t.reward_points>0 then
      perform public.award_growth_points(
        uid,t.reward_points,'完成任務：'||t.title,'task',t.id::text,
        'task:'||t.id::text||':'||uid::text||':'||cycle,null
      );
    end if;

    insert into public.notifications(user_id,title,content,type)
    values(
      uid,'🎯 任務完成！',
      '你已完成「'||t.title||'」'||
      case when t.reward_points>0 then '，獲得 +'||t.reward_points||' 積分。' else '。' end,
      '成長'
    );
    return true;
  end if;

  return false;
end;
$function$;

CREATE OR REPLACE FUNCTION public.award_growth_points(p_user_id uuid, p_amount integer, p_reason text, p_source_type text DEFAULT 'manual'::text, p_source_id text DEFAULT NULL::text, p_source_key text DEFAULT NULL::text, p_admin_user_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  new_points integer;
  old_points integer;
  old_level text;
  new_level text;
  level_name text;
begin
  if p_user_id is null or p_amount=0 then raise exception '積分資料無效'; end if;
  if p_source_key is not null and exists(select 1 from public.growth_point_transactions where source_key=p_source_key) then
    return coalesce((select growth_points from public.profiles where id=p_user_id),0);
  end if;
  select growth_points,growth_level into old_points,old_level from public.profiles where id=p_user_id for update;
  if old_points is null then raise exception '找不到會員'; end if;
  new_points:=old_points+p_amount;
  if new_points<0 then raise exception '積分不足，無法扣除'; end if;
  update public.profiles set growth_points=new_points where id=p_user_id;
  insert into public.growth_point_transactions(user_id,amount,reason,source_type,source_id,source_key,admin_user_id)
  values(p_user_id,p_amount,p_reason,p_source_type,p_source_id,p_source_key,p_admin_user_id);
  new_level:=public._refresh_growth_level_internal(p_user_id);

  if p_source_type <> 'reward' then
    insert into public.notifications(user_id,title,content,type)
    values(
      p_user_id,
      case when p_amount>0 then '💎 獲得成長積分' else '💎 使用成長積分' end,
      case when p_amount>0 then '你獲得 +'||p_amount||' 積分：'||coalesce(p_reason,'')
           else '你使用 '||abs(p_amount)||' 積分：'||coalesce(p_reason,'') end,
      '成長'
    );
  end if;

  if coalesce(old_level,'newbie') is distinct from new_level then
    select name into level_name from public.growth_levels where code=new_level;
    insert into public.notifications(user_id,title,content,type)
    values(p_user_id,'🎉 會員等級升級！','恭喜你從「'||coalesce((select name from public.growth_levels where code=old_level),'新手')||'」升級為「'||coalesce(level_name,new_level)||'」！','成長');
  end if;
  return new_points;
end; $function$;


CREATE OR REPLACE FUNCTION public.check_growth_achievements(p_user_id uuid DEFAULT auth.uid())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 a public.growth_achievements%rowtype;
 unlocked integer:=0;
 n integer:=0;
 pts integer:=0;
 streak integer:=0;
 days integer:=0;
begin
 if auth.uid() is null or (p_user_id is not null and auth.uid() is distinct from p_user_id and not exists (select 1 from public.profiles where id=auth.uid() and role='admin')) then
   raise exception '沒有權限檢查此會員成就';
 end if;
 if p_user_id is null then return 0; end if;
 select growth_points into pts from public.profiles where id=p_user_id;
 select count(*) into days from public.growth_activity_days where user_id=p_user_id and activity_date >= date_trunc('month',current_date)::date;
 if days=0 then select count(*) into days from public.growth_activity_days where user_id=p_user_id; end if;
 if exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=current_date) then
   n:=0; while exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=(current_date-n)) loop n:=n+1; end loop; streak:=n;
 end if;
 for a in select * from public.growth_achievements where active=true loop
   if exists(select 1 from public.growth_user_achievements where user_id=p_user_id and achievement_id=a.id) then continue; end if;
   n:=0;
   if a.achievement_type='registration_count' then
     select count(*) into n from public.competition_registrations where user_id=p_user_id and status in ('active','pending','approved');
   elsif a.achievement_type='result_place' then
     select count(*) into n from public.competition_results where user_id=p_user_id and place=1;
   elsif a.achievement_type='points' then n:=coalesce(pts,0);
   elsif a.achievement_type='active_days' then n:=days;
   elsif a.achievement_type='login_streak' then n:=streak;
   elsif a.achievement_type='registration_streak' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date >= current_date-6;
   elsif a.achievement_type='night_visit' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date=current_date and extract(hour from now()) between 0 and 4;
   elsif a.achievement_type='weekend_visit' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date=current_date and extract(isodow from current_date) in (6,7);
   end if;
   if n>=a.requirement_count then
     insert into public.growth_user_achievements(user_id,achievement_id) values(p_user_id,a.id) on conflict do nothing;
     if found then
       unlocked:=unlocked+1;
       insert into public.notifications(user_id,title,content,type)
       values(p_user_id,'🥚 彩蛋成就解鎖！','恭喜你發現「'||a.title||'」'||case when a.reward_points>0 then '，獲得 +'||a.reward_points||' 積分。' else '。' end,'成長');
       if a.reward_points>0 then perform public.award_growth_points(p_user_id,a.reward_points,'解鎖成就：'||a.title,'achievement',a.id::text,'achievement:'||a.id::text||':'||p_user_id::text,null); end if;
     end if;
   end if;
 end loop;
 return unlocked;
end; $function$;


CREATE OR REPLACE FUNCTION public.check_activity_badges(p_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=coalesce(p_user_id,auth.uid());
  v_count integer; v_points integer; v_no_show integer; v_unlocked integer:=0; b record;
begin
  if v_user is null then raise exception '請先登入'; end if;
  if auth.uid() is null or (p_user_id is not null and p_user_id is distinct from auth.uid() and not exists(select 1 from public.profiles where id=auth.uid() and role='admin')) then raise exception '沒有權限'; end if;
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
end $function$
;

REVOKE EXECUTE ON FUNCTION public.admin_delete_growth_reward(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_upsert_growth_reward(uuid, text, text, text, text, text, integer, text, uuid, integer, integer, text, text, text, integer, timestamptz, timestamptz, integer, boolean) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.award_growth_points(uuid, integer, text, text, text, text, uuid) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.check_growth_achievements(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.refresh_growth_level(uuid) FROM PUBLIC, anon;
REVOKE ALL PRIVILEGES ON FUNCTION public._refresh_growth_level_internal(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_delete_growth_reward(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_upsert_growth_reward(uuid, text, text, text, text, text, integer, text, uuid, integer, integer, text, text, text, integer, timestamptz, timestamptz, integer, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.check_growth_achievements(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.check_activity_badges(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_activity_badges(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.increment_download_count(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_growth_level(uuid) TO authenticated;


-- Fail-closed EXECUTE policy for public SECURITY DEFINER routines.
-- Revoke inherited/default API grants first, then grant authenticated only to
-- reviewed RPC signatures. New or overloaded routines remain denied by default.
-- Trigger functions keep their trigger bindings but are not callable as RPCs.
DO $acl_hardening$
DECLARE
  r record;
  authenticated_allowlist text[] := ARRAY[
    'admin_activity_analytics()',
    'admin_adjust_growth_points(uuid,integer,text)',
    'admin_apply_competition_rewards(uuid)',
    'admin_cancel_order(uuid)',
    'admin_complete_order(uuid)',
    'admin_delete_growth_reward(uuid)',
    'admin_delete_video(uuid)',
    'admin_grant_competition_reward(uuid,text,text,text,integer,uuid)',
    'admin_mark_competition_attendance(uuid,text,text)',
    'admin_mark_competition_member_attendance(uuid,uuid,text,text)',
    'admin_mark_order_paid(uuid)',
    'admin_promote_competition_waitlist(uuid)',
    'admin_reset_growth_member(uuid,text)',
    'admin_settle_competition(uuid)',
    'admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamp with time zone,timestamp with time zone,integer,boolean)',
    'admin_upsert_video(jsonb)',
    'check_activity_badges(uuid)',
    'check_growth_achievements(uuid)',
    'checkin_competition(uuid,text)',
    'close_my_support_ticket(uuid)',
    'complete_growth_task(text)',
    'create_cash_order(uuid,integer,text)',
    'increment_download_count(uuid)',
    'is_admin_user()',
    'join_competition_waitlist(uuid,text)',
    'record_growth_activity()',
    'redeem_growth_reward(uuid)',
    'refresh_growth_level(uuid)',
    'use_growth_coupon(uuid)'
  ];
BEGIN
  FOR r IN
    SELECT p.oid,
           p.oid::regprocedure::text AS signature,
           p.proname,
           p.prorettype = 'trigger'::regtype AS is_trigger
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef = true
      AND p.prokind = 'f'
  LOOP
    IF r.is_trigger THEN
      EXECUTE format(
        'REVOKE ALL PRIVILEGES ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',
        r.signature
      );
    ELSE
      EXECUTE format(
        'REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated',
        r.signature
      );

      -- PUBLIC policies on published resources call is_admin(); anon needs
      -- this helper only, and it returns false when auth.uid() is NULL.
      IF r.signature = 'is_admin()' THEN
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated', r.signature);
      ELSIF replace(r.signature, ', ', ',') = ANY(authenticated_allowlist) THEN
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.signature);
      END IF;
    END IF;
  END LOOP;
END;
$acl_hardening$;

COMMIT;
