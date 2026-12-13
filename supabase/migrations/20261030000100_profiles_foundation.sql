-- Foundational profile schema reconstructed from the read-only Production catalog.
-- This migration is intentionally limited to the profile/auth identity foundation.
-- It does not copy Production member rows or the live member-number counter value.
BEGIN;

DO $preflight$
BEGIN
  IF to_regclass('auth.users') IS NULL OR to_regprocedure('auth.uid()') IS NULL THEN
    RAISE EXCEPTION 'Supabase Auth prerequisites are missing: auth.users and auth.uid() must exist before this migration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
     OR NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    RAISE EXCEPTION 'Supabase API roles anon, authenticated, and service_role must exist before this migration';
  END IF;
END
$preflight$;

CREATE TABLE IF NOT EXISTS public.member_no_counter (
  id boolean NOT NULL DEFAULT true,
  next_no integer NOT NULL,
  compacted boolean NOT NULL DEFAULT false,
  repair_version integer NOT NULL DEFAULT 0,
  CONSTRAINT member_no_counter_pkey PRIMARY KEY (id),
  CONSTRAINT member_no_counter_id_check CHECK (id = true)
);

-- Seed only a new database. Existing Production counter state is never overwritten.
INSERT INTO public.member_no_counter (id, next_no, compacted, repair_version)
VALUES (true, 1, false, 0)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL DEFAULT 'visitor',
  created_at timestamptz NOT NULL DEFAULT now(),
  nickname text,
  member_no integer,
  growth_points integer NOT NULL DEFAULT 0,
  growth_level text NOT NULL DEFAULT 'newbie',
  CONSTRAINT profiles_role_check CHECK (role IN ('admin', 'visitor'))
);

CREATE UNIQUE INDEX IF NOT EXISTS profiles_member_no_uidx
  ON public.profiles (member_no)
  WHERE member_no IS NOT NULL;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles
    WHERE id = auth.uid()
      AND role = 'admin'
  );
$function$;

CREATE OR REPLACE FUNCTION public.assign_member_no_and_nickname()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  mail text;
  assigned_no integer;
BEGIN
  IF NEW.role = 'visitor' THEN
    IF NEW.member_no IS NULL THEN
      UPDATE public.member_no_counter
      SET next_no = next_no + 1
      WHERE id = true
      RETURNING next_no - 1 INTO assigned_no;
      NEW.member_no := COALESCE(assigned_no, 1);
    END IF;

    IF NULLIF(TRIM(COALESCE(NEW.nickname, '')), '') IS NULL THEN
      SELECT email INTO mail
      FROM auth.users
      WHERE id = NEW.id;
      NEW.nickname := COALESCE(
        NULLIF(SPLIT_PART(COALESCE(mail, ''), '@', 1), ''),
        '會員'
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND public.is_admin() THEN
    RETURN NEW;
  END IF;

  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.role IS DISTINCT FROM OLD.role
     OR NEW.member_no IS DISTINCT FROM OLD.member_no
     OR NEW.created_at IS DISTINCT FROM OLD.created_at
  THEN
    RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
  END IF;

  IF (NEW.growth_points IS DISTINCT FROM OLD.growth_points
      OR NEW.growth_level IS DISTINCT FROM OLD.growth_level)
     AND current_user <> 'postgres'
  THEN
    RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_profiles_member_no ON public.profiles;
CREATE TRIGGER trg_profiles_member_no
BEFORE INSERT ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.assign_member_no_and_nickname();

DROP TRIGGER IF EXISTS trg_protect_profile_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_fields
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.protect_profile_fields();

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_no_counter ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS profile_admin_all ON public.profiles;
CREATE POLICY profile_admin_all ON public.profiles
  FOR ALL TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS profile_self_read ON public.profiles;
CREATE POLICY profile_self_read ON public.profiles
  FOR SELECT TO authenticated
  USING (id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS profile_self_update ON public.profiles;
CREATE POLICY profile_self_update ON public.profiles
  FOR UPDATE TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid() AND role = 'visitor');

REVOKE ALL ON TABLE public.profiles FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, UPDATE ON TABLE public.profiles TO authenticated;
GRANT ALL ON TABLE public.profiles TO service_role;

REVOKE ALL ON TABLE public.member_no_counter FROM PUBLIC, anon, authenticated, service_role;
GRANT ALL ON TABLE public.member_no_counter TO service_role;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.assign_member_no_and_nickname() FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.protect_profile_fields() FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
