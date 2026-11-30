-- Fix protected profile fields blocking trusted growth-point rewards.
-- Internal SECURITY DEFINER routines owned by postgres may update only the
-- server-managed growth fields; ordinary member sessions remain blocked.
CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
    -- Admins may manage member profiles through the existing admin workflow.
    IF public.is_admin() THEN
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

    -- Growth points/level are writable only from trusted database-owned
    -- SECURITY DEFINER routines (currently the registration reward flow).
    -- The caller's auth.uid() is retained, but current_user is the definer.
    IF (NEW.growth_points IS DISTINCT FROM OLD.growth_points
        OR NEW.growth_level IS DISTINCT FROM OLD.growth_level)
       AND current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
    END IF;

    RETURN NEW;
END;
$function$;

-- These routines are internal implementation details. They are invoked by
-- database-owned trigger/function code, not directly through the public API.
-- Keep service_role access for trusted server-side maintenance workflows.
REVOKE EXECUTE ON FUNCTION public.award_growth_points(uuid, integer, text, text, text, text, uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.award_growth_points(uuid, integer, text, text, text, text, uuid)
    TO service_role;

REVOKE EXECUTE ON FUNCTION public.refresh_growth_level(uuid)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.refresh_growth_level(uuid)
    TO service_role;
