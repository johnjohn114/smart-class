-- Allow an authenticated visitor to read only their own active account flags.
-- This is intentionally limited to the two status fields selected by app.js.
BEGIN;

DROP POLICY IF EXISTS visitor_self_read_active ON public.visitor_accounts;
CREATE POLICY visitor_self_read_active
  ON public.visitor_accounts
  FOR SELECT
  TO authenticated
  USING (
    id = (SELECT auth.uid())
    AND active IS TRUE
    AND is_active IS TRUE
  );

COMMIT;
