-- Candidate-only concurrency hardening for competition registration.
-- Do not apply to production until the isolated integration tests pass and
-- the production migration baseline is explicitly reconciled.
BEGIN;

-- Serialize all capacity-affecting registration writes per competition.
-- Cancellation/rejection intentionally do not take this row lock:
-- UPDATE already owns the registration row, and promotion locks competition
-- then registration. A concurrent capacity check can conservatively reject
-- a newly freed seat, but cannot overbook it.
CREATE OR REPLACE FUNCTION public.check_competition_registration_rules()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  c public.competitions%rowtype;
  active_count integer;
  next_status text;
BEGIN
  -- Existing registration edits and admin review must remain possible after
  -- the public registration deadline. They do not consume a new seat.
  IF TG_OP = 'UPDATE' THEN
    -- A registration cannot be moved to another competition or reassigned.
    IF NEW.competition_id IS DISTINCT FROM OLD.competition_id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION '不可變更報名所屬活動或會員';
    END IF;

    IF NEW.status = OLD.status THEN
      RETURN NEW;
    END IF;

    IF NEW.status = 'cancelled' THEN
      -- Do not lock the competition row here: UPDATE already holds the
      -- registration row, while promotion locks competition then registration.
      -- Keeping cancellation lock-free avoids a row/competition deadlock.
      -- A concurrent seat check may conservatively see the old active row,
      -- but cannot overbook capacity.
      RETURN NEW;
    END IF;

    IF NEW.status IN ('approved', 'rejected') THEN
      IF OLD.status <> 'pending' THEN
        RAISE EXCEPTION '只有待審核報名可以變更審核結果';
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.profiles
         WHERE id = auth.uid()
           AND role = 'admin'
      ) THEN
        RAISE EXCEPTION '只有管理員可以審核報名';
      END IF;
      -- Review transitions do not acquire the competition lock because
      -- the registration row is already locked by UPDATE. This avoids
      -- inversion with promotion (competition first, registration second).
      RETURN NEW;
    END IF;

    IF NEW.status = 'active' AND OLD.status IN ('cancelled', 'rejected')
       AND current_setting('app.registration_reactivation_authorized', true) IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION '請使用安全的重新報名流程';
    END IF;

    IF NEW.status <> 'active' THEN
      RAISE EXCEPTION '不允許的報名狀態變更';
    END IF;
  ELSIF TG_OP = 'INSERT' AND NEW.status IN ('cancelled', 'rejected') THEN
    RAISE EXCEPTION '新報名不可使用取消或拒絕狀態';
  END IF;

  -- Only a new registration or a reactivation takes a seat. Serialize these
  -- operations on the competition row before checking deadline/capacity.
  SELECT *
    INTO c
    FROM public.competitions
   WHERE id = NEW.competition_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到活動／比賽';
  END IF;

  IF c.registration_deadline IS NOT NULL
     AND now() > c.registration_deadline THEN
    RAISE EXCEPTION '報名已截止';
  END IF;

  IF c.registration_capacity IS NOT NULL
     AND c.registration_capacity > 0 THEN
    SELECT count(*)::integer
      INTO active_count
      FROM public.competition_registrations
     WHERE competition_id = NEW.competition_id
       AND user_id <> NEW.user_id
       AND status IN ('active', 'pending', 'approved');

    IF active_count >= c.registration_capacity THEN
      RAISE EXCEPTION '報名名額已滿';
    END IF;
  END IF;

  next_status := CASE
    WHEN c.registration_approval THEN 'pending'
    ELSE 'approved'
  END;

  NEW.status := next_status;
  RETURN NEW;
END;
$function$;

