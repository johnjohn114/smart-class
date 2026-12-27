-- Isolated execution of exact Production admin video RPC bodies.
-- Minimal fixture relations are used; never run this test against Production.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE TABLE public.profiles(id uuid PRIMARY KEY, role text NOT NULL);
CREATE TABLE public.videos(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  youtube_url text NOT NULL,
  youtube_id text NOT NULL,
  thumbnail_url text,
  category text NOT NULL DEFAULT '其他',
  featured boolean NOT NULL DEFAULT false,
  published boolean NOT NULL DEFAULT true,
  sort_order integer NOT NULL DEFAULT 0,
  published_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.profiles(id,role) VALUES
 ('40000000-0000-4000-8000-000000000001','admin'),
 ('40000000-0000-4000-8000-000000000002','member');

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE AS $auth$
 SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$auth$;

-- Exact Production helper body.
CREATE OR REPLACE FUNCTION public.is_admin_user()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
 SELECT EXISTS(SELECT 1 FROM public.profiles WHERE id=auth.uid() AND role='admin')
$function$;

-- Exact Production admin_upsert_video body.
CREATE OR REPLACE FUNCTION public.admin_upsert_video(p_video jsonb)
RETURNS videos LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE r public.videos;
BEGIN
  IF NOT public.is_admin_user() THEN RAISE EXCEPTION 'not authorized'; END IF;
  IF nullif(trim(p_video->>'title'),'') IS NULL THEN RAISE EXCEPTION '影片標題不能為空'; END IF;
  IF nullif(trim(p_video->>'youtube_id'),'') IS NULL THEN RAISE EXCEPTION 'YouTube 影片 ID 不能為空'; END IF;
  IF nullif(trim(p_video->>'youtube_url'),'') IS NULL THEN RAISE EXCEPTION 'YouTube 網址不能為空'; END IF;
  IF (p_video->>'id') IS NOT NULL AND nullif(p_video->>'id','') IS NOT NULL THEN
    UPDATE public.videos SET
      title=trim(p_video->>'title'), description=coalesce(p_video->>'description',''),
      youtube_url=trim(p_video->>'youtube_url'), youtube_id=trim(p_video->>'youtube_id'),
      thumbnail_url=coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'),
      category=coalesce(nullif(trim(p_video->>'category'),''),'其他'),
      featured=coalesce((p_video->>'featured')::boolean,false), published=coalesce((p_video->>'published')::boolean,true),
      sort_order=coalesce((p_video->>'sort_order')::integer,0),
      published_at=coalesce(nullif(p_video->>'published_at','')::timestamptz,now()), updated_at=now()
    WHERE id=(p_video->>'id')::uuid RETURNING * INTO r;
    IF r.id IS NULL THEN RAISE EXCEPTION '找不到影片'; END IF;
  ELSE
    INSERT INTO public.videos(title,description,youtube_url,youtube_id,thumbnail_url,category,featured,published,sort_order,published_at)
    VALUES(trim(p_video->>'title'),coalesce(p_video->>'description',''),trim(p_video->>'youtube_url'),trim(p_video->>'youtube_id'),
      coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'),
      coalesce(nullif(trim(p_video->>'category'),''),'其他'),coalesce((p_video->>'featured')::boolean,false),
      coalesce((p_video->>'published')::boolean,true),coalesce((p_video->>'sort_order')::integer,0),
      coalesce(nullif(p_video->>'published_at','')::timestamptz,now())) RETURNING * INTO r;
  END IF;
  RETURN r;
END;
$function$;

-- Exact Production admin_delete_video body.
CREATE OR REPLACE FUNCTION public.admin_delete_video(p_video_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
BEGIN
  IF NOT public.is_admin_user() THEN RAISE EXCEPTION 'not authorized'; END IF;
  DELETE FROM public.videos WHERE id=p_video_id;
  RETURN FOUND;
END;
$function$;

GRANT USAGE ON SCHEMA auth TO anon, authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.is_admin_user() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_upsert_video(jsonb), public.admin_delete_video(uuid) TO PUBLIC;

-- Anonymous caller denied before any video data is changed.
SET ROLE anon;
DO $anon$
BEGIN
  BEGIN
    PERFORM public.admin_upsert_video('{"title":"bad","youtube_id":"abc","youtube_url":"https://youtube.com/watch?v=abc"}');
    RAISE EXCEPTION 'anon unexpectedly upserted a video';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='anon unexpectedly upserted a video' THEN RAISE; END IF;
  END;
END
$anon$;
RESET ROLE;

-- Ordinary member denied.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000002',false);
DO $member$
BEGIN
  BEGIN
    PERFORM public.admin_delete_video('50000000-0000-4000-8000-000000000001');
    RAISE EXCEPTION 'member unexpectedly deleted a video';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='member unexpectedly deleted a video' THEN RAISE; END IF;
  END;
END
$member$;
RESET ROLE;

-- Admin can create and delete a video.
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000001',false);
DO $admin$
DECLARE v public.videos;
BEGIN
  v:=public.admin_upsert_video('{"title":"CI test","youtube_id":"test123","youtube_url":"https://youtube.com/watch?v=test123"}');
  IF v.id IS NULL THEN RAISE EXCEPTION 'admin video insert failed'; END IF;
  IF NOT public.admin_delete_video(v.id) THEN RAISE EXCEPTION 'admin video delete failed'; END IF;
END
$admin$;
RESET ROLE;

SELECT 'PASS: exact Production admin video RPC bodies enforce admin-only writes' AS result;
