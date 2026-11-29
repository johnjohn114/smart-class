-- Disposable regression fixture for the competition registration serialization migration.
-- Run as postgres in a fresh PostgreSQL 17 database from the repository root.
-- This file never connects to hosted Supabase.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY,email text);
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;

CREATE TABLE public.profiles(
  id uuid PRIMARY KEY REFERENCES auth.users(id),
  role text NOT NULL DEFAULT 'member',
  member_no integer,
  nickname text
);
CREATE TABLE public.competitions(
  id uuid PRIMARY KEY,
  name text NOT NULL,
  published boolean NOT NULL DEFAULT true,
  registration_deadline timestamptz,
  registration_capacity integer,
  registration_approval boolean NOT NULL DEFAULT false,
  waitlist_enabled boolean NOT NULL DEFAULT true
);
CREATE TABLE public.competition_registrations(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES public.competitions(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  member_no integer,
  nickname text,
  email text,
  note text,
  status text NOT NULL DEFAULT 'active',
  custom_fields jsonb NOT NULL DEFAULT '{}'::jsonb,
  cancelled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(competition_id,user_id)
);
CREATE TABLE public.competition_waitlist(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  competition_id uuid NOT NULL REFERENCES public.competitions(id),
  user_id uuid NOT NULL REFERENCES auth.users(id),
  member_no integer,
  nickname text,
  email text,
  note text,
  position integer NOT NULL,
  status text NOT NULL DEFAULT 'waiting'
    CHECK(status IN ('waiting','promoted','cancelled')),
  created_at timestamptz NOT NULL DEFAULT now(),
  promoted_at timestamptz,
  UNIQUE(competition_id,user_id)
);

-- The migration replaces this trigger function with the serialized version.
CREATE OR REPLACE FUNCTION public.check_competition_registration_rules()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$ BEGIN RETURN NEW; END $$;
CREATE TRIGGER competition_registration_rules
BEFORE INSERT OR UPDATE ON public.competition_registrations
FOR EACH ROW EXECUTE FUNCTION public.check_competition_registration_rules();

\ir ../../migrations/202611290001_competition_registration_capacity_serialization.sql

INSERT INTO auth.users(id,email) VALUES
 ('00000000-0000-4000-8000-000000000001','member1@example.test'),
 ('00000000-0000-4000-8000-000000000002','member2@example.test'),
 ('00000000-0000-4000-8000-000000000003','admin@example.test'),
 ('00000000-0000-4000-8000-000000000004','member4@example.test');
INSERT INTO public.profiles(id,role,member_no,nickname) VALUES
 ('00000000-0000-4000-8000-000000000001','member',1,'會員一'),
 ('00000000-0000-4000-8000-000000000002','member',2,'會員二'),
 ('00000000-0000-4000-8000-000000000003','admin',3,'管理員'),
 ('00000000-0000-4000-8000-000000000004','member',4,'會員四');

-- Capacity enforcement, approval status, and cancellation seat release.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval)
VALUES('10000000-0000-4000-8000-000000000001','容量測試',1,false);
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',false);
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','active');
DO $capacity_reject$
BEGIN
  BEGIN
    INSERT INTO public.competition_registrations(competition_id,user_id,status)
    VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','active');
    RAISE EXCEPTION 'expected capacity rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected capacity rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%名額已滿%' THEN RAISE; END IF;
  END;
END
$capacity_reject$;
UPDATE public.competition_registrations
SET status='cancelled',cancelled_at=now()
WHERE competition_id='10000000-0000-4000-8000-000000000001'
  AND user_id='00000000-0000-4000-8000-000000000001';
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES('10000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','active');
DO $approved_status$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000001'
        AND user_id='00000000-0000-4000-8000-000000000002') <> 'approved' THEN
    RAISE EXCEPTION 'registration trigger did not return approved status';
  END IF;
END
$approved_status$;

-- Approval mode still returns pending, and the deadline is enforced.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval,registration_deadline)
VALUES('10000000-0000-4000-8000-000000000002','審核測試',3,true,now()+interval '1 day');
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000004','active');
DO $pending_status$
BEGIN
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000002'
        AND user_id='00000000-0000-4000-8000-000000000004') <> 'pending' THEN
    RAISE EXCEPTION 'registration trigger did not return pending status';
  END IF;
END
$pending_status$;
UPDATE public.competitions SET registration_deadline=now()-interval '1 second'
WHERE id='10000000-0000-4000-8000-000000000002';
DO $deadline_reject$
BEGIN
  BEGIN
    INSERT INTO public.competition_registrations(competition_id,user_id,status)
    VALUES('10000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','active');
    RAISE EXCEPTION 'expected deadline rejection';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='expected deadline rejection' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%報名已截止%' THEN RAISE; END IF;
  END;
END
$deadline_reject$;

-- Waitlist idempotency, cancelled-row reactivation, promotion and trigger status.
INSERT INTO public.competitions(id,name,registration_capacity,registration_approval)
VALUES('10000000-0000-4000-8000-000000000003','候補測試',1,false);
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES('10000000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','active');
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',false);
DO $waitlist_flow$
DECLARE first_join jsonb; second_join jsonb; wait_id uuid;
BEGIN
  first_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003',NULL);
  second_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003',NULL);
  IF coalesce((first_join->>'position')::integer,0)<>1
     OR coalesce((second_join->>'already')::boolean,false) IS NOT TRUE THEN
    RAISE EXCEPTION 'waitlist join is not idempotent or position is incorrect';
  END IF;
  wait_id:=(first_join->>'waitlist_id')::uuid;
  UPDATE public.competition_waitlist SET status='cancelled'
  WHERE id=wait_id;
  second_join:=public.join_competition_waitlist('10000000-0000-4000-8000-000000000003','重新加入');
  IF (second_join->>'status')<>'waiting'
     OR (SELECT note FROM public.competition_waitlist WHERE id=wait_id)<>'重新加入' THEN
    RAISE EXCEPTION 'cancelled waitlist entry did not reactivate';
  END IF;
  UPDATE public.competition_registrations SET status='cancelled'
  WHERE competition_id='10000000-0000-4000-8000-000000000003'
    AND user_id='00000000-0000-4000-8000-000000000001';
  PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000003',true);
  first_join:=public.admin_promote_competition_waitlist(wait_id);
  IF (first_join->>'status')<>'approved' THEN
    RAISE EXCEPTION 'promotion did not return trigger-normalized approved status';
  END IF;
  IF (SELECT status FROM public.competition_waitlist WHERE id=wait_id)<>'promoted' THEN
    RAISE EXCEPTION 'waitlist row was not marked promoted';
  END IF;
  IF (SELECT status FROM public.competition_registrations
      WHERE competition_id='10000000-0000-4000-8000-000000000003'
        AND user_id='00000000-0000-4000-8000-000000000002')<>'approved' THEN
    RAISE EXCEPTION 'promoted registration was not approved';
  END IF;
END
$waitlist_flow$;

-- Unlimited competitions do not get a false full-capacity rejection.
INSERT INTO public.competitions(id,name,registration_capacity)
VALUES('10000000-0000-4000-8000-000000000004','不限名額',NULL);
INSERT INTO public.competition_registrations(competition_id,user_id,status)
VALUES('10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','active'),
      ('10000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000002','active');

\echo 'PASS: competition registration capacity, approval, cancellation, waitlist, promotion and deadline regression checks'
