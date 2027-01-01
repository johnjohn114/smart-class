\set ON_ERROR_STOP on

-- Isolated PostgreSQL-only harness. This is NOT a Supabase JWT/PostgREST test.
-- The auth.uid() and public.is_admin() functions below are test stubs only.
-- PostgreSQL roles are cluster-wide; earlier CI databases may have created them.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'authenticator') THEN
    CREATE ROLE authenticator NOINHERIT LOGIN PASSWORD 'authenticator';
  END IF;
END
$roles$;
GRANT anon, authenticated TO authenticator;

CREATE SCHEMA auth;
CREATE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(COALESCE(
    NULLIF(current_setting('request.jwt.claims', true), '')::jsonb->>'sub',
    NULLIF(current_setting('request.jwt.claim.sub', true), '')
  ), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;

CREATE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
  SELECT COALESCE(
    COALESCE(
      NULLIF(current_setting('request.jwt.claims', true), '')::jsonb->>'sub',
      NULLIF(current_setting('request.jwt.claim.sub', true), '')
    ) = '00000000-0000-4000-8000-000000000001',
    false
  )
$$;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

-- Recreate the existing production leaderboard helper in this isolated database.
-- The maintenance draft must preserve this function and its anon/authenticated EXECUTE grants.
CREATE TABLE public.profiles (id uuid PRIMARY KEY, nickname text);
CREATE TABLE public.competition_registrations (id uuid PRIMARY KEY);
CREATE TABLE public.competition_waitlist (id uuid PRIMARY KEY);
CREATE TABLE public.competition_attendance (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL,
  status text,
  points_awarded integer,
  completion_points_awarded integer
);
GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.competition_registrations,
  public.competition_waitlist,
  public.competition_attendance
TO authenticated;
CREATE SCHEMA private AUTHORIZATION postgres;
CREATE FUNCTION private.activity_public_leaderboard_rows()
RETURNS TABLE(nickname text, attended_count integer, activity_points integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $leaderboard$
  SELECT
    max(COALESCE(NULLIF(btrim(p.nickname), ''), '會員')) AS nickname,
    count(*) FILTER (
      WHERE a.status = ANY (ARRAY['checked_in'::text, 'late'::text])
    )::integer AS attended_count,
    (
      COALESCE(sum(a.points_awarded), 0::bigint)
      + COALESCE(sum(a.completion_points_awarded), 0::bigint)
    )::integer AS activity_points
  FROM public.competition_attendance AS a
  LEFT JOIN public.profiles AS p ON p.id = a.user_id
  GROUP BY a.user_id;
$leaderboard$;
GRANT EXECUTE ON FUNCTION private.activity_public_leaderboard_rows() TO anon, authenticated;

-- Apply the exact maintenance SQL draft under test in this ephemeral database.
\ir ../../sql/maintenance-private-schema-rpc-draft-v0.1.sql

DO $leaderboard_preservation$
BEGIN
  IF pg_catalog.to_regprocedure('private.activity_public_leaderboard_rows()') IS NULL THEN
    RAISE EXCEPTION 'FAIL: existing leaderboard helper was removed';
  END IF;
  IF NOT has_function_privilege('anon', 'private.activity_public_leaderboard_rows()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'private.activity_public_leaderboard_rows()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: existing leaderboard helper EXECUTE grants changed';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'private'
      AND p.proname = 'activity_public_leaderboard_rows'
      AND p.prosecdef = true
      AND p.provolatile = 's'
      AND p.proconfig @> ARRAY['search_path=""']
  ) THEN
    RAISE EXCEPTION 'FAIL: existing leaderboard helper security properties changed';
  END IF;
END
$leaderboard_preservation$;

 
-- Ownership, schema ACLs, and future-table defaults are security boundaries.
DO $ownership_acl$
DECLARE
  wrong_owner_count integer;
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'FAIL: isolated SQL harness must apply the draft as postgres';
  END IF;
  IF NOT has_schema_privilege('anon', 'private', 'USAGE')
     OR NOT has_schema_privilege('authenticated', 'private', 'USAGE')
     OR has_schema_privilege('anon', 'private', 'CREATE')
     OR has_schema_privilege('authenticated', 'private', 'CREATE') THEN
    RAISE EXCEPTION 'FAIL: private schema USAGE/CREATE grants do not match the intended boundary';
  END IF;

  SELECT count(*) INTO wrong_owner_count
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'private'
     AND c.relname LIKE 'maintenance_%'
     AND pg_catalog.pg_get_userbyid(c.relowner) <> 'postgres';
  IF wrong_owner_count <> 0 THEN
    RAISE EXCEPTION 'FAIL: maintenance private tables are not owned by postgres';
  END IF;

  SELECT count(*) INTO wrong_owner_count
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'private'
     AND p.proname LIKE 'maintenance_%_internal'
     AND p.prosecdef
     AND pg_catalog.pg_get_userbyid(p.proowner) <> 'postgres';
  IF wrong_owner_count <> 0 THEN
    RAISE EXCEPTION 'FAIL: SECURITY DEFINER maintenance helpers are not owned by postgres';
  END IF;
END
$ownership_acl$;

-- Probe a table created after the draft: future private tables must not inherit
-- client DML grants from the postgres role's current default privileges.
CREATE TABLE private.maintenance_default_acl_probe (id integer);
DO $future_table_acl$
BEGIN
  IF has_table_privilege('anon', 'private.maintenance_default_acl_probe', 'INSERT')
     OR has_table_privilege('anon', 'private.maintenance_default_acl_probe', 'UPDATE')
     OR has_table_privilege('anon', 'private.maintenance_default_acl_probe', 'DELETE')
     OR has_table_privilege('authenticated', 'private.maintenance_default_acl_probe', 'INSERT')
     OR has_table_privilege('authenticated', 'private.maintenance_default_acl_probe', 'UPDATE')
     OR has_table_privilege('authenticated', 'private.maintenance_default_acl_probe', 'DELETE') THEN
    RAISE EXCEPTION 'FAIL: a future private table inherits client DML privileges';
  END IF;
END
$future_table_acl$;
DROP TABLE private.maintenance_default_acl_probe;

CREATE FUNCTION private.maintenance_default_acl_function_probe()
RETURNS integer LANGUAGE sql AS $probe$ SELECT 1 $probe$;
DO $future_function_acl_default$
BEGIN
  IF NOT has_function_privilege('anon', 'private.maintenance_default_acl_function_probe()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'private.maintenance_default_acl_function_probe()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: expected PostgreSQL default PUBLIC EXECUTE was not present';
  END IF;
END
$future_function_acl_default$;
REVOKE ALL ON FUNCTION private.maintenance_default_acl_function_probe() FROM PUBLIC, anon, authenticated;
DO $future_function_acl_revoked$
BEGIN
  IF has_function_privilege('anon', 'private.maintenance_default_acl_function_probe()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'private.maintenance_default_acl_function_probe()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: explicit private function REVOKE did not remove client EXECUTE';
  END IF;
END
$future_function_acl_revoked$;
DROP FUNCTION private.maintenance_default_acl_function_probe();

-- PostgreSQL grants EXECUTE to PUBLIC on newly-created functions by default.
-- Every private function must therefore explicitly REVOKE EXECUTE after creation.

DO $anon_acl$
BEGIN
  IF has_function_privilege('anon', 'public.maintenance_event_create(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.maintenance_event_update(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.maintenance_event_action(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.maintenance_admin_list(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon has an administrative RPC EXECUTE privilege';
  END IF;
  IF NOT has_function_privilege('anon', 'public.maintenance_status_public(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon cannot execute the public status RPC';
  END IF;
END
$anon_acl$;

-- Client roles must not mutate private base tables directly, even when a caller
-- has the admin JWT. Administrative writes are only available through guarded RPCs.
DO $private_dml_acl$
DECLARE
  table_name text;
  table_names text[] := ARRAY[
    'maintenance_scopes',
    'maintenance_events',
    'maintenance_event_private_notes',
    'maintenance_event_scopes',
    'maintenance_audit_logs',
    'maintenance_idempotency'
  ];
BEGIN
  FOREACH table_name IN ARRAY table_names LOOP
    IF has_table_privilege('anon', format('private.%I', table_name), 'INSERT')
       OR has_table_privilege('anon', format('private.%I', table_name), 'UPDATE')
       OR has_table_privilege('anon', format('private.%I', table_name), 'DELETE')
       OR has_table_privilege('authenticated', format('private.%I', table_name), 'INSERT')
       OR has_table_privilege('authenticated', format('private.%I', table_name), 'UPDATE')
       OR has_table_privilege('authenticated', format('private.%I', table_name), 'DELETE') THEN
      RAISE EXCEPTION 'FAIL: client role has direct DML on private.%', table_name;
    END IF;
  END LOOP;
  IF NOT has_function_privilege('authenticated', 'private.maintenance_event_create_internal(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'private.maintenance_event_create_internal(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: private implementation EXECUTE grants are incorrect';
  END IF;
END
$private_dml_acl$;

-- Even a signed-in admin cannot bypass RPC validation by inserting a base row.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $direct_write_denied$
BEGIN
  BEGIN
    INSERT INTO private.maintenance_events
      (title,message,is_global,status,starts_at,ends_at)
    VALUES
      ('Direct write must fail','Bypass RPC validation',true,'scheduled',
       pg_catalog.now(),pg_catalog.now() + interval '1 hour');
    RAISE EXCEPTION 'FAIL: authenticated admin directly inserted a maintenance row';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$direct_write_denied$;
RESET ROLE;

-- Anonymous caller can read the public status function, but no maintenance is active yet.
SET ROLE anon;
SELECT set_config('request.jwt.claim.sub', '', false);
DO $$
DECLARE
  result jsonb;
BEGIN
  result := public.maintenance_status_public('{}'::jsonb);
  IF (result #>> '{data,is_maintenance}')::boolean IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'FAIL: initial public status should be inactive';
  END IF;
END
$$;
RESET ROLE;

-- Inactive event scope permits normal writes before a maintenance window.
SET ROLE authenticated;
INSERT INTO public.competition_registrations(id)
VALUES ('10000000-0000-4000-8000-000000000001');
INSERT INTO public.competition_waitlist(id)
VALUES ('10000000-0000-4000-8000-000000000002');
INSERT INTO public.competition_attendance(id,user_id)
VALUES ('10000000-0000-4000-8000-000000000003',
        '00000000-0000-4000-8000-000000000002');
RESET ROLE;

-- Create one active global event as the test admin. The same idempotency request
-- must return the original response and must not create a duplicate row.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $$
DECLARE
  request_payload jsonb;
  first_result jsonb;
  replay_result jsonb;
  conflict_seen boolean := false;
  too_long_rejected boolean := false;
BEGIN
  request_payload := jsonb_build_object(
    'title', '  CI isolated maintenance event  ', 
    'message', '  Public maintenance notice  ', 
    'internal_note', pg_catalog.repeat('丙', 5000), 
    'is_global', true,
    'scope_codes', '[]'::jsonb,
    'starts_at', pg_catalog.to_char((pg_catalog.now() - interval '5 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '1 hour') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'status', 'scheduled',
    'reason', '  isolated PostgreSQL integration test  ', 
    'idempotency_key', '00000000-0000-4000-8000-000000000011'
  );
  first_result := public.maintenance_event_create(request_payload);
  -- Equivalent semantic payload: trimmed text and UTC Z timestamps instead of +00:00.
  request_payload := pg_catalog.jsonb_set(request_payload, '{title}', pg_catalog.to_jsonb('CI isolated maintenance event'::text), false);
  request_payload := pg_catalog.jsonb_set(request_payload, '{message}', pg_catalog.to_jsonb('Public maintenance notice'::text), false);
  request_payload := pg_catalog.jsonb_set(request_payload, '{internal_note}', pg_catalog.to_jsonb(pg_catalog.repeat('丙', 5000)), false);
  request_payload := pg_catalog.jsonb_set(request_payload, '{reason}', pg_catalog.to_jsonb('isolated PostgreSQL integration test'::text), false);
  request_payload := pg_catalog.jsonb_set(request_payload, '{starts_at}',
    pg_catalog.to_jsonb(pg_catalog.to_char((pg_catalog.now() - interval '5 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || 'Z'), false);
  request_payload := pg_catalog.jsonb_set(request_payload, '{ends_at}',
    pg_catalog.to_jsonb(pg_catalog.to_char((pg_catalog.now() + interval '1 hour') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || 'Z'), false);
  replay_result := public.maintenance_event_create(request_payload);
  IF first_result IS DISTINCT FROM replay_result THEN
    RAISE EXCEPTION 'FAIL: idempotent replay did not return the original response';
  END IF;

  request_payload := pg_catalog.jsonb_set(
    request_payload, '{internal_note}', pg_catalog.to_jsonb(pg_catalog.repeat('丙', 5001)), false
  );
  request_payload := pg_catalog.jsonb_set(
    request_payload, '{idempotency_key}', pg_catalog.to_jsonb('00000000-0000-4000-8000-000000000013'::text), false
  );
  BEGIN
    PERFORM public.maintenance_event_create(request_payload);
  EXCEPTION WHEN SQLSTATE '22023' THEN
    too_long_rejected := true;
  END;
  IF NOT too_long_rejected THEN
    RAISE EXCEPTION 'FAIL: 5001-character internal_note was accepted';
  END IF;

  request_payload := pg_catalog.jsonb_set(
    request_payload, '{internal_note}', pg_catalog.to_jsonb(pg_catalog.repeat('丙', 5000)), false
  );
  request_payload := pg_catalog.jsonb_set(
    request_payload, '{idempotency_key}', pg_catalog.to_jsonb('00000000-0000-4000-8000-000000000011'::text), false
  );

  request_payload := pg_catalog.jsonb_set(
    request_payload, '{title}', pg_catalog.to_jsonb('Changed title'::text), false
  );
  BEGIN
    PERFORM public.maintenance_event_create(request_payload);
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    conflict_seen := SQLERRM = 'IDEMPOTENCY_KEY_REUSED';
  END;
  IF NOT conflict_seen THEN
    RAISE EXCEPTION 'FAIL: same idempotency key with different payload was accepted';
  END IF;
END
$$;
RESET ROLE;

-- During event maintenance, ordinary members cannot mutate production
-- registration/waitlist/attendance rows through direct PostgREST table writes.
SET ROLE authenticated;
DO $event_gate_member$
DECLARE
  operation text;
  table_name text;
  blocked boolean;
  table_names text[] := ARRAY[
    'competition_registrations',
    'competition_waitlist',
    'competition_attendance'
  ];
BEGIN
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
  FOREACH table_name IN ARRAY table_names LOOP
    FOREACH operation IN ARRAY ARRAY['INSERT','UPDATE','DELETE'] LOOP
      blocked := false;
      BEGIN
        IF operation = 'INSERT' THEN
          IF table_name = 'competition_attendance' THEN
            EXECUTE 'INSERT INTO public.competition_attendance(id,user_id) VALUES ($1,$2)'
              USING pg_catalog.gen_random_uuid(), '00000000-0000-4000-8000-000000000002'::uuid;
          ELSE
            EXECUTE pg_catalog.format('INSERT INTO public.%I(id) VALUES ($1)', table_name)
              USING pg_catalog.gen_random_uuid();
          END IF;
        ELSIF operation = 'UPDATE' THEN
          EXECUTE pg_catalog.format('UPDATE public.%I SET id=id WHERE id=$1', table_name)
            USING CASE table_name
              WHEN 'competition_registrations' THEN '10000000-0000-4000-8000-000000000001'::uuid
              WHEN 'competition_waitlist' THEN '10000000-0000-4000-8000-000000000002'::uuid
              ELSE '10000000-0000-4000-8000-000000000003'::uuid END;
        ELSE
          EXECUTE pg_catalog.format('DELETE FROM public.%I WHERE id=$1', table_name)
            USING CASE table_name
              WHEN 'competition_registrations' THEN '10000000-0000-4000-8000-000000000001'::uuid
              WHEN 'competition_waitlist' THEN '10000000-0000-4000-8000-000000000002'::uuid
              ELSE '10000000-0000-4000-8000-000000000003'::uuid END;
        END IF;
      EXCEPTION WHEN SQLSTATE 'P0001' THEN
        blocked := SQLERRM = 'MAINTENANCE_ACTIVE';
      END;
      IF NOT blocked THEN
        RAISE EXCEPTION 'FAIL: % was not blocked for % during event maintenance',
          operation, table_name;
      END IF;
    END LOOP;
  END LOOP;
END
$event_gate_member$;
RESET ROLE;

-- A verified admin retains the management exception during event maintenance.
SET ROLE authenticated;
DO $event_gate_admin$
BEGIN
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);
  INSERT INTO public.competition_registrations(id)
  VALUES ('10000000-0000-4000-8000-000000000011');
  INSERT INTO public.competition_waitlist(id)
  VALUES ('10000000-0000-4000-8000-000000000012');
  INSERT INTO public.competition_attendance(id,user_id)
  VALUES ('10000000-0000-4000-8000-000000000013',
          '00000000-0000-4000-8000-000000000001');
  DELETE FROM public.competition_registrations WHERE id='10000000-0000-4000-8000-000000000011';
  DELETE FROM public.competition_waitlist WHERE id='10000000-0000-4000-8000-000000000012';
  DELETE FROM public.competition_attendance WHERE id='10000000-0000-4000-8000-000000000013';
END
$event_gate_admin$;
RESET ROLE;

-- Anonymous public visibility is limited to the active event. The private note
-- table is not readable by anon, and the RPC response must not contain the note.
SET ROLE anon;
SELECT set_config('request.jwt.claim.sub', '', false);
DO $$
DECLARE
  result jsonb;
  visible_events integer;
BEGIN
  result := public.maintenance_status_public('{}'::jsonb);
  IF (result #>> '{data,is_maintenance}')::boolean IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FAIL: active event was not visible through public status RPC';
  END IF;
  IF result::text LIKE '%' || pg_catalog.repeat('丙', 5000) || '%' THEN
    RAISE EXCEPTION 'FAIL: public status RPC exposed an internal note';
  END IF;
  SELECT count(*) INTO visible_events FROM private.maintenance_events;
  IF visible_events <> 1 THEN
    RAISE EXCEPTION 'FAIL: anon RLS should expose exactly one active event row';
  END IF;
  BEGIN
    PERFORM internal_note FROM private.maintenance_event_private_notes;
    RAISE EXCEPTION 'FAIL: anon unexpectedly read private notes';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$$;
RESET ROLE;

-- Authenticated non-admin and admin clients have no direct read access to
-- private notes, audit logs, or idempotency keys. Admins use the checked RPC.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
SET ROLE authenticated;
DO $$
BEGIN
  IF pg_catalog.has_table_privilege(current_user, 'private.maintenance_event_private_notes', 'SELECT')
     OR pg_catalog.has_table_privilege(current_user, 'private.maintenance_audit_logs', 'SELECT')
     OR pg_catalog.has_table_privilege(current_user, 'private.maintenance_idempotency', 'SELECT') THEN
    RAISE EXCEPTION 'FAIL: authenticated has direct read access to private records';
  END IF;
  BEGIN
    PERFORM public.maintenance_admin_list('{}'::jsonb);
    RAISE EXCEPTION 'FAIL: non-admin unexpectedly executed maintenance_admin_list';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$$;
RESET ROLE;

-- Admins also use the checked SECURITY DEFINER RPC rather than direct table
-- grants. The private note is included in the authorized listing response.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $$
DECLARE
  response jsonb;
BEGIN
  IF pg_catalog.has_table_privilege(current_user, 'private.maintenance_event_private_notes', 'SELECT')
     OR pg_catalog.has_table_privilege(current_user, 'private.maintenance_audit_logs', 'SELECT')
     OR pg_catalog.has_table_privilege(current_user, 'private.maintenance_idempotency', 'SELECT') THEN
    RAISE EXCEPTION 'FAIL: admin has direct read access to private records';
  END IF;
  response := public.maintenance_admin_list('{}'::jsonb);
  IF position(pg_catalog.repeat('丙', 5000) in response::text) = 0 THEN
    RAISE EXCEPTION 'FAIL: authorized admin listing did not include the seeded private note';
  END IF;
END
$$;
RESET ROLE;

-- A conflicting scheduled event must fail atomically: no second event,
-- audit row, or idempotency row may remain.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $$
DECLARE
  request_payload jsonb;
BEGIN
  request_payload := jsonb_build_object(
    'title', 'Conflicting event',
    'message', 'This must be rejected',
    'is_global', true,
    'scope_codes', '[]'::jsonb,
    'starts_at', pg_catalog.to_char(pg_catalog.now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '30 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'status', 'scheduled',
    'reason', 'conflict integration test',
    'idempotency_key', '00000000-0000-4000-8000-000000000012'
  );
  BEGIN
    PERFORM public.maintenance_event_create(request_payload);
    RAISE EXCEPTION 'FAIL: conflicting schedule was accepted';
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;
END
$$;
RESET ROLE;

-- Inspect private tables only after leaving the authenticated role.
DO $$
DECLARE
  event_rows integer;
  audit_rows integer;
  idempotency_rows integer;
BEGIN
  SELECT count(*) INTO event_rows FROM private.maintenance_events;
  SELECT count(*) INTO audit_rows FROM private.maintenance_audit_logs;
  SELECT count(*) INTO idempotency_rows FROM private.maintenance_idempotency;
  IF event_rows <> 1 OR audit_rows <> 1 OR idempotency_rows <> 1 THEN
    RAISE EXCEPTION 'FAIL: rejected conflict left partial records';
  END IF;
END
$$;
RESET ROLE;

-- Verify an active global event conflicts with every one of the seven local scopes.
-- This catches the case where global maintenance accidentally leaves a region available.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $scope_matrix$
DECLARE
  scope_code text;
  request_payload jsonb;
  conflict_seen boolean;
  scope_codes text[] := ARRAY[
    'site_core',
    'announcements_info',
    'events_competitions',
    'video_content',
    'membership_growth',
    'store_support',
    'downloads_app'
  ];
BEGIN
  FOREACH scope_code IN ARRAY scope_codes LOOP
    request_payload := pg_catalog.jsonb_build_object(
      'title', 'Global overlap test ' || scope_code,
      'message', 'Must conflict with active global event',
      'is_global', false,
      'scope_codes', pg_catalog.jsonb_build_array(scope_code),
      'starts_at', pg_catalog.to_char((pg_catalog.now() + interval '10 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
      'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '20 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
      'status', 'scheduled',
      'reason', 'global scope matrix integration test',
      'idempotency_key', pg_catalog.gen_random_uuid()::text
    );
    conflict_seen := false;
    BEGIN
      PERFORM public.maintenance_event_create(request_payload);
    EXCEPTION WHEN unique_violation THEN
      conflict_seen := true;
    END;
    IF NOT conflict_seen THEN
      RAISE EXCEPTION 'FAIL: active global event did not block scope %', scope_code;
    END IF;
  END LOOP;
END
$scope_matrix$;
RESET ROLE;

-- Verify public status resolves the active global event for every supported scope.
SET ROLE anon;
SELECT set_config('request.jwt.claim.sub', '', false);
DO $scope_status$
DECLARE
  scope_code text;
  result jsonb;
  scope_codes text[] := ARRAY[
    'site_core',
    'announcements_info',
    'events_competitions',
    'video_content',
    'membership_growth',
    'store_support',
    'downloads_app'
  ];
BEGIN
  FOREACH scope_code IN ARRAY scope_codes LOOP
    result := public.maintenance_status_public(
      pg_catalog.jsonb_build_object('scope', scope_code)
    );
    IF (result #>> '{data,is_maintenance}')::boolean IS DISTINCT FROM true
       OR (result #>> '{data,is_global}')::boolean IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'FAIL: public status did not report global maintenance for scope %', scope_code;
    END IF;
  END LOOP;
END
$scope_status$;
RESET ROLE;

-- Replace the global event with one local event, then prove that only
-- its selected scope is in maintenance and the other six remain available.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $local_scope_admin$
DECLARE
  admin_list_result jsonb;
  global_event_id uuid;
  global_version bigint;
  local_result jsonb;
  local_event_id uuid;
  local_version bigint;
  disjoint_result jsonb;
  disjoint_event_id uuid;
  disjoint_version bigint;
  conflict_seen boolean := false;
BEGIN
  admin_list_result := public.maintenance_admin_list(
    pg_catalog.jsonb_build_object('status', 'scheduled', 'limit', 100)
  );
  SELECT (item->>'id')::uuid, (item->>'version')::bigint
    INTO STRICT global_event_id, global_version
    FROM pg_catalog.jsonb_array_elements(admin_list_result #> '{data,events}') AS rows(item)
   LIMIT 1;

  PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id', global_event_id,
    'expected_version', global_version,
    'action', 'cancel',
    'reason', 'replace global event with local scope test',
    'idempotency_key', '00000000-0000-4000-8000-000000000021'
  ));

  local_result := public.maintenance_event_create(pg_catalog.jsonb_build_object(
    'title', 'Local scope isolation test',
    'message', 'Only announcements_info is under maintenance',
    'is_global', false,
    'scope_codes', pg_catalog.jsonb_build_array('announcements_info'),
    'starts_at', pg_catalog.to_char((pg_catalog.now() - interval '5 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '30 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'status', 'scheduled',
    'reason', 'local scope isolation integration test',
    'idempotency_key', '00000000-0000-4000-8000-000000000022'
  ));
  IF (local_result #>> '{data,status}') IS DISTINCT FROM 'scheduled' THEN
    RAISE EXCEPTION 'FAIL: local maintenance event was not scheduled';
  END IF;
  local_event_id := (local_result #>> '{data,event_id}')::uuid;
  local_version := (local_result #>> '{data,version}')::bigint;

  -- A second overlapping event for the same local scope must be rejected.
  BEGIN
    PERFORM public.maintenance_event_create(pg_catalog.jsonb_build_object(
      'title', 'Same scope conflict test',
      'message', 'This overlapping event must be rejected',
      'is_global', false,
      'scope_codes', pg_catalog.jsonb_build_array('announcements_info'),
      'starts_at', pg_catalog.to_char((pg_catalog.now() - interval '4 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
      'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '20 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
      'status', 'scheduled',
      'reason', 'same scope conflict integration test',
      'idempotency_key', '00000000-0000-4000-8000-000000000023'
    ));
  EXCEPTION WHEN unique_violation THEN
    conflict_seen := true;
  END;
  IF NOT conflict_seen THEN
    RAISE EXCEPTION 'FAIL: overlapping event in the same local scope was accepted';
  END IF;

  -- A different local scope may be scheduled at the same time.
  disjoint_result := public.maintenance_event_create(pg_catalog.jsonb_build_object(
    'title', 'Disjoint scope coexistence test',
    'message', 'A different local scope may be scheduled concurrently',
    'is_global', false,
    'scope_codes', pg_catalog.jsonb_build_array('downloads_app'),
    'starts_at', pg_catalog.to_char((pg_catalog.now() - interval '3 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'ends_at', pg_catalog.to_char((pg_catalog.now() + interval '15 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS') || '+00:00',
    'status', 'scheduled',
    'reason', 'disjoint scope coexistence integration test',
    'idempotency_key', '00000000-0000-4000-8000-000000000024'
  ));
  IF (disjoint_result #>> '{data,status}') IS DISTINCT FROM 'scheduled' THEN
    RAISE EXCEPTION 'FAIL: disjoint local scope was not scheduled';
  END IF;
  disjoint_event_id := (disjoint_result #>> '{data,event_id}')::uuid;
  disjoint_version := (disjoint_result #>> '{data,version}')::bigint;

  PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id', disjoint_event_id,
    'expected_version', disjoint_version,
    'action', 'cancel',
    'reason', 'cleanup disjoint scope coexistence test',
    'idempotency_key', '00000000-0000-4000-8000-000000000025'
  ));
END
$local_scope_admin$;
RESET ROLE;

SET ROLE anon;
SELECT set_config('request.jwt.claim.sub', '', false);
DO $local_scope_matrix$
DECLARE
  scope_code text;
  result jsonb;
  expected_active boolean;
  scope_codes text[] := ARRAY[
    'site_core',
    'announcements_info',
    'events_competitions',
    'video_content',
    'membership_growth',
    'store_support',
    'downloads_app'
  ];
BEGIN
  FOREACH scope_code IN ARRAY scope_codes LOOP
    result := public.maintenance_status_public(
      pg_catalog.jsonb_build_object('scope', scope_code)
    );
    expected_active := scope_code = 'announcements_info';
    IF (result #>> '{data,is_maintenance}')::boolean IS DISTINCT FROM expected_active
       OR (result #>> '{data,is_global}')::boolean IS DISTINCT FROM false THEN
      RAISE EXCEPTION 'FAIL: local maintenance leaked to scope %; expected active=%',
        scope_code, expected_active;
    END IF;
  END LOOP;
END
$local_scope_matrix$;
RESET ROLE;

-- Lifecycle regression matrix: draft -> scheduled -> completed,
-- draft/scheduled -> cancelled, invalid transitions, versioning, and replay.
-- Capture private-table baselines as the database owner before assuming the member role.
SELECT set_config('test.lifecycle.audit_before',
  (SELECT count(*)::text FROM private.maintenance_audit_logs), false);
SELECT set_config('test.lifecycle.idempotency_before',
  (SELECT count(*)::text FROM private.maintenance_idempotency), false);
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $lifecycle_matrix$
DECLARE
  complete_create jsonb;
  complete_schedule jsonb;
  complete_replay jsonb;
  cancel_draft_create jsonb;
  cancel_draft_action jsonb;
  cancel_scheduled_create jsonb;
  cancel_scheduled_action jsonb;
  event_id uuid;
  event_version bigint;
  event_status text;
  invalid_seen boolean;
BEGIN

  -- Create a draft whose time window is already over; scheduling it and
  -- completing it immediately exercises both legal state transitions.
  complete_create := public.maintenance_event_create(pg_catalog.jsonb_build_object(
    'title','Lifecycle complete path',
    'message','Synthetic lifecycle integration test',
    'is_global',false,
    'scope_codes',pg_catalog.jsonb_build_array('membership_growth'),
    'starts_at',pg_catalog.to_char((pg_catalog.now()-interval '30 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'ends_at',pg_catalog.to_char((pg_catalog.now()-interval '10 minutes') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'status','draft',
    'reason','create draft lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000031'
  ));
  event_id := (complete_create #>> '{data,event_id}')::uuid;
  event_version := (complete_create #>> '{data,version}')::bigint;
  IF (complete_create #>> '{data,status}') IS DISTINCT FROM 'draft' OR event_version<>1 THEN
    RAISE EXCEPTION 'FAIL: draft create returned unexpected status/version';
  END IF;

  complete_schedule := public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',event_version,'action','schedule',
    'reason','schedule lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000032'
  ));
  IF (complete_schedule #>> '{data,status}') IS DISTINCT FROM 'scheduled'
     OR (complete_schedule #>> '{data,version}')::bigint<>2 THEN
    RAISE EXCEPTION 'FAIL: draft -> scheduled transition/version incorrect';
  END IF;

  -- Same key + same payload must replay the original schedule result.
  complete_replay := public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',event_version,'action','schedule',
    'reason','schedule lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000032'
  ));
  IF complete_replay IS DISTINCT FROM complete_schedule THEN
    RAISE EXCEPTION 'FAIL: schedule action idempotency replay changed the response';
  END IF;

  invalid_seen := false;
  BEGIN
    PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
      'event_id',event_id,'expected_version',2,'action','schedule',
      'reason','repeat schedule must fail',
      'idempotency_key','00000000-0000-4000-8000-000000000033'
    ));
  EXCEPTION WHEN SQLSTATE '22023' THEN
    invalid_seen := true;
  END;
  IF NOT invalid_seen THEN
    RAISE EXCEPTION 'FAIL: scheduling an already scheduled event was accepted';
  END IF;

  complete_schedule := public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',2,'action','complete',
    'reason','complete expired lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000034'
  ));
  IF (complete_schedule #>> '{data,status}') IS DISTINCT FROM 'completed'
     OR (complete_schedule #>> '{data,version}')::bigint<>3 THEN
    RAISE EXCEPTION 'FAIL: scheduled -> completed transition/version incorrect';
  END IF;

  invalid_seen := false;
  BEGIN
    PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
      'event_id',event_id,'expected_version',3,'action','cancel',
      'reason','completed event cannot be cancelled',
      'idempotency_key','00000000-0000-4000-8000-000000000035'
    ));
  EXCEPTION WHEN SQLSTATE '22023' THEN
    invalid_seen := true;
  END;
  IF NOT invalid_seen THEN
    RAISE EXCEPTION 'FAIL: completed event was allowed to transition to cancelled';
  END IF;

  -- Draft cancellation is allowed.
  cancel_draft_create := public.maintenance_event_create(pg_catalog.jsonb_build_object(
    'title','Lifecycle cancel draft',
    'message','Synthetic lifecycle integration test',
    'is_global',false,
    'scope_codes',pg_catalog.jsonb_build_array('store_support'),
    'starts_at',pg_catalog.to_char((pg_catalog.now()+interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'ends_at',pg_catalog.to_char((pg_catalog.now()+interval '3 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'status','draft',
    'reason','create draft cancellation test',
    'idempotency_key','00000000-0000-4000-8000-000000000036'
  ));
  event_id := (cancel_draft_create #>> '{data,event_id}')::uuid;
  cancel_draft_action := public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',1,'action','cancel',
    'reason','cancel draft lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000037'
  ));
  IF (cancel_draft_action #>> '{data,status}') IS DISTINCT FROM 'cancelled'
     OR (cancel_draft_action #>> '{data,version}')::bigint<>2 THEN
    RAISE EXCEPTION 'FAIL: draft -> cancelled transition/version incorrect';
  END IF;

  -- Scheduled cancellation is allowed, but completion before ends_at is not.
  cancel_scheduled_create := public.maintenance_event_create(pg_catalog.jsonb_build_object(
    'title','Lifecycle cancel scheduled',
    'message','Synthetic lifecycle integration test',
    'is_global',false,
    'scope_codes',pg_catalog.jsonb_build_array('video_content'),
    'starts_at',pg_catalog.to_char((pg_catalog.now()+interval '2 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'ends_at',pg_catalog.to_char((pg_catalog.now()+interval '3 hours') AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS')||'+00:00',
    'status','draft',
    'reason','create scheduled cancellation test',
    'idempotency_key','00000000-0000-4000-8000-000000000038'
  ));
  event_id := (cancel_scheduled_create #>> '{data,event_id}')::uuid;
  PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',1,'action','schedule',
    'reason','schedule future cancellation test',
    'idempotency_key','00000000-0000-4000-8000-000000000039'
  ));

  invalid_seen := false;
  BEGIN
    PERFORM public.maintenance_event_action(pg_catalog.jsonb_build_object(
      'event_id',event_id,'expected_version',2,'action','complete',
      'reason','premature completion must fail',
      'idempotency_key','00000000-0000-4000-8000-000000000040'
    ));
  EXCEPTION WHEN SQLSTATE '22023' THEN
    invalid_seen := true;
  END;
  IF NOT invalid_seen THEN
    RAISE EXCEPTION 'FAIL: scheduled event completed before ends_at';
  END IF;

  cancel_scheduled_action := public.maintenance_event_action(pg_catalog.jsonb_build_object(
    'event_id',event_id,'expected_version',2,'action','cancel',
    'reason','cancel scheduled lifecycle test',
    'idempotency_key','00000000-0000-4000-8000-000000000041'
  ));
  IF (cancel_scheduled_action #>> '{data,status}') IS DISTINCT FROM 'cancelled'
     OR (cancel_scheduled_action #>> '{data,version}')::bigint<>3 THEN
    RAISE EXCEPTION 'FAIL: scheduled -> cancelled transition/version incorrect';
  END IF;

  -- Pass the final event identity to the owner-role assertion block below.
  PERFORM pg_catalog.set_config(
    'test.lifecycle.final_event_id',
    cancel_scheduled_create #>> '{data,event_id}',
    false
  );
  PERFORM pg_catalog.set_config(
    'test.lifecycle.final_version',
    cancel_scheduled_action #>> '{data,version}',
    false
  );
END
$lifecycle_matrix$;
RESET ROLE;

-- Verify private audit/idempotency records and persisted state as the database owner.
DO $lifecycle_matrix_assertions$
DECLARE
  audit_before integer := pg_catalog.current_setting('test.lifecycle.audit_before')::integer;
  idempotency_before integer := pg_catalog.current_setting('test.lifecycle.idempotency_before')::integer;
  audit_after integer;
  idempotency_after integer;
  event_status text;
  event_version bigint;
BEGIN
  SELECT count(*) INTO audit_after FROM private.maintenance_audit_logs;
  SELECT count(*) INTO idempotency_after FROM private.maintenance_idempotency;
  IF audit_after-audit_before<>8 OR idempotency_after-idempotency_before<>8 THEN
    RAISE EXCEPTION 'FAIL: lifecycle success audit/idempotency counts incorrect (audit %, idempotency %)',
      audit_after-audit_before,idempotency_after-idempotency_before;
  END IF;

  SELECT status,version INTO event_status,event_version
    FROM private.maintenance_events
   WHERE id=pg_catalog.current_setting('test.lifecycle.final_event_id')::uuid;
  IF event_status IS DISTINCT FROM 'cancelled'
     OR event_version IS DISTINCT FROM pg_catalog.current_setting('test.lifecycle.final_version')::bigint
     OR event_version<>3 THEN
    RAISE EXCEPTION 'FAIL: persisted lifecycle final state/version incorrect';
  END IF;
END
$lifecycle_matrix_assertions$;


-- Seed fixture rows as the database owner; the RPC itself is exercised as authenticated admin.
DO $pagination_seed$
BEGIN
  INSERT INTO private.maintenance_events
    (id,title,message,is_global,status,starts_at,ends_at)
  SELECT
    md5('maintenance-pagination-' || n::text)::uuid,
    'Pagination test ' || n::text,
    'Synthetic pagination fixture',
    false,
    'draft',
    pg_catalog.now() + interval '2 days',
    pg_catalog.now() + interval '3 days'
  FROM generate_series(1,205) AS n;
END
$pagination_seed$;

SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
SET ROLE authenticated;
DO $pagination$
DECLARE
  first_page jsonb;
  second_page jsonb;
  third_page jsonb;
  cursor_value text;
  total_rows integer;
  distinct_rows integer;
BEGIN
  first_page := public.maintenance_admin_list(
    pg_catalog.jsonb_build_object('status','draft','limit',100)
  );
  IF pg_catalog.jsonb_array_length(first_page #> '{data,events}') <> 100 THEN
    RAISE EXCEPTION 'FAIL: first maintenance page should contain 100 rows';
  END IF;
  cursor_value := first_page #>> '{data,next_cursor}';
  IF cursor_value IS NULL OR cursor_value = '' THEN
    RAISE EXCEPTION 'FAIL: first maintenance page did not return next_cursor';
  END IF;

  second_page := public.maintenance_admin_list(
    pg_catalog.jsonb_build_object('status','draft','limit',100,'cursor',cursor_value)
  );
  IF pg_catalog.jsonb_array_length(second_page #> '{data,events}') <> 100 THEN
    RAISE EXCEPTION 'FAIL: second maintenance page should contain 100 rows';
  END IF;
  cursor_value := second_page #>> '{data,next_cursor}';
  IF cursor_value IS NULL OR cursor_value = '' THEN
    RAISE EXCEPTION 'FAIL: second maintenance page did not return next_cursor';
  END IF;

  third_page := public.maintenance_admin_list(
    pg_catalog.jsonb_build_object('status','draft','limit',100,'cursor',cursor_value)
  );
  IF pg_catalog.jsonb_array_length(third_page #> '{data,events}') <> 5 THEN
    RAISE EXCEPTION 'FAIL: third maintenance page should contain the final 5 rows';
  END IF;
  IF third_page #> '{data,next_cursor}' IS NOT NULL
     AND third_page #>> '{data,next_cursor}' <> '' THEN
    RAISE EXCEPTION 'FAIL: final maintenance page unexpectedly returned next_cursor';
  END IF;

  SELECT pg_catalog.count(*), pg_catalog.count(DISTINCT item->>'id')
    INTO total_rows, distinct_rows
    FROM pg_catalog.jsonb_array_elements(
      (first_page #> '{data,events}') ||
      (second_page #> '{data,events}') ||
      (third_page #> '{data,events}')
    ) AS rows(item);
  IF total_rows <> 205 OR distinct_rows <> 205 THEN
    RAISE EXCEPTION 'FAIL: keyset pagination duplicated or skipped rows (total %, distinct %)',
      total_rows, distinct_rows;
  END IF;
END
$pagination$;
RESET ROLE;

\echo 'PASS: isolated PostgreSQL maintenance RPC/RLS integration checks'
