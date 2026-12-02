-- Fixtures for anon SECURITY DEFINER ACL migration test; disposable DB only.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

CREATE OR REPLACE FUNCTION public.admin_test_fixture()
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.admin_test_fixture() TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.complete_growth_task(p_task_code text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT true';
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text) TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path='' AS 'SELECT';
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.ensure_visitor_profile()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS 'BEGIN RETURN NEW; END';
GRANT EXECUTE ON FUNCTION public.ensure_visitor_profile() TO PUBLIC, anon, authenticated;
