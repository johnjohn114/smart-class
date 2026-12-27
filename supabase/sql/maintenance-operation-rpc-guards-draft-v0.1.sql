-- Maintenance operation RPC guards draft v0.1
-- DEVELOPMENT DRAFT ONLY. DO NOT RUN AGAINST PRODUCTION.
-- Apply only after maintenance-private-schema-rpc-draft-v0.1.sql in an isolated
-- validation database. No ACLs are changed; CREATE OR REPLACE preserves existing grants.
-- Admin-only management RPCs are intentionally not rewritten here.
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
  FOREACH target IN ARRAY ARRAY['public.checkin_competition(uuid, text)'::regprocedure, 'public.join_competition_waitlist(uuid, text)'::regprocedure, 'public.complete_growth_task(text)'::regprocedure, 'public.record_growth_activity()'::regprocedure, 'public.redeem_growth_reward(uuid)'::regprocedure, 'public.use_growth_coupon(uuid)'::regprocedure, 'public.create_cash_order(uuid, integer, text)'::regprocedure, 'public.close_my_support_ticket(uuid)'::regprocedure, 'public.increment_download_count(uuid)'::regprocedure] LOOP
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
CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF private.maintenance_scope_is_active('downloads_app') THEN
    RAISE EXCEPTION USING
      ERRCODE = 'P0001',
      MESSAGE = 'MAINTENANCE_ACTIVE',
      DETAIL = 'downloads_app';
  END IF;
  UPDATE public.download_files
  SET
    download_count = COALESCE(download_count, 0) + 1,
    updated_at = now()
  WHERE id = p_file_id
    AND published = true;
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
