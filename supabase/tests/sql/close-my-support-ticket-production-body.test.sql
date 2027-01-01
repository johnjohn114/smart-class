-- Isolated execution of the exact current Production function body.
-- Uses fixture table/auth.uid only; never run this file against Production.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE TABLE public.support_tickets (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL,
  status text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.support_tickets(id,user_id,status) VALUES
 ('30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','open'),
 ('30000000-0000-4000-8000-000000000002','40000000-0000-4000-8000-000000000002','open');

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $auth$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$auth$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;

-- Body copied from pg_get_functiondef() in the linked Production project.
CREATE OR REPLACE FUNCTION public.close_my_support_ticket(p_ticket_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE public.support_tickets
     SET status='closed', updated_at=now()
   WHERE id=p_ticket_id
     AND user_id=auth.uid()
     AND status <> 'closed';
  RETURN FOUND;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.close_my_support_ticket(uuid) TO PUBLIC;

-- Anonymous execution is harmless: auth.uid() is NULL, so no user's ticket matches.
SET ROLE anon;
DO $anon$
BEGIN
  IF public.close_my_support_ticket('30000000-0000-4000-8000-000000000001') THEN
    RAISE EXCEPTION 'Anonymous caller unexpectedly closed a ticket';
  END IF;
END
$anon$;
RESET ROLE;

-- Authenticated member A may close A's ticket.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
DO $member_own$
BEGIN
  IF NOT public.close_my_support_ticket('30000000-0000-4000-8000-000000000001') THEN
    RAISE EXCEPTION 'Member could not close their own ticket';
  END IF;
END
$member_own$;
RESET ROLE;

-- Member A must not close member B's ticket.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
DO $member_other$
BEGIN
  IF public.close_my_support_ticket('30000000-0000-4000-8000-000000000002') THEN
    RAISE EXCEPTION 'Member closed another member ticket';
  END IF;
END
$member_other$;
RESET ROLE;

DO $final_state$
BEGIN
  IF (SELECT status FROM public.support_tickets WHERE id='30000000-0000-4000-8000-000000000001') <> 'closed' THEN
    RAISE EXCEPTION 'Own ticket should be closed';
  END IF;
  IF (SELECT status FROM public.support_tickets WHERE id='30000000-0000-4000-8000-000000000002') <> 'open' THEN
    RAISE EXCEPTION 'Other member ticket must remain open';
  END IF;
END
$final_state$;

SELECT 'PASS: exact Production close_my_support_ticket body isolates each member ticket' AS result;
