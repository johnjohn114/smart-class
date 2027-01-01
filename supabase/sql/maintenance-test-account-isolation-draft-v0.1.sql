-- Draft extension for the confirmed, pre-existing visitor test account.
-- Apply only after maintenance-private-schema-rpc-draft-v0.1.sql.
-- This file is a branch-side proposal; it is not a Production migration.
BEGIN;

DO $preflight$
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Apply this draft as the trusted postgres role';
  END IF;
  IF pg_catalog.to_regclass('private.maintenance_scopes') IS NULL
     OR pg_catalog.to_regprocedure('private.maintenance_scope_is_active(text)') IS NULL THEN
    RAISE EXCEPTION 'Apply maintenance-private-schema-rpc-draft-v0.1.sql first';
  END IF;
  IF pg_catalog.to_regclass('public.visitor_accounts') IS NULL
     OR pg_catalog.to_regclass('public.profiles') IS NULL THEN
    RAISE EXCEPTION 'Required visitor account tables are missing';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='visitor_accounts'
       AND column_name='active'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='visitor_accounts'
       AND column_name='is_active'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema='public' AND table_name='profiles'
       AND column_name='role'
  ) THEN
    RAISE EXCEPTION 'Visitor account schema does not match the reviewed contract';
  END IF;
END
$preflight$;

CREATE TABLE private.maintenance_test_account_designation (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton IS TRUE),
  user_id uuid NOT NULL UNIQUE,
  designated_by uuid NOT NULL,
  designated_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE TABLE private.maintenance_test_account_audit (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  actor_id uuid NOT NULL,
  previous_user_id uuid,
  new_user_id uuid,
  action text NOT NULL CHECK (action IN ('designate','replace','revoke')),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE TABLE private.maintenance_test_competitions (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  title text NOT NULL CHECK (pg_catalog.char_length(title) BETWEEN 1 AND 200),
  is_open boolean NOT NULL DEFAULT true,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);

CREATE TABLE private.maintenance_test_registrations (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES private.maintenance_test_competitions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'registered' CHECK (status = 'registered'),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  UNIQUE (competition_id,user_id)
);

CREATE TABLE private.maintenance_test_waitlist (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES private.maintenance_test_competitions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  position integer NOT NULL CHECK (position > 0),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  UNIQUE (competition_id,user_id),
  UNIQUE (competition_id,position)
);

CREATE TABLE private.maintenance_test_attendance (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES private.maintenance_test_competitions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  checked_in_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  UNIQUE (competition_id,user_id)
);

ALTER TABLE private.maintenance_test_account_designation ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.maintenance_test_account_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.maintenance_test_competitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.maintenance_test_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.maintenance_test_waitlist ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.maintenance_test_attendance ENABLE ROW LEVEL SECURITY;

REVOKE ALL PRIVILEGES ON TABLE
  private.maintenance_test_account_designation,
  private.maintenance_test_account_audit,
  private.maintenance_test_competitions,
  private.maintenance_test_registrations,
  private.maintenance_test_waitlist,
  private.maintenance_test_attendance
FROM PUBLIC, anon, authenticated;

CREATE INDEX maintenance_test_registrations_user_idx
  ON private.maintenance_test_registrations(user_id,competition_id);
CREATE INDEX maintenance_test_waitlist_user_idx
  ON private.maintenance_test_waitlist(user_id,competition_id);
CREATE INDEX maintenance_test_attendance_user_idx
  ON private.maintenance_test_attendance(user_id,competition_id);

-- Nickname is used only as a one-time confirmation guard when an administrator
-- designates the already-confirmed account. Runtime authorization is by UUID
-- plus the database-controlled designation row and live visitor status.
CREATE FUNCTION private.maintenance_test_is_designated_account(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM private.maintenance_test_account_designation d
      JOIN public.visitor_accounts va ON va.id=d.user_id
      JOIN public.profiles p ON p.id=d.user_id
     WHERE d.singleton IS TRUE
       AND d.user_id=p_user_id
       AND p.role='visitor'
       AND va.active IS TRUE
       AND va.is_active IS TRUE
  );
$$;

CREATE FUNCTION private.maintenance_test_assert_member()
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
BEGIN
  IF v_actor IS NULL OR NOT private.maintenance_test_is_designated_account(v_actor) THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='TEST_ACCOUNT_ONLY';
  END IF;
  IF NOT private.maintenance_scope_is_active('events_competitions') THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_FLOW_REQUIRES_EVENT_MAINTENANCE';
  END IF;
  RETURN v_actor;
END;
$$;

CREATE FUNCTION private.maintenance_test_access_internal()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_admin boolean := false;
  v_test_account boolean := false;
  v_maintenance_active boolean := private.maintenance_scope_is_active('events_competitions');
BEGIN
  IF v_actor IS NOT NULL THEN
    v_admin := public.is_admin();
    v_test_account := private.maintenance_test_is_designated_account(v_actor);
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'ok',true,
    'data',pg_catalog.jsonb_build_object(
      'allowed',v_admin OR (v_test_account AND v_maintenance_active),
      'role',CASE WHEN v_admin THEN 'admin'
                  WHEN v_test_account THEN 'test_account'
                  ELSE 'none' END,
      'test_mode_active',v_maintenance_active
    )
  );