-- Reactivate only after taking the competition mutex. A direct REST PATCH
-- locks the registration row before its trigger and would invert promotion's
-- competition->registration lock order.
CREATE OR REPLACE FUNCTION public.reactivate_competition_registration(
  p_competition_id uuid,
  p_nickname text,
  p_note text DEFAULT NULL::text,
  p_custom_fields jsonb DEFAULT '{}'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_comp public.competitions%rowtype;
  v_profile public.profiles%rowtype;
  v_reg public.competition_registrations%rowtype;
  v_email text;
  v_custom_fields jsonb := coalesce(p_custom_fields, '{}'::jsonb);
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION '請先登入會員帳號'; END IF;
  IF nullif(btrim(p_nickname), '') IS NULL THEN RAISE EXCEPTION '請輸入暱稱'; END IF;
  IF jsonb_typeof(v_custom_fields) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION '報名自訂欄位格式錯誤';
  END IF;

  SELECT * INTO v_comp
    FROM public.competitions
   WHERE id = p_competition_id AND published = true
   FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到已公布的活動'; END IF;
  IF v_comp.registration_deadline IS NOT NULL AND now() > v_comp.registration_deadline THEN
    RAISE EXCEPTION '報名已截止';
  END IF;

  SELECT * INTO v_profile FROM public.profiles WHERE id = v_user;
  IF NOT FOUND THEN RAISE EXCEPTION '找不到會員資料'; END IF;
  SELECT email INTO v_email FROM auth.users WHERE id = v_user;

  SELECT * INTO v_reg
    FROM public.competition_registrations
   WHERE competition_id = p_competition_id AND user_id = v_user
   FOR UPDATE;
  IF NOT FOUND OR v_reg.status NOT IN ('cancelled', 'rejected') THEN
    RAISE EXCEPTION '找不到可重新啟用的報名紀錄';
  END IF;

  IF v_comp.registration_capacity IS NOT NULL AND v_comp.registration_capacity > 0
     AND (SELECT count(*) FROM public.competition_registrations
          WHERE competition_id = p_competition_id
            AND user_id <> v_user
            AND status IN ('active', 'pending', 'approved')) >= v_comp.registration_capacity THEN
    RAISE EXCEPTION '報名名額已滿';
  END IF;

  PERFORM set_config('app.registration_reactivation_authorized', 'true', true);
  UPDATE public.competition_registrations
     SET member_no = v_profile.member_no,
         nickname = btrim(p_nickname),
         email = v_email,
         note = nullif(btrim(coalesce(p_note, '')), ''),
         custom_fields = v_custom_fields,
         status = 'active',
         cancelled_at = NULL
   WHERE id = v_reg.id
   RETURNING * INTO v_reg;
  PERFORM set_config('app.registration_reactivation_authorized', 'false', true);

  -- This is an UPDATE, so the existing AFTER INSERT growth reward trigger
  -- is not fired and cannot issue duplicate registration points.
  RETURN jsonb_build_object('success', true, 'registration_id', v_reg.id, 'status', v_reg.status);
END;
$function$;

REVOKE ALL ON FUNCTION public.reactivate_competition_registration(uuid, text, text, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reactivate_competition_registration(uuid, text, text, jsonb) FROM anon;
GRANT EXECUTE ON FUNCTION public.reactivate_competition_registration(uuid, text, text, jsonb) TO authenticated;

-- The competition row is the common mutex for registration and waitlist
-- joins. This also serializes MAX(position)+1 allocation and reactivation.
CREATE OR REPLACE FUNCTION public.join_competition_waitlist(
  p_competition_id uuid,
  p_note text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_comp public.competitions%rowtype;
  v_profile public.profiles%rowtype;
  v_email text;
  v_existing public.competition_waitlist%rowtype;
  v_registered integer;
  v_position integer;
  v_row public.competition_waitlist%rowtype;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION '請先登入會員帳號';
  END IF;

  SELECT *
    INTO v_comp
    FROM public.competitions
   WHERE id = p_competition_id
     AND published = true
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到已公布的活動';
  END IF;

  IF NOT coalesce(v_comp.waitlist_enabled, true) THEN
    RAISE EXCEPTION '此活動未開放候補';
  END IF;

  IF v_comp.registration_deadline IS NOT NULL
     AND now() > v_comp.registration_deadline THEN
    RAISE EXCEPTION '報名已截止';
  END IF;

  IF v_comp.registration_capacity IS NULL
     OR v_comp.registration_capacity <= 0 THEN
    RAISE EXCEPTION '此活動沒有設定有限名額，不需要候補';
  END IF;

  IF EXISTS (
    SELECT 1
      FROM public.competition_registrations r
     WHERE r.competition_id = p_competition_id
       AND r.user_id = v_user
       AND r.status IN ('active', 'approved', 'pending')
  ) THEN
    RAISE EXCEPTION '你已經有這場活動的報名紀錄';
  END IF;

  SELECT *
    INTO v_existing
    FROM public.competition_waitlist
   WHERE competition_id = p_competition_id
     AND user_id = v_user;

  IF FOUND AND v_existing.status = 'waiting' THEN
    RETURN jsonb_build_object(
      'success', true,
      'already', true,
      'waitlist_id', v_existing.id,
      'position', v_existing.position,
      'status', v_existing.status
    );
  END IF;

  SELECT count(*)::integer
    INTO v_registered
    FROM public.competition_registrations
   WHERE competition_id = p_competition_id
     AND status IN ('active', 'approved', 'pending');

  IF v_registered < v_comp.registration_capacity THEN
    RAISE EXCEPTION '目前仍有名額，可以直接報名';
  END IF;

  SELECT *
    INTO v_profile
    FROM public.profiles
   WHERE id = v_user;

  IF nullif(btrim(v_profile.nickname), '') IS NULL THEN
    RAISE EXCEPTION '請先設定會員暱稱，再加入候補';
  END IF;

  SELECT email
    INTO v_email
    FROM auth.users
   WHERE id = v_user;

  SELECT coalesce(max(position), 0) + 1
    INTO v_position
    FROM public.competition_waitlist
   WHERE competition_id = p_competition_id;

  IF v_existing.id IS NOT NULL THEN
    UPDATE public.competition_waitlist
       SET status = 'waiting',
           position = v_position,
           created_at = now(),
           promoted_at = NULL,
           note = nullif(trim(coalesce(p_note, '')), '')
     WHERE id = v_existing.id
     RETURNING * INTO v_row;
  ELSE
    INSERT INTO public.competition_waitlist(
      competition_id, user_id, member_no, nickname, email, note, position
    )
    VALUES (
      p_competition_id, v_user, v_profile.member_no, v_profile.nickname,
      v_email, nullif(trim(coalesce(p_note, '')), ''), v_position
    )
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'already', false,
    'waitlist_id', v_row.id,
    'position', v_row.position,
    'status', v_row.status
  );
END;
$function$;

-- Allow a member to leave their own waiting list without admin access.
-- Use the same competition mutex as joins and promotions.
CREATE OR REPLACE FUNCTION public.leave_competition_waitlist(
  p_competition_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_wait public.competition_waitlist%rowtype;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION '請先登入會員帳號';
  END IF;

  PERFORM 1
    FROM public.competitions
   WHERE id = p_competition_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到活動';
  END IF;

  UPDATE public.competition_waitlist
     SET status = 'cancelled'
   WHERE competition_id = p_competition_id
     AND user_id = v_user
     AND status = 'waiting'
   RETURNING * INTO v_wait;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', true, 'already', true);
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'already', false,
    'waitlist_id', v_wait.id,
    'status', v_wait.status
  );
END;
$function$;

-- This is a new SECURITY DEFINER RPC; expose it only to signed-in members.
REVOKE ALL ON FUNCTION public.leave_competition_waitlist(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.leave_competition_waitlist(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.leave_competition_waitlist(uuid) TO authenticated;

-- SECURITY DEFINER waitlist RPCs must never be callable by anonymous users.
REVOKE ALL ON FUNCTION public.join_competition_waitlist(uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.join_competition_waitlist(uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.join_competition_waitlist(uuid, text) TO authenticated;

-- Always acquire locks in the same order: competition, then waitlist row.
-- This avoids the old waitlist->competition order and serializes promotions
-- against direct registrations, waitlist joins, and cancellations.
CREATE OR REPLACE FUNCTION public.admin_promote_competition_waitlist(
  p_waitlist_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_admin uuid := auth.uid();
  v_wait public.competition_waitlist%rowtype;
  v_comp public.competitions%rowtype;
  v_count integer;
  v_reg public.competition_registrations%rowtype;
  v_profile public.profiles%rowtype;
  v_nickname text;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
     WHERE id = v_admin AND role = 'admin'
  ) THEN
    RAISE EXCEPTION '只有管理員可以遞補候補會員';
  END IF;

  -- Read the competition id without taking the waitlist lock first.
  SELECT *
    INTO v_wait
    FROM public.competition_waitlist
   WHERE id = p_waitlist_id
     AND status = 'waiting';

  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到等待中的候補';
  END IF;

  SELECT *
    INTO v_comp
    FROM public.competitions
   WHERE id = v_wait.competition_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '找不到活動';
  END IF;

  -- Re-check after acquiring the competition mutex. Another admin may have
  -- promoted/cancelled this row while this transaction waited.
  SELECT *
    INTO v_wait
    FROM public.competition_waitlist
   WHERE id = p_waitlist_id
     AND competition_id = v_comp.id
     AND status = 'waiting'
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION '候補狀態已變更，請重新整理';
  END IF;

  IF v_comp.registration_capacity IS NULL
     OR v_comp.registration_capacity <= 0 THEN
    RAISE EXCEPTION '此活動沒有設定有限名額，不能遞補候補';
  END IF;

  -- A member can register directly after joining the waitlist if a seat opens.
  -- Never create a second registration when an old waitlist entry is promoted.
  IF EXISTS (
    SELECT 1
      FROM public.competition_registrations
     WHERE competition_id = v_comp.id
       AND user_id = v_wait.user_id
       AND status IN ('active', 'approved', 'pending')
  ) THEN
    RAISE EXCEPTION '此會員已有有效報名紀錄';
  END IF;

  SELECT count(*)::integer
    INTO v_count
    FROM public.competition_registrations
   WHERE competition_id = v_comp.id
     AND status IN ('active', 'approved', 'pending');

  IF v_count >= v_comp.registration_capacity THEN
    RAISE EXCEPTION '目前仍沒有空缺名額';
  END IF;

  -- Older waitlist rows may have a NULL nickname even though the
  -- registration table requires one. Fall back to the current profile.
  SELECT *
    INTO v_profile
    FROM public.profiles
   WHERE id = v_wait.user_id;

  v_nickname := coalesce(
    nullif(btrim(v_wait.nickname), ''),
    nullif(btrim(v_profile.nickname), '')
  );

  IF v_nickname IS NULL THEN
    RAISE EXCEPTION '候補會員尚未設定暱稱，請先更新會員資料再遞補';
  END IF;

  -- Reuse a cancelled/rejected registration row when this member previously
  -- registered. The production table has UNIQUE (competition_id, user_id),
  -- so inserting a second row would fail even though the old row is inactive.
  SELECT *
    INTO v_reg
    FROM public.competition_registrations
   WHERE competition_id = v_comp.id
     AND user_id = v_wait.user_id;

  IF FOUND THEN
    IF v_reg.status NOT IN ('cancelled', 'rejected') THEN
      RAISE EXCEPTION '此會員已有有效報名紀錄';
    END IF;

    PERFORM set_config('app.registration_reactivation_authorized', 'true', true);
    UPDATE public.competition_registrations
       SET member_no = coalesce(v_wait.member_no, v_profile.member_no),
           nickname = v_nickname,
           email = coalesce(v_wait.email, (SELECT email FROM auth.users WHERE id=v_wait.user_id)),
           note = v_wait.note,
           custom_fields = '{}'::jsonb,
           status = 'active',
           cancelled_at = NULL
     WHERE id = v_reg.id
     RETURNING * INTO v_reg;
    PERFORM set_config('app.registration_reactivation_authorized', 'false', true);
  ELSE
    INSERT INTO public.competition_registrations(
      competition_id, user_id, member_no, nickname, email, note, status,
      custom_fields
    )
    VALUES (
      v_comp.id, v_wait.user_id, coalesce(v_wait.member_no, v_profile.member_no), v_nickname,
      coalesce(v_wait.email, (SELECT email FROM auth.users WHERE id=v_wait.user_id)), v_wait.note,
      CASE WHEN coalesce(v_comp.registration_approval, false)
           THEN 'pending' ELSE 'active' END,
      '{}'::jsonb
    )
    RETURNING * INTO v_reg;
  END IF;

  UPDATE public.competition_waitlist
     SET status = 'promoted',
         promoted_at = now()
   WHERE id = v_wait.id;

  -- The registration trigger may normalize 'active' to 'approved'.
  RETURN jsonb_build_object(
    'success', true,
    'registration_id', v_reg.id,
    'user_id', v_wait.user_id,
    'status', v_reg.status
  );
EXCEPTION
  WHEN unique_violation THEN
    RAISE EXCEPTION '此會員已經有報名紀錄';
END;
$function$;

-- The promotion function must exist before its execution privileges are set.
REVOKE ALL ON FUNCTION public.admin_promote_competition_waitlist(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_promote_competition_waitlist(uuid) FROM anon;
GRANT EXECUTE ON FUNCTION public.admin_promote_competition_waitlist(uuid) TO authenticated;

COMMIT;
