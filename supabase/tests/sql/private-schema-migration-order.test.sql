-- Verify that the activity leaderboard and maintenance migrations coexist
-- regardless of application order. Run only in disposable CI databases.
DO $private_schema_coexistence$
DECLARE
  schema_owner text;
  has_public_usage boolean;
BEGIN
  SELECT pg_catalog.pg_get_userbyid(nspowner)
    INTO schema_owner
  FROM pg_catalog.pg_namespace
  WHERE nspname = 'private';
  IF schema_owner IS DISTINCT FROM 'postgres' THEN
    RAISE EXCEPTION 'private schema owner must remain postgres, got %', schema_owner;
  END IF;

  IF NOT has_schema_privilege('anon', 'private', 'USAGE')
     OR NOT has_schema_privilege('authenticated', 'private', 'USAGE')
     OR NOT has_schema_privilege('service_role', 'private', 'USAGE') THEN
    RAISE EXCEPTION 'private schema USAGE grants were not preserved for API roles';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_namespace n,
         LATERAL pg_catalog.aclexplode(
           coalesce(n.nspacl, pg_catalog.acldefault('n', n.nspowner))
         ) acl
    WHERE n.nspname = 'private'
      AND acl.grantee = 0
      AND acl.privilege_type = 'USAGE'
  ) INTO has_public_usage;
  IF has_public_usage THEN
    RAISE EXCEPTION 'PUBLIC must not have private schema USAGE';
  END IF;

  IF pg_catalog.to_regprocedure('private.activity_public_leaderboard_rows()') IS NULL
     OR NOT has_function_privilege('anon', 'private.activity_public_leaderboard_rows()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'private.activity_public_leaderboard_rows()', 'EXECUTE') THEN
    RAISE EXCEPTION 'leaderboard projection or its explicit grants were lost';
  END IF;

  IF pg_catalog.to_regclass('private.maintenance_events') IS NULL
     OR pg_catalog.to_regclass('private.maintenance_scopes') IS NULL
     OR pg_catalog.to_regclass('private.maintenance_event_private_notes') IS NULL THEN
    RAISE EXCEPTION 'maintenance private tables were not preserved';
  END IF;

  IF NOT has_column_privilege('anon', 'private.maintenance_events', 'id', 'SELECT')
     OR has_column_privilege('anon', 'private.maintenance_event_private_notes', 'internal_note', 'SELECT')
     OR NOT has_table_privilege('authenticated', 'private.maintenance_events', 'SELECT') THEN
    RAISE EXCEPTION 'maintenance table-level or column-level grants were changed';
  END IF;

  IF pg_catalog.to_regprocedure('public.maintenance_status_public(jsonb)') IS NULL
     OR NOT has_function_privilege('anon', 'public.maintenance_status_public(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.maintenance_admin_list(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'maintenance RPC execution grants are incorrect';
  END IF;
END
$private_schema_coexistence$;

SELECT 'private schema migration order compatibility passed' AS result;
