-- Keep visitor account activation flags aligned and enforce active-account access.
BEGIN;

UPDATE public.visitor_accounts
SET is_active = active
WHERE is_active IS DISTINCT FROM active;

-- Re-runnable guard: do not fail if this named constraint was already installed.
-- If the name exists with a different definition, stop rather than silently
-- accepting an unrelated constraint.
DO $constraint$
DECLARE
  existing_definition text;
BEGIN
  SELECT pg_catalog.pg_get_constraintdef(con.oid)
    INTO existing_definition
    FROM pg_catalog.pg_constraint AS con
   WHERE con.conrelid = 'public.visitor_accounts'::regclass
     AND con.conname = 'visitor_accounts_active_flags_match';

  IF existing_definition IS NULL THEN
    ALTER TABLE public.visitor_accounts
      ADD CONSTRAINT visitor_accounts_active_flags_match
      CHECK (active = is_active);
  ELSIF existing_definition NOT ILIKE '%CHECK ((active = is_active))%' THEN
    RAISE EXCEPTION
      'PRECONDITION_FAILED: visitor_accounts_active_flags_match exists with an unexpected definition: %',
      existing_definition;
  END IF;
END;
$constraint$;

CREATE OR REPLACE FUNCTION public.is_visitor_account_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT CASE
    WHEN (SELECT auth.uid()) IS NULL THEN false
    WHEN NOT EXISTS (
      SELECT 1 FROM public.profiles AS p
      WHERE p.id = (SELECT auth.uid())
    ) THEN false
    WHEN EXISTS (
      SELECT 1 FROM public.profiles AS p
      WHERE p.id = (SELECT auth.uid()) AND p.role = 'visitor'
    ) THEN EXISTS (
      SELECT 1 FROM public.visitor_accounts AS va
      WHERE va.id = (SELECT auth.uid())
        AND va.active IS TRUE
        AND va.is_active IS TRUE
    )
    ELSE true
  END;
$$;

REVOKE ALL ON FUNCTION public.is_visitor_account_active() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_visitor_account_active() TO authenticated;

-- Visitors may read their own account row, including disabled rows, so login can distinguish a disabled account from an RLS-hidden row.
DROP POLICY IF EXISTS visitor_self_read_active ON public.visitor_accounts;
CREATE POLICY visitor_self_read_active
  ON public.visitor_accounts
  FOR SELECT
  TO authenticated
  USING (id = (SELECT auth.uid()));

-- Restrictive policies are ANDed with each table's existing permissive policies.
-- This preserves existing ownership/admin rules while adding an active-account gate.
DO $$
DECLARE
  target record;
BEGIN
  FOR target IN
    SELECT DISTINCT c.relname AS table_name
    FROM pg_class AS c
    JOIN pg_namespace AS n ON n.oid = c.relnamespace
    JOIN information_schema.columns AS col
      ON col.table_schema = n.nspname
     AND col.table_name = c.relname
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND col.column_name = 'user_id'
      AND c.relrowsecurity IS TRUE
  LOOP
    EXECUTE format(
      'DROP POLICY IF EXISTS visitor_active_account_gate ON public.%I',
      target.table_name
    );
    EXECUTE format(
      'CREATE POLICY visitor_active_account_gate ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (public.is_visitor_account_active()) WITH CHECK (public.is_visitor_account_active())',
      target.table_name
    );
  END LOOP;
END;
$$;

DROP POLICY IF EXISTS visitor_active_account_gate ON public.profiles;
CREATE POLICY visitor_active_account_gate
  ON public.profiles
  AS RESTRICTIVE
  FOR ALL
  TO authenticated
  USING (public.is_visitor_account_active())
  WITH CHECK (public.is_visitor_account_active());

COMMIT;
