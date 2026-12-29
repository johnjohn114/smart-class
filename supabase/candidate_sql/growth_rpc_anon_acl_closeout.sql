-- Candidate-only, forward-only ACL closeout for Growth RPCs.
-- Based on a read-only Production catalog audit on 2026-12-29.
-- This file is NOT an active migration and must not be executed in Production
-- until the isolated regression test and migration-baseline review are complete.
--
-- Preserve authenticated access for the existing member/admin RPCs; their
-- function bodies perform auth.uid()/admin checks. Remove anonymous and
-- PUBLIC execution so unauthenticated callers cannot reach SECURITY DEFINER
-- entry points unnecessarily. Keep the existing service_role grants unchanged
-- pending a separate backend caller audit.

BEGIN;

REVOKE EXECUTE ON FUNCTION public.admin_adjust_growth_points(uuid, integer, text)
  FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_apply_competition_rewards(uuid)
  FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.admin_reset_growth_member(uuid, text)
  FROM PUBLIC, anon;

REVOKE EXECUTE ON FUNCTION public.check_activity_badges(uuid)
  FROM PUBLIC, anon;

REVOKE EXECUTE ON FUNCTION public.complete_growth_task(text)
  FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.record_growth_activity()
  FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.redeem_growth_reward(uuid)
  FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.use_growth_coupon(uuid)
  FROM PUBLIC, anon;

COMMIT;
