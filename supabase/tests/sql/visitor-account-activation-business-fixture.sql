-- Business fixtures for end-to-end visitor RPC success-path coverage.
-- This file runs only in the disposable visitor_account_activation_test database.

ALTER TABLE public.profiles
  ADD COLUMN nickname text,
  ADD COLUMN member_no text,
  ADD COLUMN growth_points integer NOT NULL DEFAULT 20,
  ADD COLUMN growth_level text DEFAULT 'newbie';
UPDATE public.profiles
SET nickname = CASE WHEN role='visitor' THEN 'CI Visitor' ELSE role END,
    member_no = CASE WHEN role='visitor' THEN 'V-CI-001' ELSE role END,
    growth_points = 20,
    growth_level = 'newbie';

ALTER TABLE public.competitions
  ADD COLUMN published boolean DEFAULT true,
  ADD COLUMN checkin_enabled boolean DEFAULT false,
  ADD COLUMN checkin_code text,
  ADD COLUMN checkin_start_at timestamptz,
  ADD COLUMN checkin_end_at timestamptz,
  ADD COLUMN checkin_points integer DEFAULT 0,
  ADD COLUMN name text,
  ADD COLUMN waitlist_enabled boolean DEFAULT true,
  ADD COLUMN registration_deadline timestamptz,
  ADD COLUMN registration_capacity integer;

ALTER TABLE public.competition_registrations
  ADD COLUMN competition_id uuid,
  ADD COLUMN user_id uuid,
  ADD COLUMN status text,
  ADD COLUMN created_at timestamptz DEFAULT now();

ALTER TABLE public.competition_attendance
  ADD COLUMN competition_id uuid,
  ADD COLUMN registration_id uuid,
  ADD COLUMN user_id uuid,
  ADD COLUMN status text,
  ADD COLUMN checked_in_at timestamptz,
  ADD COLUMN points_awarded integer DEFAULT 0,
  ADD COLUMN completion_points_awarded integer DEFAULT 0,
  ADD COLUMN updated_at timestamptz;

ALTER TABLE public.support_tickets
  ADD COLUMN user_id uuid,
  ADD COLUMN status text,
  ADD COLUMN updated_at timestamptz;

ALTER TABLE public.growth_tasks
  ADD COLUMN code text,
  ADD COLUMN active boolean DEFAULT true,
  ADD COLUMN start_at timestamptz,
  ADD COLUMN end_at timestamptz,
  ADD COLUMN cycle_type text,
  ADD COLUMN task_type text,
  ADD COLUMN requirement_count integer,
  ADD COLUMN reward_points integer DEFAULT 0,
  ADD COLUMN title text;

ALTER TABLE public.products
  ADD COLUMN active boolean DEFAULT true,
  ADD COLUMN price numeric(12,2),
  ADD COLUMN name text;

ALTER TABLE public.orders
  ALTER COLUMN id SET DEFAULT gen_random_uuid();
ALTER TABLE public.orders
  ADD COLUMN user_id uuid,
  ADD COLUMN status text,
  ADD COLUMN payment_method text,
  ADD COLUMN total_amount numeric(12,2),
  ADD COLUMN note text,
  ADD COLUMN order_no text DEFAULT ('CI-' || substr(gen_random_uuid()::text,1,8));

ALTER TABLE public.coupons
  ALTER COLUMN id SET DEFAULT gen_random_uuid();
ALTER TABLE public.coupons
  ADD COLUMN user_id uuid,
  ADD COLUMN title text,
  ADD COLUMN description text,
  ADD COLUMN code text,
  ADD COLUMN discount numeric(12,2),
  ADD COLUMN expires_at timestamptz,
  ADD COLUMN used boolean NOT NULL DEFAULT false,
  ADD COLUMN used_at timestamptz;

CREATE TABLE public.order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL,
  product_id uuid NOT NULL,
  product_name text NOT NULL,
  unit_price numeric(12,2) NOT NULL,
  quantity integer NOT NULL,
  subtotal numeric(12,2) NOT NULL
);
ALTER TABLE public.competition_waitlist
  ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ADD COLUMN competition_id uuid,
  ADD COLUMN user_id uuid,
  ADD COLUMN member_no text,
  ADD COLUMN nickname text,
  ADD COLUMN email text,
  ADD COLUMN note text,
  ADD COLUMN position integer,
  ADD COLUMN status text DEFAULT 'waiting',
  ADD COLUMN created_at timestamptz DEFAULT now(),
  ADD COLUMN promoted_at timestamptz;
CREATE UNIQUE INDEX competition_waitlist_ci_unique
  ON public.competition_waitlist(competition_id,user_id);