END;
$$;

CREATE FUNCTION private.maintenance_test_account_set_internal(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_previous uuid;
  v_matching_test_accounts integer;
BEGIN
  IF v_actor IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='FORBIDDEN';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='VALIDATION_ERROR';
  END IF;

  SELECT pg_catalog.count(*) INTO v_matching_test_accounts
    FROM public.visitor_accounts va
    JOIN public.profiles p ON p.id=va.id
   WHERE pg_catalog.lower(pg_catalog.btrim(p.nickname))='test'
     AND p.role='visitor'
     AND va.active IS TRUE
     AND va.is_active IS TRUE;

  IF v_matching_test_accounts <> 1 OR NOT EXISTS (
    SELECT 1
      FROM public.visitor_accounts va
      JOIN public.profiles p ON p.id=va.id
     WHERE va.id=p_user_id
       AND pg_catalog.lower(pg_catalog.btrim(p.nickname))='test'
       AND p.role='visitor'
       AND va.active IS TRUE
       AND va.is_active IS TRUE
  ) THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='CONFIRMED_TEST_ACCOUNT_NOT_FOUND';
  END IF;

  SELECT user_id INTO v_previous
    FROM private.maintenance_test_account_designation
   WHERE singleton IS TRUE
   FOR UPDATE;

  INSERT INTO private.maintenance_test_account_designation(singleton,user_id,designated_by)
  VALUES(true,p_user_id,v_actor)
  ON CONFLICT (singleton) DO UPDATE
    SET user_id=EXCLUDED.user_id,
        designated_by=EXCLUDED.designated_by,
        designated_at=pg_catalog.now();

  INSERT INTO private.maintenance_test_account_audit(actor_id,previous_user_id,new_user_id,action)
  VALUES(v_actor,v_previous,p_user_id,
    CASE WHEN v_previous IS NULL THEN 'designate'
         WHEN v_previous=p_user_id THEN 'designate'
         ELSE 'replace' END);

  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('designated',true));
END;
$$;

CREATE FUNCTION private.maintenance_test_account_revoke_internal()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_previous uuid;
BEGIN
  IF v_actor IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='FORBIDDEN';
  END IF;
  DELETE FROM private.maintenance_test_account_designation
   WHERE singleton IS TRUE
   RETURNING user_id INTO v_previous;
  IF v_previous IS NOT NULL THEN
    INSERT INTO private.maintenance_test_account_audit(actor_id,previous_user_id,new_user_id,action)
    VALUES(v_actor,v_previous,NULL,'revoke');
  END IF;
  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('revoked',v_previous IS NOT NULL));
END;
$$;

CREATE FUNCTION private.maintenance_test_account_designate_confirmed_internal()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_user_id uuid;
  v_matches integer;
