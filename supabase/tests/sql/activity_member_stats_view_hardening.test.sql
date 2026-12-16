-- Combined security + RLS + output regression assertions.
-- Run only in a disposable database after setup and candidate SQL.
DO $$
DECLARE opts text[]; n integer; a integer; l integer; ns integer; cp integer; xp integer; total integer;
BEGIN
 SELECT reloptions INTO opts FROM pg_class WHERE oid='public.activity_member_stats'::regclass;
 IF NOT coalesce(opts @> ARRAY['security_invoker=true'],false) THEN RAISE EXCEPTION 'security_invoker=true required'; END IF;
 IF has_table_privilege('anon','public.activity_member_stats','SELECT') THEN RAISE EXCEPTION 'anon must not SELECT the view'; END IF;
 IF NOT has_table_privilege('authenticated','public.activity_member_stats','SELECT') THEN RAISE EXCEPTION 'authenticated SELECT missing'; END IF;
 IF NOT has_table_privilege('service_role','public.activity_member_stats','SELECT') THEN RAISE EXCEPTION 'service_role SELECT missing'; END IF;
 IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.profiles'::regclass)
 OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.competition_attendance'::regclass) THEN RAISE EXCEPTION 'source table RLS disabled'; END IF;
 IF (SELECT count(*) FROM information_schema.columns WHERE table_schema='public' AND table_name='activity_member_stats')<>8 THEN RAISE EXCEPTION 'view output columns changed'; END IF;
END $$;
SET ROLE anon;
DO $$ BEGIN
 BEGIN EXECUTE 'SELECT count(*) FROM public.activity_member_stats'; RAISE EXCEPTION 'anonymous SELECT unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
SELECT set_config('request.jwt.claim.role','authenticated',false);
DO $$
DECLARE n integer; a integer; l integer; ns integer; cp integer; xp integer; total integer;
BEGIN
 SELECT count(*) INTO n FROM public.activity_member_stats;
 IF n<>1 THEN RAISE EXCEPTION 'member should see one row, got %',n; END IF;
 SELECT attended_count,late_count,no_show_count,checkin_points,completion_points,activity_points
 INTO a,l,ns,cp,xp,total FROM public.activity_member_stats
 WHERE user_id='00000000-0000-0000-0000-000000000001';
 IF (a,l,ns,cp,xp,total) IS DISTINCT FROM (2,1,0,12,8,20)
 THEN RAISE EXCEPTION 'member aggregate mismatch: %, %, %, %, %, %',a,l,ns,cp,xp,total; END IF;
 IF EXISTS(SELECT 1 FROM public.activity_member_stats WHERE user_id<>'00000000-0000-0000-0000-000000000001')
 THEN RAISE EXCEPTION 'member sees another member aggregate'; END IF;
END $$;
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000099',false);
-- Admin status is derived from the synthetic profiles.role via is_admin().
DO $$
DECLARE n integer; a integer; l integer; ns integer; cp integer; xp integer; total integer;
BEGIN
 SELECT count(*) INTO n FROM public.activity_member_stats;
 IF n<>2 THEN RAISE EXCEPTION 'admin should see two rows, got %',n; END IF;
 SELECT sum(attended_count),sum(late_count),sum(no_show_count),sum(checkin_points),sum(completion_points),sum(activity_points)
 INTO a,l,ns,cp,xp,total FROM public.activity_member_stats;
 IF (a,l,ns,cp,xp,total) IS DISTINCT FROM (3,1,1,19,9,28)
 THEN RAISE EXCEPTION 'admin totals mismatch: %, %, %, %, %, %',a,l,ns,cp,xp,total; END IF;
END $$;
RESET ROLE;
-- Public leaderboard contract: anonymous access is intentional, but only
-- nickname and non-sensitive aggregate participation/points are exposed.
DO $test$
BEGIN
 IF NOT has_table_privilege('anon','public.activity_public_leaderboard','SELECT')
 THEN RAISE EXCEPTION 'anonymous leaderboard SELECT missing'; END IF;
 IF (SELECT count(*) FROM information_schema.columns
     WHERE table_schema='public' AND table_name='activity_public_leaderboard')<>3
 THEN RAISE EXCEPTION 'public leaderboard must expose exactly three columns'; END IF;
 IF EXISTS (SELECT 1 FROM information_schema.columns
            WHERE table_schema='public' AND table_name='activity_public_leaderboard'
              AND column_name IN ('user_id','late_count','no_show_count',
                                  'checkin_points','completion_points'))
 THEN RAISE EXCEPTION 'public leaderboard exposes a private/internal column'; END IF;
 IF NOT coalesce((SELECT reloptions @> ARRAY['security_invoker=true']
                  FROM pg_class WHERE oid='public.activity_public_leaderboard'::regclass),false)
 THEN RAISE EXCEPTION 'public leaderboard must use security_invoker=true'; END IF;
 IF NOT coalesce((SELECT reloptions @> ARRAY['security_barrier=true']
                  FROM pg_class WHERE oid='public.activity_public_leaderboard'::regclass),false)
 THEN RAISE EXCEPTION 'public leaderboard must use security_barrier=true'; END IF;
 IF NOT has_schema_privilege('anon','private','USAGE')
    OR NOT has_schema_privilege('authenticated','private','USAGE')
 THEN RAISE EXCEPTION 'public roles require private schema usage for the view projection'; END IF;
 IF EXISTS (
   SELECT 1
   FROM pg_namespace n,
        aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) acl
   WHERE n.nspname='private'
     AND acl.grantee=0
     AND acl.privilege_type='USAGE'
 ) THEN RAISE EXCEPTION 'PUBLIC must not have private schema usage'; END IF;
 IF NOT has_function_privilege('anon','private.activity_public_leaderboard_rows()','EXECUTE')
    OR NOT has_function_privilege('authenticated','private.activity_public_leaderboard_rows()','EXECUTE')
 THEN RAISE EXCEPTION 'public roles cannot execute the narrow leaderboard projection'; END IF;
 IF (SELECT prosecdef FROM pg_proc WHERE oid='private.activity_public_leaderboard_rows()'::regprocedure) IS DISTINCT FROM true
 THEN RAISE EXCEPTION 'leaderboard projection must be SECURITY DEFINER'; END IF;
 IF (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE oid='private.activity_public_leaderboard_rows()'::regprocedure) <> 'postgres'
 THEN RAISE EXCEPTION 'leaderboard projection owner must be postgres'; END IF;
 IF NOT coalesce((SELECT proconfig @> ARRAY['search_path=""']
                  FROM pg_proc WHERE oid='private.activity_public_leaderboard_rows()'::regprocedure),false)
 THEN RAISE EXCEPTION 'leaderboard projection must pin an empty search_path'; END IF;
END
$test$;

SET ROLE anon;
DO $test$
DECLARE n integer; a integer; total integer;
        has_fallback boolean; has_uuid boolean;
BEGIN
 SELECT count(*),sum(attended_count),sum(activity_points),
        bool_or(nickname='會員'),
        bool_or(nickname ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
 INTO n,a,total,has_fallback,has_uuid
 FROM public.activity_public_leaderboard;
 IF (n,a,total,has_fallback) IS DISTINCT FROM (2,3,28,true)
 THEN RAISE EXCEPTION 'public leaderboard output/fallback mismatch: %, %, %, %',
   n,a,total,has_fallback; END IF;
 IF has_uuid THEN RAISE EXCEPTION 'public leaderboard exposed an account UUID as nickname'; END IF;
END
$test$;
RESET ROLE;

SELECT 'activity_member_stats and public leaderboard integration tests passed' AS result;