CREATE TABLE public.growth_activity_days (
  user_id uuid NOT NULL,
  activity_date date NOT NULL,
  source text,
  UNIQUE (user_id,activity_date)
);
CREATE TABLE public.growth_levels (
  code text PRIMARY KEY,
  min_points integer NOT NULL
);
INSERT INTO public.growth_levels(code,min_points) VALUES ('newbie',0);
CREATE TABLE public.activity_badges (
  id uuid PRIMARY KEY,
  active boolean NOT NULL,
  requirement_type text NOT NULL,
  requirement_value integer NOT NULL
);
CREATE TABLE public.user_activity_badges (
  user_id uuid NOT NULL,
  badge_id uuid NOT NULL,
  UNIQUE (user_id,badge_id)
);
CREATE TABLE public.growth_user_tasks (
  user_id uuid NOT NULL,
  task_id uuid NOT NULL,
  cycle_key text NOT NULL,
  progress integer NOT NULL,
  completed_at timestamptz,
  PRIMARY KEY (user_id,task_id,cycle_key)
);
ALTER TABLE public.growth_rewards
  ADD COLUMN enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN available_from timestamptz,
  ADD COLUMN available_until timestamptz,
  ADD COLUMN point_cost integer NOT NULL DEFAULT 0,
  ADD COLUMN min_level text,
  ADD COLUMN required_achievement_id uuid,
  ADD COLUMN user_limit integer,
  ADD COLUMN total_limit integer,
  ADD COLUMN redeemed_count integer DEFAULT 0,
  ADD COLUMN code text,
  ADD COLUMN coupon_expires_days integer,
  ADD COLUMN coupon_title text,
  ADD COLUMN title text,
  ADD COLUMN coupon_description text,
  ADD COLUMN description text,
  ADD COLUMN coupon_discount numeric(12,2),
  ADD COLUMN category text,
  ADD COLUMN updated_at timestamptz;
CREATE TABLE public.growth_user_achievements (
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  PRIMARY KEY (user_id,achievement_id)
);
CREATE TABLE public.growth_reward_redemptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reward_id uuid NOT NULL,
  user_id uuid NOT NULL,
  point_cost integer NOT NULL,
  status text NOT NULL,
  coupon_id uuid
);
CREATE TABLE public.growth_point_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  amount integer NOT NULL,
  reason text,
  source_type text
);
CREATE TABLE public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  title text NOT NULL,
  content text NOT NULL,
  type text NOT NULL
);
CREATE TABLE auth.users (
  id uuid PRIMARY KEY,
  email text
);
INSERT INTO auth.users(id,email) VALUES
 ('11111111-1111-4111-8111-111111111111','visitor@example.test'),
 ('22222222-2222-4222-8222-222222222222','member@example.test');

CREATE OR REPLACE FUNCTION public.check_growth_achievements(p_user_id uuid)
RETURNS integer LANGUAGE sql STABLE
AS $$ SELECT 0 $$;

CREATE OR REPLACE FUNCTION public.award_growth_points(
  p_user_id uuid,
  p_amount integer,
  p_reason text,
  p_source_type text,
  p_source_id text,
  p_idempotency_key text,
  p_admin_user_id uuid
)
RETURNS void LANGUAGE plpgsql
AS $$
BEGIN
  UPDATE public.profiles
  SET growth_points = coalesce(growth_points,0) + p_amount
  WHERE id = p_user_id;
END;
$$;

INSERT INTO public.competitions(
  id,published,checkin_enabled,checkin_code,checkin_start_at,
  checkin_end_at,checkin_points,name,waitlist_enabled,
  registration_deadline,registration_capacity
) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,true,'CI-CHECKIN',
  now()-interval '1 hour',now()+interval '1 hour',2,'CI Check-in',true,
  now()+interval '1 day',10),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true,false,NULL,NULL,NULL,0,
  'CI Waitlist',true,now()+interval '1 day',1);

INSERT INTO public.competition_registrations(id,competition_id,user_id,status)
VALUES
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  '11111111-1111-4111-8111-111111111111','approved'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  '22222222-2222-4222-8222-222222222222','approved');

INSERT INTO public.support_tickets(id,user_id,status)
VALUES
 ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
  '11111111-1111-4111-8111-111111111111','open'),
 ('ffffffff-ffff-4fff-8fff-ffffffffffff',
  '22222222-2222-4222-8222-222222222222','open');

INSERT INTO public.products(id,active,price,name)
VALUES ('99999999-9999-4999-8999-999999999999',true,12.50,'CI Product');

INSERT INTO public.growth_tasks(
  id,code,active,cycle_type,task_type,requirement_count,reward_points,title
) VALUES (
 '88888888-8888-4888-8888-888888888888','ci-profile-complete',true,
 'one_time','profile_complete',1,0,'CI Profile Complete'
);

INSERT INTO public.growth_rewards(
  id,enabled,point_cost,user_limit,total_limit,redeemed_count,code,
  coupon_expires_days,coupon_title,title,coupon_description,description,
  coupon_discount,category
) VALUES (
 '77777777-7777-4777-8777-777777777777',true,5,1,10,0,'CI-REWARD',
  30,'CI Coupon','CI Reward','CI coupon description',
  'CI reward description',10,'test'
);

INSERT INTO public.activity_badges(id,active,requirement_type,requirement_value)
VALUES ('66666666-6666-4666-8666-666666666666',true,'first_activity',1);

-- Coupon used by the successful coupon-consumption RPC test.
INSERT INTO public.coupons(id,user_id,title,description,code,discount,used)
VALUES (
 '55555555-5555-4555-8555-555555555555',
 '11111111-1111-4111-8111-111111111111',
 'CI Coupon To Use','Disposable integration fixture',
 'CI-USE-COUPON',5,false
);