BEGIN
  IF v_actor IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='FORBIDDEN';
  END IF;

  SELECT pg_catalog.count(*) INTO v_matches
    FROM public.visitor_accounts va
    JOIN public.profiles p ON p.id=va.id
   WHERE pg_catalog.lower(pg_catalog.btrim(p.nickname))='test'
     AND p.role='visitor'
     AND va.active IS TRUE
     AND va.is_active IS TRUE;

  IF v_matches <> 1 THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='CONFIRMED_TEST_ACCOUNT_NOT_UNIQUE';
  END IF;

  SELECT va.id INTO v_user_id
    FROM public.visitor_accounts va
    JOIN public.profiles p ON p.id=va.id
   WHERE pg_catalog.lower(pg_catalog.btrim(p.nickname))='test'
     AND p.role='visitor'
     AND va.active IS TRUE
     AND va.is_active IS TRUE;

  RETURN private.maintenance_test_account_set_internal(v_user_id);
END;
$$;

CREATE FUNCTION private.maintenance_test_competition_create_internal(p_title text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_id uuid;
  v_title text := pg_catalog.btrim(p_title);
BEGIN
  IF v_actor IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='FORBIDDEN';
  END IF;
  IF v_title IS NULL OR v_title='' OR pg_catalog.char_length(v_title)>200 THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='VALIDATION_ERROR';
  END IF;
  INSERT INTO private.maintenance_test_competitions(title,created_by)
  VALUES(v_title,v_actor)
  RETURNING id INTO v_id;
  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('competition_id',v_id));
END;
$$;

CREATE FUNCTION private.maintenance_test_competitions_list_internal()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_competitions jsonb;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='FORBIDDEN';
  END IF;

  IF NOT public.is_admin()
     AND NOT (
       private.maintenance_test_is_designated_account(v_actor)
       AND private.maintenance_scope_is_active('events_competitions')
     ) THEN
    RAISE EXCEPTION USING ERRCODE='42501', MESSAGE='TEST_ACCOUNT_ONLY';
  END IF;

  SELECT COALESCE(
    pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object(
        'competition_id', c.id,
        'title', c.title,
        'is_open', c.is_open,
        'created_at', c.created_at
      )
      ORDER BY c.created_at DESC, c.id
    ),
    '[]'::jsonb
  )
  INTO v_competitions
  FROM private.maintenance_test_competitions c;

  RETURN pg_catalog.jsonb_build_object(
    'ok', true,
    'data', pg_catalog.jsonb_build_object('competitions', v_competitions)
  );
END;
$function$;

CREATE FUNCTION private.maintenance_test_register_internal(p_competition_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := private.maintenance_test_assert_member();
  v_id uuid;
BEGIN
  IF p_competition_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='VALIDATION_ERROR';
  END IF;
  PERFORM 1 FROM private.maintenance_test_competitions
   WHERE id=p_competition_id AND is_open IS TRUE
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='TEST_COMPETITION_NOT_FOUND_OR_CLOSED';
  END IF;
  INSERT INTO private.maintenance_test_registrations(competition_id,user_id)
  VALUES(p_competition_id,v_actor)
  RETURNING id INTO v_id;
  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('registration_id',v_id));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_ALREADY_REGISTERED';
END;
$$;

CREATE FUNCTION private.maintenance_test_join_waitlist_internal(p_competition_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := private.maintenance_test_assert_member();
  v_position integer;
BEGIN
  IF p_competition_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='VALIDATION_ERROR';
  END IF;
  PERFORM 1 FROM private.maintenance_test_competitions
   WHERE id=p_competition_id AND is_open IS TRUE
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE='P0002', MESSAGE='TEST_COMPETITION_NOT_FOUND_OR_CLOSED';
  END IF;
  IF EXISTS (
    SELECT 1 FROM private.maintenance_test_registrations
     WHERE competition_id=p_competition_id AND user_id=v_actor
  ) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_ALREADY_REGISTERED';
  END IF;
  SELECT COALESCE(pg_catalog.max(position),0)+1 INTO v_position
    FROM private.maintenance_test_waitlist
   WHERE competition_id=p_competition_id;
  INSERT INTO private.maintenance_test_waitlist(competition_id,user_id,position)
  VALUES(p_competition_id,v_actor,v_position);
  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('position',v_position));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_ALREADY_WAITLISTED';
