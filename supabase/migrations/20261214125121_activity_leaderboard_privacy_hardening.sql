-- Activity leaderboard privacy hardening.
-- Replaces the private member/admin view's broad anonymous access with
-- caller-enforced RLS, and adds a deliberately limited public projection.
-- Synthetic regression coverage is run by maintenance-edge-functions.yml.
-- Production deployment is separately gated; do not apply with db push.

BEGIN;

ALTER VIEW public.activity_member_stats
  SET (security_invoker = true);

REVOKE ALL PRIVILEGES ON TABLE public.activity_member_stats
  FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT ON TABLE public.activity_member_stats
  TO authenticated, service_role;

CREATE OR REPLACE VIEW public.activity_public_leaderboard
WITH (security_barrier = true, security_invoker = false) AS
SELECT
  max(COALESCE(NULLIF(btrim(p.nickname), ''), '會員')) AS nickname,
  count(*) FILTER (
    WHERE a.status = ANY (ARRAY['checked_in'::text, 'late'::text])
  )::integer AS attended_count,
  (
    COALESCE(sum(a.points_awarded), 0::bigint)
    + COALESCE(sum(a.completion_points_awarded), 0::bigint)
  )::integer AS activity_points
FROM public.competition_attendance a
LEFT JOIN public.profiles p ON p.id = a.user_id
GROUP BY a.user_id;

REVOKE ALL PRIVILEGES ON TABLE public.activity_public_leaderboard
  FROM PUBLIC, anon, authenticated, service_role;

GRANT SELECT ON TABLE public.activity_public_leaderboard
  TO anon, authenticated, service_role;

COMMENT ON VIEW public.activity_public_leaderboard IS
  'Public leaderboard projection: nickname, attendance total and activity points only. Excludes account identifiers, late/no-show counts and internal point subtotals.';

COMMIT;
