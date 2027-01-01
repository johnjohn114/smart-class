-- Maintenance operation RPC guards draft v0.1
-- DEVELOPMENT DRAFT ONLY. DO NOT RUN AGAINST PRODUCTION.
-- Apply only after maintenance-private-schema-rpc-draft-v0.1.sql in an isolated
-- validation database. No ACLs are changed; CREATE OR REPLACE preserves existing grants.
-- Member and administrator RPCs are guarded; definitions are copied from the reviewed schema snapshot.
-- Event registration/waitlist/attendance table triggers remain the second line
-- of defense for direct table writes and event admin operations during maintenance.

BEGIN;

DO $preflight$
DECLARE
  target regprocedure;
BEGIN
  IF pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION_FAILED: apply the private maintenance schema draft first';
  END IF;
  FOREACH target IN ARRAY ARRAY['public.checkin_competition(uuid, text)'::regprocedure, 'public.join_competition_waitlist(uuid, text)'::regprocedure, 'public.complete_growth_task(text)'::regprocedure, 'public.record_growth_activity()'::regprocedure, 'public.redeem_growth_reward(uuid)'::regprocedure, 'public.use_growth_coupon(uuid)'::regprocedure, 'public.create_cash_order(uuid, integer, text)'::regprocedure, 'public.close_my_support_ticket(uuid)'::regprocedure, 'public.increment_download_count(uuid)'::regprocedure, 'public.admin_promote_competition_waitlist(uuid)'::regprocedure, 'public.admin_settle_competition(uuid)'::regprocedure, 'public.admin_mark_competition_member_attendance(uuid, uuid, text, text)'::regprocedure, 'public.admin_grant_competition_reward(uuid, text, text, text, integer, uuid)'::regprocedure, 'public.admin_reset_growth_member(uuid, text)'::regprocedure, 'public.admin_adjust_growth_points(uuid, integer, text)'::regprocedure, 'public.admin_upsert_video(jsonb)'::regprocedure, 'public.admin_delete_video(uuid)'::regprocedure] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_catalog.pg_proc p
      WHERE p.oid=target
        AND p.prosecdef IS TRUE
        AND pg_catalog.pg_get_userbyid(p.proowner)='postgres'
    ) THEN
      RAISE EXCEPTION 'PRECONDITION_FAILED: expected postgres-owned SECURITY DEFINER function %', target;
    END IF;
  END LOOP;
END
$preflight$;

-- Admin management RPCs: maintenance guards run before any write.

