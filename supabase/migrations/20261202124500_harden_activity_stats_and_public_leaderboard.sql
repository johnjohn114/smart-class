-- Harden member activity aggregates and provide the narrow public leaderboard projection.
-- This migration is additive to the current production catalog; it does not alter
-- attendance/profile data or migration history manually.

BEGIN;

ALTER VIEW public.activity_member_stats
  SET (security_invoker = true);

REVOKE ALL PRIVILEGES ON TABLE public.activity_member_stats
  FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.activity_member_stats
  TO authenticated, service_role;

-- Public page uses a minimal three-column projection. It intentionally excludes
-- account identifiers, internal point breakdowns, and per-member absence details.
CREATE VIEW public.activity_public_leaderboard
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
  'Intentionally public minimal leaderboard projection; contains nickname, attended_count, and activity_points only. It excludes account identifiers, internal point breakdowns, and per-member late/no-show counts. Missing or blank nicknames are shown as 會員.';

COMMIT;
