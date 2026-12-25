\set ON_ERROR_STOP on

-- Run after app-releases-acl-setup.sql and the candidate migration.
DO $acl$
DECLARE
  role_name text;
  privilege_name text;
  allowed boolean;
BEGIN
  FOREACH role_name IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOREACH privilege_name IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE'] LOOP
      allowed := has_table_privilege(role_name, 'public.app_releases', privilege_name);
      IF NOT allowed THEN
        RAISE EXCEPTION 'FAIL: % should retain % on app_releases', role_name, privilege_name;
      END IF;
    END LOOP;

    FOREACH privilege_name IN ARRAY ARRAY['TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
      allowed := has_table_privilege(role_name, 'public.app_releases', privilege_name);
      IF allowed THEN
        RAISE EXCEPTION 'FAIL: % unexpectedly retains % on app_releases', role_name, privilege_name;
      END IF;
    END LOOP;
  END LOOP;

  FOREACH privilege_name IN ARRAY ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] LOOP
    IF has_table_privilege('public', 'public.app_releases', privilege_name) THEN
      RAISE EXCEPTION 'FAIL: PUBLIC unexpectedly retains % on app_releases', privilege_name;
    END IF;
  END LOOP;
END
$acl$;

-- anon can read published releases only and cannot write.
SET ROLE anon;
SELECT set_config('request.jwt.claim.sub', '', false);
DO $anon$
DECLARE
  visible_count integer;
BEGIN
  SELECT count(*) INTO visible_count FROM public.app_releases;
  IF visible_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: anon should see exactly one published release, saw %', visible_count;
  END IF;
  IF has_table_privilege(current_user, 'public.app_releases', 'INSERT')
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FAIL: anon should retain table INSERT privilege for explicit RLS-denial testing';
  END IF;
  BEGIN
    INSERT INTO public.app_releases (version_code, version_name, apk_url)
    VALUES (101, 'Anon forbidden', 'https://example.invalid/anon.apk');
    RAISE EXCEPTION 'FAIL: anon unexpectedly inserted a release';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$anon$;
RESET ROLE;

-- A normal authenticated member sees only published rows and cannot write.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', false);
DO $member$
DECLARE
  visible_count integer;
BEGIN
  SELECT count(*) INTO visible_count FROM public.app_releases;
  IF visible_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: non-admin should see exactly one published release, saw %', visible_count;
  END IF;
  BEGIN
    INSERT INTO public.app_releases (version_code, version_name, apk_url)
    VALUES (102, 'Member forbidden', 'https://example.invalid/member.apk');
    RAISE EXCEPTION 'FAIL: non-admin unexpectedly inserted a release';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    UPDATE public.app_releases SET version_name = 'Member changed'
     WHERE version_code = 100;
    RAISE EXCEPTION 'FAIL: non-admin unexpectedly updated a release';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    DELETE FROM public.app_releases WHERE version_code = 100;
    RAISE EXCEPTION 'FAIL: non-admin unexpectedly deleted a release';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$member$;
RESET ROLE;

-- Admin retains the existing admin REST workflow.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', false);
DO $admin$
DECLARE
  visible_count integer;
BEGIN
  SELECT count(*) INTO visible_count FROM public.app_releases;
  IF visible_count <> 2 THEN
    RAISE EXCEPTION 'FAIL: admin should see both published and draft releases, saw %', visible_count;
  END IF;

  INSERT INTO public.app_releases (version_code, version_name, apk_url, published, created_by)
  VALUES (103, 'Admin inserted', 'https://example.invalid/admin.apk', false,
          '00000000-0000-4000-8000-000000000001');

  UPDATE public.app_releases
     SET version_name = 'Admin updated'
   WHERE version_code = 103;

  DELETE FROM public.app_releases WHERE version_code = 103;
END
$admin$;
RESET ROLE;

-- Explicitly prove the client roles cannot TRUNCATE even outside RLS.
DO $truncate$
BEGIN
  IF has_table_privilege('anon', 'public.app_releases', 'TRUNCATE')
     OR has_table_privilege('authenticated', 'public.app_releases', 'TRUNCATE') THEN
    RAISE EXCEPTION 'FAIL: client role has TRUNCATE';
  END IF;
END
$truncate$;

SELECT 'PASS: app_releases ACL and RLS regression tests' AS result;