END;
$$;

CREATE FUNCTION private.maintenance_test_checkin_internal(p_competition_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor uuid := private.maintenance_test_assert_member();
  v_id uuid;
BEGIN
  IF p_competition_id IS NULL THEN
    RAISE EXCEPTION USING ERRCODE='22023', MESSAGE='VALIDATION_ERROR';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM private.maintenance_test_registrations
     WHERE competition_id=p_competition_id AND user_id=v_actor
  ) THEN
    RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_REGISTRATION_REQUIRED';
  END IF;
  INSERT INTO private.maintenance_test_attendance(competition_id,user_id)
  VALUES(p_competition_id,v_actor)
  RETURNING id INTO v_id;
  RETURN pg_catalog.jsonb_build_object('ok',true,'data',pg_catalog.jsonb_build_object('attendance_id',v_id));
EXCEPTION WHEN unique_violation THEN
  RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE='TEST_ALREADY_CHECKED_IN';
END;
$$;

-- Public RPC wrappers are invoker-rights. Private implementations validate
-- auth.uid(), the database-owned allowlist, current visitor flags, and admin role.
CREATE FUNCTION public.maintenance_test_access()
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_access_internal(); $$;

CREATE FUNCTION public.maintenance_test_account_set(p_user_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_account_set_internal(p_user_id); $$;

CREATE FUNCTION public.maintenance_test_account_designate_confirmed()
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_account_designate_confirmed_internal(); $$;

CREATE FUNCTION public.maintenance_test_account_revoke()
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_account_revoke_internal(); $$;

CREATE FUNCTION public.maintenance_test_competition_create(p_title text)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_competition_create_internal(p_title); $$;

CREATE FUNCTION public.maintenance_test_competitions_list()
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_competitions_list_internal(); $$;

CREATE FUNCTION public.maintenance_test_register(p_competition_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_register_internal(p_competition_id); $$;

CREATE FUNCTION public.maintenance_test_join_waitlist(p_competition_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_join_waitlist_internal(p_competition_id); $$;

CREATE FUNCTION public.maintenance_test_checkin(p_competition_id uuid)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$ SELECT private.maintenance_test_checkin_internal(p_competition_id); $$;

REVOKE ALL ON FUNCTION private.maintenance_test_is_designated_account(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_assert_member() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_access_internal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_account_set_internal(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_account_designate_confirmed_internal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_account_revoke_internal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_competition_create_internal(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_competitions_list_internal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_register_internal(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_join_waitlist_internal(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.maintenance_test_checkin_internal(uuid) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.maintenance_test_access() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_account_set(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_account_designate_confirmed() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_account_revoke() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_competition_create(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_competitions_list() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_register(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_join_waitlist(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.maintenance_test_checkin(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION private.maintenance_test_access_internal() TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_account_set_internal(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_account_designate_confirmed_internal() TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_account_revoke_internal() TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_competition_create_internal(text) TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_competitions_list_internal() TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_register_internal(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_join_waitlist_internal(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION private.maintenance_test_checkin_internal(uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.maintenance_test_access() TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_account_set(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_account_designate_confirmed() TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_account_revoke() TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_competition_create(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_competitions_list() TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_register(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_join_waitlist(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.maintenance_test_checkin(uuid) TO authenticated;

COMMENT ON TABLE private.maintenance_test_account_designation IS
  'Single database-controlled allowlist entry for the confirmed existing test visitor account. Never identify the account by mutable nickname at runtime.';
COMMENT ON TABLE private.maintenance_test_competitions IS
  'Isolated maintenance test competitions; never references or mutates production competitions.';
COMMENT ON TABLE private.maintenance_test_registrations IS
  'Isolated test registrations. Test-only RPCs write here, never to public.competition_registrations.';
COMMENT ON TABLE private.maintenance_test_waitlist IS
  'Isolated test waitlist. Test-only RPCs write here, never to public.competition_waitlist.';
COMMENT ON TABLE private.maintenance_test_attendance IS
  'Isolated test attendance. Test-only RPCs write here, never to public.competition_attendance.';

COMMIT;