-- admin_promote_competition_waitlist: events_competitions
CREATE OR REPLACE FUNCTION public.admin_promote_competition_waitlist(p_waitlist_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid:=auth.uid();
  v_wait public.competition_waitlist%rowtype;
  v_comp public.competitions%rowtype;
  v_count integer;
  v_status text;
  v_reg public.competition_registrations%rowtype;
begin
if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以遞補候補會員'; end if;
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;

  select * into v_wait from public.competition_waitlist where id=p_waitlist_id and status='waiting' for update;
  if not found then raise exception '找不到等待中的候補'; end if;
  select * into v_comp from public.competitions where id=v_wait.competition_id for update;
  if not found then raise exception '找不到活動'; end if;
  if v_comp.registration_capacity is null then raise exception '此活動沒有設定名額上限'; end if;
  select count(*)::integer into v_count from public.competition_registrations where competition_id=v_comp.id and status in ('active','approved','pending');
  if v_count >= v_comp.registration_capacity then raise exception '目前仍沒有空缺名額'; end if;
  v_status:=case when coalesce(v_comp.registration_approval,false) then 'pending' else 'active' end;
  insert into public.competition_registrations(competition_id,user_id,member_no,nickname,email,note,status,custom_fields)
  values(v_comp.id,v_wait.user_id,v_wait.member_no,v_wait.nickname,v_wait.email,v_wait.note,v_status,'{}'::jsonb)
  returning * into v_reg;
  update public.competition_waitlist set status='promoted',promoted_at=now() where id=v_wait.id;
  return jsonb_build_object('success',true,'registration_id',v_reg.id,'user_id',v_wait.user_id,'status',v_status);
exception when unique_violation then
  raise exception '此會員已經有報名紀錄';
end;
$function$;

-- admin_settle_competition: events_competitions
CREATE OR REPLACE FUNCTION public.admin_settle_competition(p_competition_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_comp public.competitions%rowtype; v_reg record; v_att public.competition_attendance%rowtype; v_completion integer; v_completed integer:=0; v_no_show integer:=0; v_points integer:=0; v_reward jsonb;
begin
if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以結算活動'; end if;
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;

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

-- admin_mark_competition_member_attendance: events_competitions
CREATE OR REPLACE FUNCTION public.admin_mark_competition_member_attendance(p_competition_id uuid, p_user_id uuid, p_status text, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid := auth.uid();
  v_reg public.competition_registrations%rowtype;
  v_att public.competition_attendance%rowtype;
  v_comp public.competitions%rowtype;
  v_points integer := 0;
  v_was_awarded integer := 0;
begin
if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以修改簽到紀錄'; end if;
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;

  if p_status not in ('checked_in','late','no_show','cancelled') then raise exception '無效的簽到狀態'; end if;
  select * into v_reg from public.competition_registrations where competition_id=p_competition_id and user_id=p_user_id and status in ('active','approved') order by created_at desc limit 1;
  if not found then raise exception '此會員尚未完成活動報名'; end if;
  select * into v_comp from public.competitions where id=p_competition_id;
  if not found then raise exception '找不到活動'; end if;
  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=p_user_id for update;
  if not found then
    v_points := case when p_status in ('checked_in','late') then greatest(coalesce(v_comp.checkin_points,0),0) else 0 end;
    insert into public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded,note)
    values(p_competition_id,v_reg.id,p_user_id,p_status,case when p_status in ('checked_in','late') then now() else null end,v_points,nullif(trim(coalesce(p_note,'')),'')) returning * into v_att;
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

-- admin_grant_competition_reward: events_competitions
CREATE OR REPLACE FUNCTION public.admin_grant_competition_reward(p_competition_id uuid, p_reward_type text, p_title text, p_description text DEFAULT NULL::text, p_points integer DEFAULT NULL::integer, p_badge_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_rule public.competition_reward_rules%rowtype;
begin
if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以設定活動獎勵'; end if;
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;

  if p_reward_type not in ('points','badge') then raise exception '獎勵類型錯誤'; end if;
  if p_reward_type='points' and greatest(coalesce(p_points,0),0)=0 then raise exception '積分獎勵必須大於 0'; end if;
  if p_reward_type='badge' and p_badge_id is null then raise exception '徽章獎勵需要指定徽章'; end if;
  insert into public.competition_reward_rules(competition_id,reward_type,reward_value,badge_id,title,description)
  values(p_competition_id,p_reward_type,case when p_reward_type='points' then greatest(coalesce(p_points,0),0) else null end,p_badge_id,p_title,p_description)
  returning * into v_rule;
  return jsonb_build_object('success',true,'rule_id',v_rule.id);
end $function$;

-- admin_reset_growth_member: membership_growth
CREATE OR REPLACE FUNCTION public.admin_reset_growth_member(p_user_id uuid, p_reason text DEFAULT '管理員手動重置'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p public.profiles%rowtype;
  rid uuid;
  reset_no integer;
  before_active integer:=0;
  before_streak integer:=0;
  before_tasks integer:=0;
  before_achievements integer:=0;
  cur date;
  n integer:=0;
  a record;
begin
if auth.uid() is null or not public.is_admin() then
    raise exception '只有管理員可以執行會員成長重置';
  end if;
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;

  if p_user_id is null then raise exception '缺少會員 ID'; end if;

  select * into p from public.profiles where id=p_user_id for update;
  if not found then raise exception '找不到會員'; end if;

  select count(*) into before_active
  from public.growth_activity_days
  where user_id=p_user_id
    and activity_date >= date_trunc('month', current_date)::date;
  if before_active=0 then
    select count(*) into before_active from public.growth_activity_days where user_id=p_user_id;
  end if;

  if exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=current_date) then
    cur:=current_date;
    while exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=cur) loop
      before_streak:=before_streak+1;
      cur:=cur-1;
    end loop;
  end if;

  select count(*) into before_tasks
  from public.growth_user_tasks
  where user_id=p_user_id and completed_at is not null;

  select count(*) into before_achievements
  from public.growth_user_achievements
  where user_id=p_user_id;

  select coalesce(max(reset_no),0)+1 into reset_no
  from public.growth_reset_history
  where user_id=p_user_id;

  insert into public.growth_reset_history(
    user_id,reset_by,reset_no,reason,before_points,after_points,
    before_level,after_level,before_active_days,before_login_streak,
    before_completed_tasks,before_achievements
  ) values (
    p_user_id,auth.uid(),reset_no,
    coalesce(nullif(trim(p_reason),''),'管理員手動重置'),
    coalesce(p.growth_points,0),0,
    coalesce(p.growth_level,'newbie'),'newbie',
    before_active,before_streak,before_tasks,before_achievements
  ) returning id into rid;

  -- 封存目前已解鎖成就，讓重置後可以重新挑戰；歷史仍保留。
  insert into public.growth_achievement_unlock_history(
    user_id,achievement_id,unlocked_at,reset_history_id,snapshot_title,snapshot_reward_points
  )
  select ua.user_id,ua.achievement_id,ua.unlocked_at,rid,a.title,a.reward_points
  from public.growth_user_achievements ua
  join public.growth_achievements a on a.id=ua.achievement_id
  where ua.user_id=p_user_id;

  delete from public.growth_user_achievements where user_id=p_user_id;
  delete from public.growth_user_tasks where user_id=p_user_id;
  delete from public.growth_activity_days where user_id=p_user_id;

  update public.profiles
  set growth_points=0,growth_level='newbie'
  where id=p_user_id;

  insert into public.notifications(user_id,title,content,type)
  values(
    p_user_id,
    '🏆 會員成長已重置',
    '你的會員成長進度已重置為 0 點／新手等級；歷史紀錄與已兌換獎勵仍會保留。',
    '成長'
  );

  return jsonb_build_object(
    'reset_id',rid,
    'reset_no',reset_no,
    'before_points',coalesce(p.growth_points,0),
    'after_points',0,
    'before_level',coalesce(p.growth_level,'newbie'),
    'after_level','newbie',
    'before_active_days',before_active,
    'before_login_streak',before_streak,
    'before_completed_tasks',before_tasks,
    'before_achievements',before_achievements
  );
end;
$function$;

-- admin_adjust_growth_points: membership_growth
CREATE OR REPLACE FUNCTION public.admin_adjust_growth_points(p_user_id uuid, p_amount integer, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
if not public.is_admin() then raise exception '沒有管理員權限'; end if;
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;

 if p_reason is null or trim(p_reason)='' then raise exception '請填寫調整原因'; end if;
 return public.award_growth_points(p_user_id,p_amount,p_reason,'admin',null,null,auth.uid());
end; $function$;

-- admin_upsert_video: video_content
CREATE OR REPLACE FUNCTION public.admin_upsert_video(p_video jsonb)
 RETURNS videos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.videos;
begin
if not public.is_admin_user() then raise exception 'not authorized'; end if;
  IF private.maintenance_scope_is_active('video_content') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'video_content';
  END IF;

  if nullif(trim(p_video->>'title'),'') is null then raise exception '影片標題不能為空'; end if;
  if nullif(trim(p_video->>'youtube_id'),'') is null then raise exception 'YouTube 影片 ID 不能為空'; end if;
  if nullif(trim(p_video->>'youtube_url'),'') is null then raise exception 'YouTube 網址不能為空'; end if;
  if (p_video->>'id') is not null and nullif(p_video->>'id','') is not null then
    update public.videos set
      title=trim(p_video->>'title'), description=coalesce(p_video->>'description',''), youtube_url=trim(p_video->>'youtube_url'), youtube_id=trim(p_video->>'youtube_id'), thumbnail_url=coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'), category=coalesce(nullif(trim(p_video->>'category'),''),'其他'), featured=coalesce((p_video->>'featured')::boolean,false), published=coalesce((p_video->>'published')::boolean,true), sort_order=coalesce((p_video->>'sort_order')::integer,0), published_at=coalesce(nullif(p_video->>'published_at','')::timestamptz,now()), updated_at=now()
    where id=(p_video->>'id')::uuid returning * into r;
    if r.id is null then raise exception '找不到影片'; end if;
  else
    insert into public.videos(title,description,youtube_url,youtube_id,thumbnail_url,category,featured,published,sort_order,published_at)
    values(trim(p_video->>'title'),coalesce(p_video->>'description',''),trim(p_video->>'youtube_url'),trim(p_video->>'youtube_id'),coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'),coalesce(nullif(trim(p_video->>'category'),''),'其他'),coalesce((p_video->>'featured')::boolean,false),coalesce((p_video->>'published')::boolean,true),coalesce((p_video->>'sort_order')::integer,0),coalesce(nullif(p_video->>'published_at','')::timestamptz,now())) returning * into r;
  end if;
  return r;
end;
$function$;

-- admin_delete_video: video_content
CREATE OR REPLACE FUNCTION public.admin_delete_video(p_video_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
if not public.is_admin_user() then raise exception 'not authorized'; end if;
  IF private.maintenance_scope_is_active('video_content') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'video_content';
  END IF;

  delete from public.videos where id=p_video_id;
  return found;
end;
$function$;


-- checkin_competition: events_competitions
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
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;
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

-- close_my_support_ticket: store_support
CREATE OR REPLACE FUNCTION public.close_my_support_ticket(p_ticket_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  IF private.maintenance_scope_is_active('store_support') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'store_support';
  END IF;
  update public.support_tickets
     set status='closed', updated_at=now()
   where id=p_ticket_id
     and user_id=auth.uid()
     and status <> 'closed';
  return found;
end;
$function$;

-- complete_growth_task: membership_growth
CREATE OR REPLACE FUNCTION public.complete_growth_task(p_task_code text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); t growth_tasks%rowtype; n integer:=0; cycle text; completed boolean:=false;
begin
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;
 if uid is null then raise exception '請先登入'; end if;
 select * into t from public.growth_tasks where code=p_task_code and active=true and (start_at is null or now()>=start_at) and (end_at is null or now()<=end_at);
 if t.id is null then raise exception '找不到任務'; end if;
 cycle:=case when t.cycle_type='daily' then to_char(now(),'YYYY-MM-DD') when t.cycle_type='weekly' then to_char(date_trunc('week',now()),'YYYY-MM-DD') else 'once' end;
 select exists(select 1 from public.growth_user_tasks where user_id=uid and task_id=t.id and cycle_key=cycle and completed_at is not null) into completed;
 if completed then return true; end if;
 if t.task_type='profile_complete' then select count(*) into n from public.profiles where id=uid and coalesce(nullif(trim(nickname),''),'')<>'';
 elsif t.task_type='first_registration' then select count(*) into n from public.competition_registrations where user_id=uid and status in ('active','pending','approved');
 elsif t.task_type='first_result' then select count(*) into n from public.competition_results r join public.competitions c on c.id=r.competition_id where r.user_id=uid and c.published=true;
 elsif t.task_type='registration_count' then select count(*) into n from public.competition_registrations where user_id=uid and status in ('active','pending','approved') and (t.cycle_type='one_time' or created_at >= case when t.cycle_type='daily' then date_trunc('day',now()) else date_trunc('week',now()) end);
 elsif t.task_type='result_count' then select count(*) into n from public.competition_results r join public.competitions c on c.id=r.competition_id where r.user_id=uid and c.published=true and (t.cycle_type='one_time' or r.created_at >= case when t.cycle_type='daily' then date_trunc('day',now()) else date_trunc('week',now()) end);
 end if;
 insert into public.growth_user_tasks(user_id,task_id,cycle_key,progress) values(uid,t.id,cycle,least(n,t.requirement_count)) on conflict(user_id,task_id,cycle_key) do update set progress=excluded.progress;
 if n>=t.requirement_count then
   update public.growth_user_tasks set completed_at=now(),progress=t.requirement_count where user_id=uid and task_id=t.id and cycle_key=cycle and completed_at is null;
   if t.reward_points>0 then perform public.award_growth_points(uid,t.reward_points,'完成任務：'||t.title,'task',t.id::text,'task:'||t.id::text||':'||uid::text||':'||cycle,null); end if;
   insert into public.notifications(user_id,title,content,type)
   values(uid,'🎯 任務完成！','你已完成「'||t.title||'」'||case when t.reward_points>0 then '，獲得 +'||t.reward_points||' 積分。' else '。' end,'成長');
   return true;
 end if;
 return false;
end; $function$;

-- create_cash_order: store_support
CREATE OR REPLACE FUNCTION public.create_cash_order(p_product_id uuid, p_quantity integer DEFAULT 1, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=auth.uid();
  v_product public.products%rowtype;
  v_order public.orders%rowtype;
  v_total numeric(12,2);
begin
  IF private.maintenance_scope_is_active('store_support') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'store_support';
  END IF;
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  if greatest(coalesce(p_quantity,0),0) < 1 then raise exception '購買數量至少為 1'; end if;

  select * into v_product from public.products where id=p_product_id and active=true for update;
  if not found then raise exception '商品不存在或目前未上架'; end if;
  if coalesce(v_product.price,0) < 0 then raise exception '商品價格無效'; end if;

  v_total:=round(coalesce(v_product.price,0)*p_quantity,2);
  insert into public.orders(user_id,status,payment_method,total_amount,note)
  values(v_user,'pending_payment','cash',v_total,left(coalesce(p_note,''),500))
  returning * into v_order;

  insert into public.order_items(order_id,product_id,product_name,unit_price,quantity,subtotal)
  values(v_order.id,v_product.id,v_product.name,v_product.price,p_quantity,v_total);

  begin
    insert into public.notifications(user_id,type,title,content)
    values(v_user,'訂單','🧾 訂單已建立','訂單 '||v_order.order_no||' 已建立，付款方式為線下現金，應付 NT$ '||to_char(v_total,'FM999,999,990.00')||'。');
  exception when others then null;
  end;

  return jsonb_build_object('success',true,'order_id',v_order.id,'order_no',v_order.order_no,'total_amount',v_total,'payment_method','cash');
end $function$;

-- increment_download_count: downloads_app
-- Only active visitor accounts and administrators may increment counters.
CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION '請先登入會員帳號'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles AS p
     WHERE p.id = v_user_id AND p.role = 'admin'
  ) AND NOT EXISTS (
    SELECT 1
      FROM public.profiles AS p
      JOIN public.visitor_accounts AS va ON va.id = p.id
     WHERE p.id = v_user_id
       AND p.role = 'visitor'
       AND va.active IS TRUE
       AND va.is_active IS TRUE
  ) THEN
    RAISE EXCEPTION '僅啟用中的訪客帳號與管理員可以執行此操作'
      USING ERRCODE = '42501';
  END IF;

  IF private.maintenance_scope_is_active('downloads_app') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'downloads_app';
  END IF;

  UPDATE public.download_files
  SET download_count = COALESCE(download_count, 0) + 1,
      updated_at = now()
  WHERE id = p_file_id AND published = true;
END;
$function$;

-- join_competition_waitlist: events_competitions
CREATE OR REPLACE FUNCTION public.join_competition_waitlist(p_competition_id uuid, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=auth.uid();
  v_comp public.competitions%rowtype;
  v_profile public.profiles%rowtype;
  v_email text;
  v_existing public.competition_waitlist%rowtype;
  v_registered integer;
  v_position integer;
  v_row public.competition_waitlist%rowtype;
begin
  IF private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'events_competitions';
  END IF;
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  select * into v_comp from public.competitions where id=p_competition_id and published=true;
  if not found then raise exception '找不到已公布的活動'; end if;
  if not coalesce(v_comp.waitlist_enabled,true) then raise exception '此活動未開放候補'; end if;
  if v_comp.registration_deadline is not null and now()>v_comp.registration_deadline then raise exception '報名已截止'; end if;
  if v_comp.registration_capacity is null then raise exception '此活動沒有設定名額上限'; end if;

  if exists(select 1 from public.competition_registrations r where r.competition_id=p_competition_id and r.user_id=v_user and r.status in ('active','approved','pending')) then
    raise exception '你已經有這場活動的報名紀錄';
  end if;
  select * into v_existing from public.competition_waitlist where competition_id=p_competition_id and user_id=v_user;
  if found and v_existing.status='waiting' then
    return jsonb_build_object('success',true,'already',true,'waitlist_id',v_existing.id,'position',v_existing.position,'status',v_existing.status);
  end if;

  select count(*)::integer into v_registered from public.competition_registrations
  where competition_id=p_competition_id and status in ('active','approved','pending');
  if v_registered < v_comp.registration_capacity then raise exception '目前仍有名額，可以直接報名'; end if;

  select * into v_profile from public.profiles where id=v_user;
  select email into v_email from auth.users where id=v_user;
  select coalesce(max(position),0)+1 into v_position from public.competition_waitlist where competition_id=p_competition_id;
  if found and v_existing.id is not null then
    update public.competition_waitlist set status='waiting',position=v_position,created_at=now(),promoted_at=null,note=nullif(trim(coalesce(p_note,'')),'') where id=v_existing.id returning * into v_row;
  else
    insert into public.competition_waitlist(competition_id,user_id,member_no,nickname,email,note,position)
    values(p_competition_id,v_user,v_profile.member_no,v_profile.nickname,v_email,nullif(trim(coalesce(p_note,'')),''),v_position)
    returning * into v_row;
  end if;
  return jsonb_build_object('success',true,'already',false,'waitlist_id',v_row.id,'position',v_row.position,'status',v_row.status);
end;
$function$;

-- record_growth_activity: membership_growth
CREATE OR REPLACE FUNCTION public.record_growth_activity()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); d date:=current_date; streak integer:=0; days integer:=0; cur date; new_achievements integer:=0;
begin
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;
 if uid is null then raise exception '請先登入'; end if;
 insert into public.growth_activity_days(user_id,activity_date,source) values(uid,d,'visit') on conflict do nothing;
 select count(*) into days from public.growth_activity_days where user_id=uid and activity_date >= date_trunc('month',current_date)::date;
 cur:=d; while exists(select 1 from public.growth_activity_days where user_id=uid and activity_date=cur) loop streak:=streak+1; cur:=cur-1; end loop;
 new_achievements:=public.check_growth_achievements(uid);
 return jsonb_build_object('active_days',days,'login_streak',streak,'new_achievements',new_achievements);
end; $function$;

-- redeem_growth_reward: membership_growth
CREATE OR REPLACE FUNCTION public.redeem_growth_reward(p_reward_id uuid)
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
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;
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

-- use_growth_coupon: membership_growth
CREATE OR REPLACE FUNCTION public.use_growth_coupon(p_coupon_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_coupon public.coupons%rowtype;
begin
  IF private.maintenance_scope_is_active('membership_growth') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'membership_growth';
  END IF;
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

COMMIT;
