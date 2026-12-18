-- Fix protected profile fields blocking trusted growth-point rewards.
-- Database-owned SECURITY DEFINER routines may update server-managed growth
-- fields after their own authorization checks; member JWT sessions may not.
CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
    -- Admins may manage member profiles through the existing admin workflow.
    IF auth.uid() IS NOT NULL AND public.is_admin() THEN
        RETURN NEW;
    END IF;

    -- Identity, role, member number and account creation time are never
    -- writable by a regular member.
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.member_no IS DISTINCT FROM OLD.member_no
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
    END IF;

    -- Growth points/level are writable only by trusted database-owned
    -- SECURITY DEFINER routines. The invoking member's auth.uid() remains
    -- available to those routines for their own per-user/admin checks.
    IF (NEW.growth_points IS DISTINCT FROM OLD.growth_points
        OR NEW.growth_level IS DISTINCT FROM OLD.growth_level)
       AND current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
    END IF;

    RETURN NEW;
END;
$function$;

-- Internal growth routines must not be directly callable through PostgREST.
-- Their existing trigger/function callers execute as the postgres owner.
REVOKE EXECUTE ON FUNCTION public.award_growth_points(uuid, integer, text, text, text, text, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.award_growth_points(uuid, integer, text, text, text, text, uuid)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.refresh_growth_level(uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_growth_level(uuid)
    TO service_role;

-- This function accepts an arbitrary user id and is intended only for
-- internal calls (for example, record_growth_activity after auth.uid()).
REVOKE EXECUTE ON FUNCTION public.check_growth_achievements(uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_growth_achievements(uuid)
    TO service_role;

-- Trigger functions are invoked by their table triggers, not as public RPCs.
REVOKE EXECUTE ON FUNCTION public.growth_registration_reward()
    FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.growth_result_reward()
    FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.check_competition_registration_rules()
    FROM PUBLIC, anon, authenticated;
