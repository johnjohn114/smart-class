-- Activity leaderboard privacy hardening.
-- The private member/admin view obeys caller RLS. The public projection is
-- backed by a narrowly scoped function in an unexposed schema so the public
-- view itself remains security_invoker=true.
-- Synthetic regression coverage runs in the maintenance CI workflow.
-- Production deployment is separately gated; do not apply with db push.

BEGIN;

ALTER VIEW public.activity_member_stats
  SET (security_invoker = true);

REVOKE ALL PRIVILEGES ON TABLE public.activity_member_stats
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.activity_member_stats
  TO authenticated, service_role;

CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA private TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.activity_public_leaderboard_rows()
RETURNS TABLE (
  nickname text,
  attended_count integer,
  activity_points integer
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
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
$function$;

-- Keep the SECURITY DEFINER boundary under the trusted database owner.
ALTER FUNCTION private.activity_public_leaderboard_rows() OWNER TO postgres;

REVOKE ALL ON FUNCTION private.activity_public_leaderboard_rows()
  FROM PUBLIC, anon, authenticated, service_role;
-- The invoker-security public view calls this narrowly scoped projection.
-- Direct execution returns exactly the same three public aggregate columns.
GRANT EXECUTE ON FUNCTION private.activity_public_leaderboard_rows()
  TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.activity_public_leaderboard
WITH (security_barrier = true, security_invoker = true) AS
SELECT nickname, attended_count, activity_points
FROM private.activity_public_leaderboard_rows();

REVOKE ALL PRIVILEGES ON TABLE public.activity_public_leaderboard
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.activity_public_leaderboard
  TO anon, authenticated, service_role;

COMMENT ON VIEW public.activity_public_leaderboard IS
  'Public leaderboard projection: nickname, attendance total and activity points only. Excludes account identifiers, late/no-show counts and internal point subtotals.';

COMMIT;
