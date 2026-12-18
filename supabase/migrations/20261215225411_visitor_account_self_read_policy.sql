-- Allow an authenticated visitor to read their own visitor account row.
-- Keep disabled rows visible so app.js can distinguish disabled accounts from RLS-hidden rows.
-- The id predicate prevents visitors from reading another visitor's account.
BEGIN;

DROP POLICY IF EXISTS visitor_self_read_active ON public.visitor_accounts;
CREATE POLICY visitor_self_read_active
  ON public.visitor_accounts
  FOR SELECT
  TO authenticated
  USING (id = (SELECT auth.uid()));

COMMIT;
