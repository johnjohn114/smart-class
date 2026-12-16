-- Foundational public application schema baseline.
-- Reconstructed from the 2026-11-08 catalog snapshot and reconciled against
-- the read-only Production catalog on 2026-12-13.
-- Schema only: no Production user rows, secrets, or live sequence values.
-- Supabase-managed auth.users, auth.uid(), and API roles are prerequisites.
BEGIN;

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;
GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;
CREATE SEQUENCE IF NOT EXISTS public.member_no_seq
  AS bigint INCREMENT BY 1 MINVALUE 1 MAXVALUE 9223372036854775807
  START WITH 1 CACHE 1 NO CYCLE;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Base tables ordered by the Production foreign-key dependency graph.
CREATE TABLE public.activity_badges (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  code text NOT NULL,
  title text NOT NULL,
  description text,
  icon text DEFAULT '🏅'::text NOT NULL,
  requirement_type text NOT NULL,
  requirement_value integer DEFAULT 1 NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT activity_badges_code_key UNIQUE (code),
  CONSTRAINT activity_badges_pkey PRIMARY KEY (id),
  CONSTRAINT activity_badges_requirement_type_check CHECK (requirement_type = ANY (ARRAY['first_activity'::text, 'activity_count'::text, 'total_points'::text, 'perfect_attendance'::text]))
);

CREATE TABLE public.ai_announcement_generations (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  topic text NOT NULL,
  event_info text,
  audience text,
  important_notes text,
  style text DEFAULT '活潑'::text NOT NULL,
  generated_title text,
  generated_summary text,
  generated_content text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT ai_announcement_generations_pkey PRIMARY KEY (id),
  CONSTRAINT ai_announcement_generations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.announcements (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  content text NOT NULL,
  date date DEFAULT CURRENT_DATE,
  published boolean DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  category text DEFAULT '最新消息'::text NOT NULL,
  pinned boolean DEFAULT false NOT NULL,
  published_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  link_url text,
  link_label text,
  popup_enabled boolean DEFAULT false NOT NULL,
  popup_mode text DEFAULT 'once'::text NOT NULL,
  popup_start_at timestamp with time zone,
  popup_end_at timestamp with time zone,
  push_enabled boolean DEFAULT false NOT NULL,
  push_sent_at timestamp with time zone,
  event_date date,
  event_end_date date,
  event_date_source text,
  event_date_confirmed boolean DEFAULT false NOT NULL,
  CONSTRAINT announcements_event_date_range_check CHECK (event_end_date IS NULL OR event_date IS NULL OR event_end_date >= event_date),
  CONSTRAINT announcements_event_date_source_check CHECK (event_date_source IS NULL OR (event_date_source = ANY (ARRAY['manual'::text, 'auto'::text]))),
  CONSTRAINT announcements_pkey PRIMARY KEY (id),
  CONSTRAINT announcements_popup_mode_check CHECK (popup_mode = ANY (ARRAY['once'::text, 'every_visit'::text]))
);

CREATE TABLE public.app_releases (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  version_code integer NOT NULL,
  version_name text NOT NULL,
  release_notes text DEFAULT ''::text NOT NULL,
  apk_url text NOT NULL,
  published boolean DEFAULT false NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  published_at timestamp with time zone,
  created_by uuid,
  CONSTRAINT app_releases_created_by_fkey FOREIGN KEY (created_by) REFERENCES auth.users(id),
  CONSTRAINT app_releases_pkey PRIMARY KEY (id),
  CONSTRAINT app_releases_version_code_check CHECK (version_code > 0),
  CONSTRAINT app_releases_version_code_key UNIQUE (version_code)
);

CREATE TABLE public.competition_categories (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  sort_order integer DEFAULT 100 NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  parent_category text,
  CONSTRAINT competition_categories_name_key UNIQUE (name),
  CONSTRAINT competition_categories_pkey PRIMARY KEY (id)
);

CREATE TABLE public.competitions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  category text DEFAULT 'Minecraft'::text NOT NULL,
  event_date date,
  description text,
  published boolean DEFAULT false NOT NULL,
  published_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  registration_deadline timestamp with time zone,
  registration_capacity integer,
  registration_approval boolean DEFAULT false NOT NULL,
  registration_fields jsonb DEFAULT '[]'::jsonb NOT NULL,
  checkin_enabled boolean DEFAULT false NOT NULL,
  checkin_code text,
  checkin_start_at timestamp with time zone,
  checkin_end_at timestamp with time zone,
  checkin_points integer DEFAULT 10 NOT NULL,
  waitlist_enabled boolean DEFAULT true NOT NULL,
  completion_points integer DEFAULT 20 NOT NULL,
  settled_at timestamp with time zone,
  CONSTRAINT competitions_pkey PRIMARY KEY (id)
);

CREATE TABLE public.device_push_tokens (
  id bigint GENERATED BY DEFAULT AS IDENTITY NOT NULL,
  user_id uuid DEFAULT auth.uid() NOT NULL,
  token text NOT NULL,
  platform text DEFAULT 'android'::text NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT device_push_tokens_pkey PRIMARY KEY (id),
  CONSTRAINT device_push_tokens_platform_check CHECK (platform = 'android'::text),
  CONSTRAINT device_push_tokens_token_key UNIQUE (token),
  CONSTRAINT device_push_tokens_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.download_files (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text,
  file_name text,
  file_url text,
  published boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  storage_provider text DEFAULT 'supabase'::text NOT NULL,
  object_key text,
  file_size bigint,
  mime_type text,
  version text,
  download_count bigint DEFAULT 0 NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT download_files_pkey PRIMARY KEY (id),
  CONSTRAINT download_files_storage_provider_check CHECK (storage_provider = ANY (ARRAY['supabase'::text, 'r2'::text, 'github'::text]))
);

CREATE TABLE public.forms (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text,
  published boolean DEFAULT false NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT forms_pkey PRIMARY KEY (id)
);

CREATE TABLE public.growth_achievements (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  code text NOT NULL,
  title text NOT NULL,
  description text,
  achievement_type text NOT NULL,
  requirement_count integer DEFAULT 1 NOT NULL,
  reward_points integer DEFAULT 0 NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  icon text DEFAULT '🏆'::text NOT NULL,
  rarity text DEFAULT 'common'::text NOT NULL,
  hidden boolean DEFAULT false NOT NULL,
  CONSTRAINT growth_achievements_achievement_type_check CHECK (achievement_type = ANY (ARRAY['registration_count'::text, 'result_place'::text, 'points'::text, 'active_days'::text, 'login_streak'::text, 'registration_streak'::text, 'night_visit'::text, 'weekend_visit'::text])),
  CONSTRAINT growth_achievements_code_key UNIQUE (code),
  CONSTRAINT growth_achievements_pkey PRIMARY KEY (id),
  CONSTRAINT growth_achievements_rarity_check CHECK (rarity = ANY (ARRAY['common'::text, 'rare'::text, 'epic'::text, 'legendary'::text])),
  CONSTRAINT growth_achievements_requirement_count_check CHECK (requirement_count > 0),
  CONSTRAINT growth_achievements_reward_points_check CHECK (reward_points >= 0)
);

CREATE TABLE public.growth_activity_days (
  user_id uuid NOT NULL,
  activity_date date NOT NULL,
  source text DEFAULT 'visit'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT growth_activity_days_pkey PRIMARY KEY (user_id, activity_date),
  CONSTRAINT growth_activity_days_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_levels (
  code text NOT NULL,
  name text NOT NULL,
  min_points integer DEFAULT 0 NOT NULL,
  icon text DEFAULT '⭐'::text NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  CONSTRAINT growth_levels_min_points_check CHECK (min_points >= 0),
  CONSTRAINT growth_levels_pkey PRIMARY KEY (code)
);

CREATE TABLE public.growth_point_transactions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  amount integer NOT NULL,
  reason text NOT NULL,
  source_type text DEFAULT 'manual'::text NOT NULL,
  source_id text,
  source_key text,
  admin_user_id uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT growth_point_transactions_admin_user_id_fkey FOREIGN KEY (admin_user_id) REFERENCES auth.users(id) ON DELETE SET NULL,
  CONSTRAINT growth_point_transactions_amount_check CHECK (amount <> 0),
  CONSTRAINT growth_point_transactions_pkey PRIMARY KEY (id),
  CONSTRAINT growth_point_transactions_source_key_key UNIQUE (source_key),
  CONSTRAINT growth_point_transactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_reset_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  reset_by uuid,
  reset_no integer NOT NULL,
  reason text DEFAULT '管理員手動重置'::text NOT NULL,
  before_points integer DEFAULT 0 NOT NULL,
  after_points integer DEFAULT 0 NOT NULL,
  before_level text DEFAULT 'newbie'::text NOT NULL,
  after_level text DEFAULT 'newbie'::text NOT NULL,
  before_active_days integer DEFAULT 0 NOT NULL,
  before_login_streak integer DEFAULT 0 NOT NULL,
  before_completed_tasks integer DEFAULT 0 NOT NULL,
  before_achievements integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT growth_reset_history_pkey PRIMARY KEY (id),
  CONSTRAINT growth_reset_history_reset_by_fkey FOREIGN KEY (reset_by) REFERENCES auth.users(id) ON DELETE SET NULL,
  CONSTRAINT growth_reset_history_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_tasks (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  code text NOT NULL,
  title text NOT NULL,
  description text,
  task_type text NOT NULL,
  requirement_count integer DEFAULT 1 NOT NULL,
  reward_points integer DEFAULT 0 NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  cycle_type text DEFAULT 'one_time'::text NOT NULL,
  start_at timestamp with time zone,
  end_at timestamp with time zone,
  CONSTRAINT growth_tasks_code_key UNIQUE (code),
  CONSTRAINT growth_tasks_cycle_type_check CHECK (cycle_type = ANY (ARRAY['one_time'::text, 'daily'::text, 'weekly'::text])),
  CONSTRAINT growth_tasks_pkey PRIMARY KEY (id),
  CONSTRAINT growth_tasks_requirement_count_check CHECK (requirement_count > 0),
  CONSTRAINT growth_tasks_reward_points_check CHECK (reward_points >= 0),
  CONSTRAINT growth_tasks_task_type_check CHECK (task_type = ANY (ARRAY['profile_complete'::text, 'first_registration'::text, 'first_result'::text, 'registration_count'::text, 'result_count'::text]))
);

CREATE TABLE public.member_no_counter (
  id boolean DEFAULT true NOT NULL,
  next_no integer NOT NULL,
  compacted boolean DEFAULT false NOT NULL,
  repair_version integer DEFAULT 0 NOT NULL,
  CONSTRAINT member_no_counter_id_check CHECK (id = true),
  CONSTRAINT member_no_counter_pkey PRIMARY KEY (id)
);

CREATE TABLE public.orders (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  order_no text DEFAULT ((('ORD-'::text || to_char(now(), 'YYYYMMDDHH24MISS'::text)) || '-'::text) || upper(substr(replace((gen_random_uuid())::text, '-'::text, ''::text), 1, 6))) NOT NULL,
  user_id uuid NOT NULL,
  status text DEFAULT 'pending_payment'::text NOT NULL,
  payment_method text DEFAULT 'cash'::text NOT NULL,
  total_amount numeric(12,2) DEFAULT 0 NOT NULL,
  note text,
  paid_at timestamp with time zone,
  completed_at timestamp with time zone,
  cancelled_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT orders_order_no_key UNIQUE (order_no),
  CONSTRAINT orders_payment_method_check CHECK (payment_method = 'cash'::text),
  CONSTRAINT orders_pkey PRIMARY KEY (id),
  CONSTRAINT orders_status_check CHECK (status = ANY (ARRAY['pending_payment'::text, 'paid'::text, 'completed'::text, 'cancelled'::text])),
  CONSTRAINT orders_total_amount_check CHECK (total_amount >= 0::numeric),
  CONSTRAINT orders_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.products (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  category text,
  price numeric(12,2) DEFAULT 0 NOT NULL,
  image_url text,
  description text,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT products_pkey PRIMARY KEY (id),
  CONSTRAINT products_price_check CHECK (price >= 0::numeric)
);

CREATE TABLE public.profiles (
  id uuid NOT NULL,
  role text DEFAULT 'visitor'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  nickname text,
  member_no integer,
  growth_points integer DEFAULT 0 NOT NULL,
  growth_level text DEFAULT 'newbie'::text NOT NULL,
  CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE,
  CONSTRAINT profiles_pkey PRIMARY KEY (id),
  CONSTRAINT profiles_role_check CHECK (role = ANY (ARRAY['admin'::text, 'visitor'::text]))
);

CREATE TABLE public.quick_links (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  name text NOT NULL,
  url text NOT NULL,
  icon text,
  sort_order integer DEFAULT 1 NOT NULL,
  visible boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT quick_links_pkey PRIMARY KEY (id)
);

CREATE TABLE public.site_settings (
  id integer DEFAULT 1 NOT NULL,
  site_name text DEFAULT '商業簡介'::text,
  hero_title text DEFAULT '商業簡介'::text,
  hero_text text DEFAULT '繽紛、活潑、充滿特色的專屬網站'::text,
  hero_image text DEFAULT '1000116817.jpg'::text,
  about_title text DEFAULT '✨ 商業簡介'::text,
  about_subtitle text DEFAULT '讓訪客快速了解你、你的品牌與網站'::text,
  about1_title text DEFAULT '🌟 我們是誰？'::text,
  about1_text text DEFAULT '在這裡介紹你的品牌、社群或作品。'::text,
  about2_title text DEFAULT '💫 我們的特色'::text,
  about2_text text DEFAULT '活潑的視覺設計、清楚的資訊分類與簡單方便的網站導覽。'::text,
  features_title text DEFAULT '⭐ 網站特色 ⭐'::text,
  features_subtitle text DEFAULT '用可愛的卡片展示你的內容'::text,
  f1_title text DEFAULT '角色／品牌'::text,
  f1_text text DEFAULT '放入角色、LOGO 或品牌介紹。'::text,
  f2_title text DEFAULT '精彩內容'::text,
  f2_text text DEFAULT '展示作品、活動或特色內容。'::text,
  f3_title text DEFAULT '活動挑戰'::text,
  f3_text text DEFAULT '放入活動、比賽或挑戰資訊。'::text,
  f4_title text DEFAULT '精彩企劃'::text,
  f4_text text DEFAULT '放置你的特色企劃與最新內容。'::text,
  contact1 text DEFAULT '📧 Email：example@email.com'::text,
  contact2 text DEFAULT '💬 社群：加入我們的社群'::text,
  contact3 text DEFAULT '📱 聯絡方式：請填入你的資訊'::text,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  CONSTRAINT site_settings_pkey PRIMARY KEY (id)
);

CREATE TABLE public.support_tickets (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid DEFAULT auth.uid() NOT NULL,
  subject text NOT NULL,
  message text NOT NULL,
  status text DEFAULT 'open'::text NOT NULL,
  admin_reply text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT support_tickets_pkey PRIMARY KEY (id),
  CONSTRAINT support_tickets_status_check CHECK (status = ANY (ARRAY['open'::text, 'answered'::text, 'closed'::text])),
  CONSTRAINT support_tickets_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.videos (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  title text NOT NULL,
  description text DEFAULT ''::text NOT NULL,
  youtube_url text NOT NULL,
  youtube_id text NOT NULL,
  thumbnail_url text NOT NULL,
  category text DEFAULT '其他'::text NOT NULL,
  featured boolean DEFAULT false NOT NULL,
  published boolean DEFAULT true NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  published_at timestamp with time zone DEFAULT now() NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT videos_pkey PRIMARY KEY (id)
);

CREATE TABLE public.visitor_accounts (
  id uuid NOT NULL,
  email text NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  is_active boolean DEFAULT true NOT NULL,
  name text,
  CONSTRAINT visitor_accounts_email_key UNIQUE (email),
  CONSTRAINT visitor_accounts_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE,
  CONSTRAINT visitor_accounts_pkey PRIMARY KEY (id)
);

CREATE TABLE public.visitor_profiles (
  id uuid NOT NULL,
  username text NOT NULL,
  active boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT visitor_profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE,
  CONSTRAINT visitor_profiles_pkey PRIMARY KEY (id),
  CONSTRAINT visitor_profiles_username_key UNIQUE (username)
);

CREATE TABLE public.announcement_reads (
  announcement_id uuid NOT NULL,
  user_id uuid NOT NULL,
  read_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT announcement_reads_announcement_id_fkey FOREIGN KEY (announcement_id) REFERENCES announcements(id) ON DELETE CASCADE,
  CONSTRAINT announcement_reads_pkey PRIMARY KEY (announcement_id, user_id),
  CONSTRAINT announcement_reads_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.competition_registrations (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  user_id uuid NOT NULL,
  member_no integer,
  nickname text NOT NULL,
  email text,
  note text,
  status text DEFAULT 'active'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  cancelled_at timestamp with time zone,
  custom_fields jsonb DEFAULT '{}'::jsonb NOT NULL,
  CONSTRAINT competition_registrations_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_registrations_competition_id_user_id_key UNIQUE (competition_id, user_id),
  CONSTRAINT competition_registrations_pkey PRIMARY KEY (id),
  CONSTRAINT competition_registrations_status_check CHECK (status = ANY (ARRAY['active'::text, 'pending'::text, 'approved'::text, 'rejected'::text, 'cancelled'::text])),
  CONSTRAINT competition_registrations_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.competition_results (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  player_name text NOT NULL,
  place integer NOT NULL,
  score numeric(12,2),
  prize text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  user_id uuid,
  CONSTRAINT competition_results_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_results_pkey PRIMARY KEY (id),
  CONSTRAINT competition_results_place_check CHECK (place > 0),
  CONSTRAINT competition_results_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL
);

CREATE TABLE public.competition_reward_rules (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  reward_type text NOT NULL,
  reward_value integer,
  badge_id uuid,
  title text NOT NULL,
  description text,
  enabled boolean DEFAULT true NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT competition_reward_rules_badge_id_fkey FOREIGN KEY (badge_id) REFERENCES activity_badges(id) ON DELETE SET NULL,
  CONSTRAINT competition_reward_rules_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_reward_rules_pkey PRIMARY KEY (id),
  CONSTRAINT competition_reward_rules_reward_type_check CHECK (reward_type = ANY (ARRAY['points'::text, 'badge'::text]))
);

CREATE TABLE public.competition_waitlist (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  user_id uuid NOT NULL,
  member_no integer,
  nickname text,
  email text,
  note text,
  "position" integer NOT NULL,
  status text DEFAULT 'waiting'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  promoted_at timestamp with time zone,
  CONSTRAINT competition_waitlist_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_waitlist_competition_id_user_id_key UNIQUE (competition_id, user_id),
  CONSTRAINT competition_waitlist_pkey PRIMARY KEY (id),
  CONSTRAINT competition_waitlist_status_check CHECK (status = ANY (ARRAY['waiting'::text, 'promoted'::text, 'cancelled'::text])),
  CONSTRAINT competition_waitlist_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.coupons (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  title text NOT NULL,
  description text,
  code text NOT NULL,
  discount text,
  expires_at timestamp with time zone,
  used boolean DEFAULT false NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  usage_condition text,
  used_at timestamp with time zone,
  CONSTRAINT coupons_pkey PRIMARY KEY (id),
  CONSTRAINT coupons_user_id_fkey FOREIGN KEY (user_id) REFERENCES visitor_accounts(id) ON DELETE CASCADE
);

CREATE TABLE public.form_questions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  form_id uuid NOT NULL,
  question text NOT NULL,
  question_type text DEFAULT 'text'::text NOT NULL,
  options jsonb,
  required boolean DEFAULT false NOT NULL,
  sort_order integer DEFAULT 1 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT form_questions_form_id_fkey FOREIGN KEY (form_id) REFERENCES forms(id) ON DELETE CASCADE,
  CONSTRAINT form_questions_pkey PRIMARY KEY (id),
  CONSTRAINT form_questions_question_type_check CHECK (question_type = ANY (ARRAY['text'::text, 'textarea'::text, 'email'::text, 'date'::text, 'radio'::text, 'checkbox'::text, 'select'::text]))
);

CREATE TABLE public.form_responses (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  form_id uuid NOT NULL,
  user_id uuid,
  visitor_email text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT form_responses_form_id_fkey FOREIGN KEY (form_id) REFERENCES forms(id) ON DELETE CASCADE,
  CONSTRAINT form_responses_pkey PRIMARY KEY (id),
  CONSTRAINT form_responses_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL
);

CREATE TABLE public.growth_achievement_unlock_history (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  unlocked_at timestamp with time zone NOT NULL,
  archived_at timestamp with time zone DEFAULT now() NOT NULL,
  reset_history_id uuid,
  snapshot_title text,
  snapshot_reward_points integer DEFAULT 0 NOT NULL,
  CONSTRAINT growth_achievement_unlock_history_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES growth_achievements(id) ON DELETE CASCADE,
  CONSTRAINT growth_achievement_unlock_history_pkey PRIMARY KEY (id),
  CONSTRAINT growth_achievement_unlock_history_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_rewards (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  code text NOT NULL,
  title text NOT NULL,
  description text,
  icon text DEFAULT '🎁'::text NOT NULL,
  reward_type text DEFAULT 'coupon'::text NOT NULL,
  point_cost integer NOT NULL,
  min_level text DEFAULT 'newbie'::text NOT NULL,
  required_achievement_id uuid,
  user_limit integer,
  total_limit integer,
  redeemed_count integer DEFAULT 0 NOT NULL,
  coupon_title text,
  coupon_description text,
  coupon_discount text,
  coupon_expires_days integer,
  enabled boolean DEFAULT true NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  category text DEFAULT 'other'::text NOT NULL,
  available_from timestamp with time zone,
  available_until timestamp with time zone,
  CONSTRAINT growth_rewards_category_check CHECK (category = ANY (ARRAY['cash'::text, 'discount'::text, 'gift'::text, 'other'::text])),
  CONSTRAINT growth_rewards_code_key UNIQUE (code),
  CONSTRAINT growth_rewards_pkey PRIMARY KEY (id),
  CONSTRAINT growth_rewards_point_cost_check CHECK (point_cost > 0),
  CONSTRAINT growth_rewards_redeemed_count_check CHECK (redeemed_count >= 0),
  CONSTRAINT growth_rewards_required_achievement_id_fkey FOREIGN KEY (required_achievement_id) REFERENCES growth_achievements(id) ON DELETE SET NULL,
  CONSTRAINT growth_rewards_reward_type_check CHECK (reward_type = 'coupon'::text)
);

CREATE TABLE public.growth_user_achievements (
  user_id uuid NOT NULL,
  achievement_id uuid NOT NULL,
  unlocked_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT growth_user_achievements_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES growth_achievements(id) ON DELETE CASCADE,
  CONSTRAINT growth_user_achievements_pkey PRIMARY KEY (user_id, achievement_id),
  CONSTRAINT growth_user_achievements_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_user_tasks (
  user_id uuid NOT NULL,
  task_id uuid NOT NULL,
  progress integer DEFAULT 0 NOT NULL,
  completed_at timestamp with time zone,
  cycle_key text DEFAULT 'once'::text NOT NULL,
  CONSTRAINT growth_user_tasks_pkey PRIMARY KEY (user_id, task_id, cycle_key),
  CONSTRAINT growth_user_tasks_task_id_fkey FOREIGN KEY (task_id) REFERENCES growth_tasks(id) ON DELETE CASCADE,
  CONSTRAINT growth_user_tasks_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.notifications (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid,
  title text NOT NULL,
  content text NOT NULL,
  type text DEFAULT '一般'::text NOT NULL,
  read_at timestamp with time zone,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  ticket_id uuid,
  CONSTRAINT notifications_pkey PRIMARY KEY (id),
  CONSTRAINT notifications_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES support_tickets(id) ON DELETE SET NULL,
  CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.order_items (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  order_id uuid NOT NULL,
  product_id uuid,
  product_name text NOT NULL,
  unit_price numeric(12,2) DEFAULT 0 NOT NULL,
  quantity integer DEFAULT 1 NOT NULL,
  subtotal numeric(12,2) DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE,
  CONSTRAINT order_items_pkey PRIMARY KEY (id),
  CONSTRAINT order_items_product_id_fkey FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE SET NULL,
  CONSTRAINT order_items_quantity_check CHECK (quantity > 0),
  CONSTRAINT order_items_subtotal_check CHECK (subtotal >= 0::numeric),
  CONSTRAINT order_items_unit_price_check CHECK (unit_price >= 0::numeric)
);

CREATE TABLE public.user_activity_badges (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  user_id uuid NOT NULL,
  badge_id uuid NOT NULL,
  unlocked_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT user_activity_badges_badge_id_fkey FOREIGN KEY (badge_id) REFERENCES activity_badges(id) ON DELETE CASCADE,
  CONSTRAINT user_activity_badges_pkey PRIMARY KEY (id),
  CONSTRAINT user_activity_badges_user_id_badge_id_key UNIQUE (user_id, badge_id),
  CONSTRAINT user_activity_badges_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.competition_attendance (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  registration_id uuid NOT NULL,
  user_id uuid NOT NULL,
  status text DEFAULT 'checked_in'::text NOT NULL,
  checked_in_at timestamp with time zone,
  checked_out_at timestamp with time zone,
  points_awarded integer DEFAULT 0 NOT NULL,
  note text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  updated_at timestamp with time zone DEFAULT now() NOT NULL,
  completion_points_awarded integer DEFAULT 0 NOT NULL,
  CONSTRAINT competition_attendance_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_attendance_competition_id_user_id_key UNIQUE (competition_id, user_id),
  CONSTRAINT competition_attendance_pkey PRIMARY KEY (id),
  CONSTRAINT competition_attendance_registration_id_fkey FOREIGN KEY (registration_id) REFERENCES competition_registrations(id) ON DELETE CASCADE,
  CONSTRAINT competition_attendance_status_check CHECK (status = ANY (ARRAY['checked_in'::text, 'late'::text, 'no_show'::text, 'cancelled'::text])),
  CONSTRAINT competition_attendance_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.competition_reward_grants (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  competition_id uuid NOT NULL,
  reward_rule_id uuid NOT NULL,
  user_id uuid NOT NULL,
  granted_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT competition_reward_grants_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES competitions(id) ON DELETE CASCADE,
  CONSTRAINT competition_reward_grants_pkey PRIMARY KEY (id),
  CONSTRAINT competition_reward_grants_reward_rule_id_fkey FOREIGN KEY (reward_rule_id) REFERENCES competition_reward_rules(id) ON DELETE CASCADE,
  CONSTRAINT competition_reward_grants_reward_rule_id_user_id_key UNIQUE (reward_rule_id, user_id),
  CONSTRAINT competition_reward_grants_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

CREATE TABLE public.form_answers (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  response_id uuid NOT NULL,
  question_id uuid NOT NULL,
  answer_text text,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT form_answers_pkey PRIMARY KEY (id),
  CONSTRAINT form_answers_question_id_fkey FOREIGN KEY (question_id) REFERENCES form_questions(id) ON DELETE CASCADE,
  CONSTRAINT form_answers_response_id_fkey FOREIGN KEY (response_id) REFERENCES form_responses(id) ON DELETE CASCADE
);

CREATE TABLE public.growth_reward_redemptions (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  reward_id uuid NOT NULL,
  user_id uuid NOT NULL,
  point_cost integer NOT NULL,
  status text DEFAULT 'redeemed'::text NOT NULL,
  coupon_id uuid,
  created_at timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT growth_reward_redemptions_coupon_id_fkey FOREIGN KEY (coupon_id) REFERENCES coupons(id) ON DELETE SET NULL,
  CONSTRAINT growth_reward_redemptions_pkey PRIMARY KEY (id),
  CONSTRAINT growth_reward_redemptions_point_cost_check CHECK (point_cost > 0),
  CONSTRAINT growth_reward_redemptions_reward_id_fkey FOREIGN KEY (reward_id) REFERENCES growth_rewards(id) ON DELETE RESTRICT,
  CONSTRAINT growth_reward_redemptions_status_check CHECK (status = ANY (ARRAY['redeemed'::text, 'cancelled'::text])),
  CONSTRAINT growth_reward_redemptions_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE
);

-- All 44 application tables have RLS enabled in Production.
ALTER TABLE public.activity_badges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_announcement_generations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.announcement_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_releases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_reward_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_reward_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competition_waitlist ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.competitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.coupons ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_push_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.download_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.form_answers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.form_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.form_responses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.forms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_achievement_unlock_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_activity_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_point_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_reset_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_reward_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_rewards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_user_achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.growth_user_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_no_counter ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quick_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.site_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_activity_badges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.videos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_profiles ENABLE ROW LEVEL SECURITY;

-- Required by the visitor member-number trigger; seed only the empty baseline.
INSERT INTO public.member_no_counter (id, next_no, compacted, repair_version)
VALUES (true, 1, false, 0)
ON CONFLICT (id) DO NOTHING;

-- Production grants on both application sequences.
GRANT USAGE, SELECT, UPDATE ON SEQUENCE public.device_push_tokens_id_seq, public.member_no_seq
  TO anon, authenticated, postgres, service_role;

-- Non-constraint indexes from the Production catalog snapshot.
CREATE INDEX announcement_reads_user_idx ON public.announcement_reads USING btree (user_id);
CREATE INDEX announcements_calendar_event_date_idx ON public.announcements USING btree (event_date) WHERE ((published = true) AND (event_date_confirmed = true));
CREATE INDEX competition_attendance_competition_idx ON public.competition_attendance USING btree (competition_id, status);
CREATE INDEX competition_attendance_user_idx ON public.competition_attendance USING btree (user_id, created_at DESC);
CREATE INDEX competition_categories_name_idx ON public.competition_categories USING btree (name);
CREATE INDEX competition_registrations_competition_idx ON public.competition_registrations USING btree (competition_id, created_at DESC);
CREATE INDEX competition_registrations_status_idx ON public.competition_registrations USING btree (competition_id, status);
CREATE INDEX competition_registrations_user_idx ON public.competition_registrations USING btree (user_id, created_at DESC);
CREATE INDEX competition_results_competition_idx ON public.competition_results USING btree (competition_id);
CREATE INDEX competition_results_place_idx ON public.competition_results USING btree (competition_id, place);
CREATE INDEX competition_results_user_idx ON public.competition_results USING btree (user_id);
CREATE INDEX competition_reward_grants_user_idx ON public.competition_reward_grants USING btree (user_id, granted_at DESC);
CREATE INDEX competition_reward_rules_comp_idx ON public.competition_reward_rules USING btree (competition_id, enabled);
CREATE INDEX competition_waitlist_queue_idx ON public.competition_waitlist USING btree (competition_id, status, "position", created_at);
CREATE INDEX competitions_category_idx ON public.competitions USING btree (category);
CREATE UNIQUE INDEX competitions_checkin_code_uq ON public.competitions USING btree (checkin_code) WHERE ((checkin_code IS NOT NULL) AND (checkin_code <> ''::text));
CREATE INDEX competitions_published_idx ON public.competitions USING btree (published, published_at);
CREATE INDEX competitions_registration_deadline_idx ON public.competitions USING btree (registration_deadline);
CREATE INDEX coupons_expires_at_idx ON public.coupons USING btree (expires_at);
CREATE INDEX coupons_used_idx ON public.coupons USING btree (used);
CREATE INDEX coupons_user_id_idx ON public.coupons USING btree (user_id);
CREATE INDEX device_push_tokens_user_id_idx ON public.device_push_tokens USING btree (user_id);
CREATE INDEX download_files_provider_idx ON public.download_files USING btree (storage_provider);
CREATE INDEX download_files_published_idx ON public.download_files USING btree (published, created_at DESC);
CREATE INDEX form_answers_response_idx ON public.form_answers USING btree (response_id);
CREATE INDEX form_questions_form_idx ON public.form_questions USING btree (form_id, sort_order);
CREATE INDEX form_responses_form_idx ON public.form_responses USING btree (form_id, created_at);
CREATE INDEX forms_published_idx ON public.forms USING btree (published);
CREATE INDEX growth_achievement_unlock_history_user_idx ON public.growth_achievement_unlock_history USING btree (user_id, archived_at DESC);
CREATE INDEX growth_activity_days_user_date_idx ON public.growth_activity_days USING btree (user_id, activity_date DESC);
CREATE INDEX idx_growth_activity_days_user_date ON public.growth_activity_days USING btree (user_id, activity_date DESC);
CREATE INDEX growth_points_user_idx ON public.growth_point_transactions USING btree (user_id, created_at DESC);
CREATE INDEX growth_reset_history_user_idx ON public.growth_reset_history USING btree (user_id, created_at DESC);
CREATE INDEX growth_reward_redemptions_reward_idx ON public.growth_reward_redemptions USING btree (reward_id, created_at DESC);
CREATE INDEX growth_reward_redemptions_user_idx ON public.growth_reward_redemptions USING btree (user_id, created_at DESC);
CREATE INDEX growth_rewards_active_window_idx ON public.growth_rewards USING btree (enabled, available_from, available_until, sort_order);
CREATE INDEX growth_user_achievements_user_idx ON public.growth_user_achievements USING btree (user_id, unlocked_at DESC);
CREATE INDEX growth_user_tasks_cycle_idx ON public.growth_user_tasks USING btree (user_id, task_id, cycle_key);
CREATE INDEX growth_user_tasks_user_idx ON public.growth_user_tasks USING btree (user_id);
CREATE INDEX notifications_ticket_idx ON public.notifications USING btree (ticket_id);
CREATE INDEX notifications_user_idx ON public.notifications USING btree (user_id, created_at DESC);
CREATE INDEX idx_order_items_order ON public.order_items USING btree (order_id);
CREATE INDEX idx_orders_status_created ON public.orders USING btree (status, created_at DESC);
CREATE INDEX idx_orders_user_created ON public.orders USING btree (user_id, created_at DESC);
CREATE UNIQUE INDEX profiles_member_no_uidx ON public.profiles USING btree (member_no) WHERE (member_no IS NOT NULL);
CREATE INDEX support_tickets_status_idx ON public.support_tickets USING btree (status);
CREATE INDEX user_activity_badges_user_idx ON public.user_activity_badges USING btree (user_id, unlocked_at DESC);
CREATE INDEX videos_category_idx ON public.videos USING btree (category);
CREATE INDEX videos_public_idx ON public.videos USING btree (published, featured, sort_order, published_at DESC);

-- RLS policies

-- Exact public function definitions captured from the read-only Production catalog.
CREATE OR REPLACE FUNCTION public.admin_activity_analytics()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v jsonb;
begin
 if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以查看活動分析'; end if;
 select jsonb_build_object(
  'competitions',(select count(*) from public.competitions),
  'published',(select count(*) from public.competitions where published=true),
  'registrations',(select count(*) from public.competition_registrations where status in ('active','approved')),
  'attended',(select count(*) from public.competition_attendance where status in ('checked_in','late')),
  'late',(select count(*) from public.competition_attendance where status='late'),
  'no_show',(select count(*) from public.competition_attendance where status='no_show'),
  'attendance_points',(select coalesce(sum(points_awarded),0) from public.competition_attendance),
  'completion_points',(select coalesce(sum(completion_points_awarded),0) from public.competition_attendance),
  'badges',(select count(*) from public.user_activity_badges)
 ) into v;
 return v;
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_adjust_growth_points(p_user_id uuid, p_amount integer, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
 if not public.is_admin() then raise exception '沒有管理員權限'; end if;
 if p_reason is null or trim(p_reason)='' then raise exception '請填寫調整原因'; end if;
 return public.award_growth_points(p_user_id,p_amount,p_reason,'admin',null,null,auth.uid());
end; $function$
;

CREATE OR REPLACE FUNCTION public.admin_apply_competition_rewards(p_competition_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_rule record; v_att record; v_granted integer:=0; v_points integer:=0; v_badges integer:=0;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以發放活動獎勵'; end if;
  for v_rule in select * from public.competition_reward_rules where competition_id=p_competition_id and enabled=true loop
    for v_att in select * from public.competition_attendance where competition_id=p_competition_id and status in ('checked_in','late') loop
      begin
        insert into public.competition_reward_grants(competition_id,reward_rule_id,user_id) values(p_competition_id,v_rule.id,v_att.user_id);
        if v_rule.reward_type='points' then
          update public.profiles set growth_points=coalesce(growth_points,0)+v_rule.reward_value where id=v_att.user_id;
          begin insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(v_att.user_id,v_rule.reward_value,'活動獎勵：'||v_rule.title,'activity_reward'); exception when others then null; end;
          v_points:=v_points+v_rule.reward_value;
        else
          insert into public.user_activity_badges(user_id,badge_id) values(v_att.user_id,v_rule.badge_id) on conflict do nothing;
          v_badges:=v_badges+1;
        end if;
        v_granted:=v_granted+1;
      exception when unique_violation then null;
      end;
    end loop;
  end loop;
  for v_att in select distinct user_id from public.competition_attendance where competition_id=p_competition_id and status in ('checked_in','late') loop
    perform public.check_activity_badges(v_att.user_id);
    update public.profiles p set growth_level=coalesce((select gl.code from public.growth_levels gl where gl.min_points<=p.growth_points order by gl.min_points desc limit 1),p.growth_level,'newbie') where p.id=v_att.user_id;
  end loop;
  return jsonb_build_object('success',true,'grants',v_granted,'points',v_points,'badges',v_badges);
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_cancel_order(p_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_order public.orders%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以取消訂單'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception '找不到訂單'; end if;
  if v_order.status='completed' then raise exception '已完成的訂單不能取消'; end if;
  update public.orders set status='cancelled',cancelled_at=now(),updated_at=now() where id=p_order_id returning * into v_order;
  begin
    insert into public.notifications(user_id,type,title,content)
    values(v_order.user_id,'訂單','❌ 訂單已取消','訂單 '||v_order.order_no||' 已被管理員取消。');
  exception when others then null;
  end;
  return jsonb_build_object('success',true,'order_no',v_order.order_no,'status',v_order.status);
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_complete_order(p_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_order public.orders%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以完成訂單'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception '找不到訂單'; end if;
  if v_order.status<>'paid' then raise exception '只有已付款訂單才能完成'; end if;
  update public.orders set status='completed',completed_at=now(),updated_at=now() where id=p_order_id returning * into v_order;
  begin
    insert into public.notifications(user_id,type,title,content)
    values(v_order.user_id,'訂單','📦 訂單已完成','訂單 '||v_order.order_no||' 已完成。');
  exception when others then null;
  end;
  return jsonb_build_object('success',true,'order_no',v_order.order_no,'status',v_order.status);
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_delete_growth_reward(p_reward_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  n integer := 0;
  caller_role text;
BEGIN
  SELECT p.role INTO caller_role
  FROM public.profiles AS p
  WHERE p.id = auth.uid()
  LIMIT 1;

  IF auth.uid() IS NULL OR caller_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION '只有管理員可以刪除獎勵';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.growth_rewards AS gr WHERE gr.id = p_reward_id) THEN
    RAISE EXCEPTION '找不到這個獎勵';
  END IF;

  SELECT count(*) INTO n
  FROM public.growth_reward_redemptions AS grr
  WHERE grr.reward_id = p_reward_id;

  IF n > 0 THEN
    UPDATE public.growth_rewards
    SET enabled = false, updated_at = pg_catalog.now()
    WHERE id = p_reward_id;
    RETURN pg_catalog.jsonb_build_object('success', true, 'action', 'disabled', 'redemptions', n);
  END IF;

  DELETE FROM public.growth_rewards WHERE id = p_reward_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION '獎勵刪除失敗';
  END IF;

  RETURN pg_catalog.jsonb_build_object('success', true, 'action', 'deleted', 'redemptions', 0);
END;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_delete_video(p_video_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.is_admin_user() then raise exception 'not authorized'; end if;
  delete from public.videos where id=p_video_id;
  return found;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_grant_competition_reward(p_competition_id uuid, p_reward_type text, p_title text, p_description text DEFAULT NULL::text, p_points integer DEFAULT NULL::integer, p_badge_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_rule public.competition_reward_rules%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以設定活動獎勵'; end if;
  if p_reward_type not in ('points','badge') then raise exception '獎勵類型錯誤'; end if;
  if p_reward_type='points' and greatest(coalesce(p_points,0),0)=0 then raise exception '積分獎勵必須大於 0'; end if;
  if p_reward_type='badge' and p_badge_id is null then raise exception '徽章獎勵需要指定徽章'; end if;
  insert into public.competition_reward_rules(competition_id,reward_type,reward_value,badge_id,title,description)
  values(p_competition_id,p_reward_type,case when p_reward_type='points' then greatest(coalesce(p_points,0),0) else null end,p_badge_id,p_title,p_description)
  returning * into v_rule;
  return jsonb_build_object('success',true,'rule_id',v_rule.id);
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_mark_competition_attendance(p_attendance_id uuid, p_status text, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid := auth.uid();
  v_row public.competition_attendance%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以修改簽到紀錄'; end if;
  if p_status not in ('checked_in','late','no_show','cancelled') then raise exception '無效的簽到狀態'; end if;
  update public.competition_attendance
  set status=p_status,note=nullif(trim(coalesce(p_note,'')),''),checked_in_at=case when p_status in ('checked_in','late') and checked_in_at is null then now() else checked_in_at end,updated_at=now()
  where id=p_attendance_id returning * into v_row;
  if not found then raise exception '找不到簽到紀錄'; end if;
  return jsonb_build_object('success',true,'attendance_id',v_row.id,'status',v_row.status);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_mark_competition_member_attendance(p_competition_id uuid, p_user_id uuid, p_status text, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid := auth.uid();
  v_reg public.competition_registrations%rowtype;
  v_att public.competition_attendance%rowtype;
  v_comp public.competitions%rowtype;
  v_points integer := 0;
  v_was_awarded integer := 0;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以修改簽到紀錄'; end if;
  if p_status not in ('checked_in','late','no_show','cancelled') then raise exception '無效的簽到狀態'; end if;
  select * into v_reg from public.competition_registrations where competition_id=p_competition_id and user_id=p_user_id and status in ('active','approved') order by created_at desc limit 1;
  if not found then raise exception '此會員尚未完成活動報名'; end if;
  select * into v_comp from public.competitions where id=p_competition_id;
  if not found then raise exception '找不到活動'; end if;
  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=p_user_id for update;
  if not found then
    v_points := case when p_status in ('checked_in','late') then greatest(coalesce(v_comp.checkin_points,0),0) else 0 end;
    insert into public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded,note)
    values(p_competition_id,v_reg.id,p_user_id,p_status,case when p_status in ('checked_in','late') then now() else null end,v_points,nullif(trim(coalesce(p_note,'')),'')) returning * into v_att;
  else
    if p_status in ('checked_in','late') and coalesce(v_att.points_awarded,0)=0 then
      v_points := greatest(coalesce(v_comp.checkin_points,0),0);
      update public.competition_attendance set status=p_status,checked_in_at=coalesce(checked_in_at,now()),points_awarded=v_points,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=v_att.id returning * into v_att;
    else
      update public.competition_attendance set status=p_status,note=nullif(trim(coalesce(p_note,'')),''),updated_at=now() where id=v_att.id returning * into v_att;
    end if;
  end if;
  if v_points > 0 then
    update public.profiles set growth_points=coalesce(growth_points,0)+v_points where id=p_user_id;
    begin
      insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(p_user_id,v_points,'活動簽到：' || v_comp.name,'activity_checkin');
    exception when others then null; end;
    update public.profiles p
      set growth_level = coalesce((select gl.code from public.growth_levels gl where gl.min_points <= p.growth_points order by gl.min_points desc limit 1), p.growth_level, 'newbie')
      where p.id=p_user_id;
  end if;
  return jsonb_build_object('success',true,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_att.points_awarded);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_mark_order_paid(p_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid:=auth.uid();
  v_order public.orders%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以確認收款'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception '找不到訂單'; end if;
  if v_order.status='cancelled' then raise exception '已取消的訂單不能確認收款'; end if;

  update public.orders set status='paid',paid_at=coalesce(paid_at,now()),updated_at=now() where id=p_order_id returning * into v_order;
  begin
    insert into public.notifications(user_id,type,title,content)
    values(v_order.user_id,'訂單','💵 已確認收到現金','訂單 '||v_order.order_no||' 已確認收到現金付款。');
  exception when others then null;
  end;
  return jsonb_build_object('success',true,'order_no',v_order.order_no,'status',v_order.status);
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_promote_competition_waitlist(p_waitlist_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_admin uuid:=auth.uid();
  v_wait public.competition_waitlist%rowtype;
  v_comp public.competitions%rowtype;
  v_count integer;
  v_status text;
  v_reg public.competition_registrations%rowtype;
begin
  if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以遞補候補會員'; end if;
  select * into v_wait from public.competition_waitlist where id=p_waitlist_id and status='waiting' for update;
  if not found then raise exception '找不到等待中的候補'; end if;
  select * into v_comp from public.competitions where id=v_wait.competition_id for update;
  if not found then raise exception '找不到活動'; end if;
  if v_comp.registration_capacity is null then raise exception '此活動沒有設定名額上限'; end if;
  select count(*)::integer into v_count from public.competition_registrations where competition_id=v_comp.id and status in ('active','approved','pending');
  if v_count >= v_comp.registration_capacity then raise exception '目前仍沒有空缺名額'; end if;
  v_status:=case when coalesce(v_comp.registration_approval,false) then 'pending' else 'active' end;
  insert into public.competition_registrations(competition_id,user_id,member_no,nickname,email,note,status,custom_fields)
  values(v_comp.id,v_wait.user_id,v_wait.member_no,v_wait.nickname,v_wait.email,v_wait.note,v_status,'{}'::jsonb)
  returning * into v_reg;
  update public.competition_waitlist set status='promoted',promoted_at=now() where id=v_wait.id;
  return jsonb_build_object('success',true,'registration_id',v_reg.id,'user_id',v_wait.user_id,'status',v_status);
exception when unique_violation then
  raise exception '此會員已經有報名紀錄';
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_reset_growth_member(p_user_id uuid, p_reason text DEFAULT '管理員手動重置'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p public.profiles%rowtype;
  rid uuid;
  reset_no integer;
  before_active integer:=0;
  before_streak integer:=0;
  before_tasks integer:=0;
  before_achievements integer:=0;
  cur date;
  n integer:=0;
  a record;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception '只有管理員可以執行會員成長重置';
  end if;
  if p_user_id is null then raise exception '缺少會員 ID'; end if;

  select * into p from public.profiles where id=p_user_id for update;
  if not found then raise exception '找不到會員'; end if;

  select count(*) into before_active
  from public.growth_activity_days
  where user_id=p_user_id
    and activity_date >= date_trunc('month', current_date)::date;
  if before_active=0 then
    select count(*) into before_active from public.growth_activity_days where user_id=p_user_id;
  end if;

  if exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=current_date) then
    cur:=current_date;
    while exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=cur) loop
      before_streak:=before_streak+1;
      cur:=cur-1;
    end loop;
  end if;

  select count(*) into before_tasks
  from public.growth_user_tasks
  where user_id=p_user_id and completed_at is not null;

  select count(*) into before_achievements
  from public.growth_user_achievements
  where user_id=p_user_id;

  select coalesce(max(reset_no),0)+1 into reset_no
  from public.growth_reset_history
  where user_id=p_user_id;

  insert into public.growth_reset_history(
    user_id,reset_by,reset_no,reason,before_points,after_points,
    before_level,after_level,before_active_days,before_login_streak,
    before_completed_tasks,before_achievements
  ) values (
    p_user_id,auth.uid(),reset_no,
    coalesce(nullif(trim(p_reason),''),'管理員手動重置'),
    coalesce(p.growth_points,0),0,
    coalesce(p.growth_level,'newbie'),'newbie',
    before_active,before_streak,before_tasks,before_achievements
  ) returning id into rid;

  -- 封存目前已解鎖成就，讓重置後可以重新挑戰；歷史仍保留。
  insert into public.growth_achievement_unlock_history(
    user_id,achievement_id,unlocked_at,reset_history_id,snapshot_title,snapshot_reward_points
  )
  select ua.user_id,ua.achievement_id,ua.unlocked_at,rid,a.title,a.reward_points
  from public.growth_user_achievements ua
  join public.growth_achievements a on a.id=ua.achievement_id
  where ua.user_id=p_user_id;

  delete from public.growth_user_achievements where user_id=p_user_id;
  delete from public.growth_user_tasks where user_id=p_user_id;
  delete from public.growth_activity_days where user_id=p_user_id;

  update public.profiles
  set growth_points=0,growth_level='newbie'
  where id=p_user_id;

  insert into public.notifications(user_id,title,content,type)
  values(
    p_user_id,
    '🏆 會員成長已重置',
    '你的會員成長進度已重置為 0 點／新手等級；歷史紀錄與已兌換獎勵仍會保留。',
    '成長'
  );

  return jsonb_build_object(
    'reset_id',rid,
    'reset_no',reset_no,
    'before_points',coalesce(p.growth_points,0),
    'after_points',0,
    'before_level',coalesce(p.growth_level,'newbie'),
    'after_level','newbie',
    'before_active_days',before_active,
    'before_login_streak',before_streak,
    'before_completed_tasks',before_tasks,
    'before_achievements',before_achievements
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_settle_competition(p_competition_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_admin uuid:=auth.uid(); v_comp public.competitions%rowtype; v_reg record; v_att public.competition_attendance%rowtype; v_completion integer; v_completed integer:=0; v_no_show integer:=0; v_points integer:=0; v_reward jsonb;
begin
 if not exists(select 1 from public.profiles where id=v_admin and role='admin') then raise exception '只有管理員可以結算活動'; end if;
 select * into v_comp from public.competitions where id=p_competition_id for update;
 if not found then raise exception '找不到活動'; end if;
 if v_comp.settled_at is not null then return jsonb_build_object('success',true,'already',true,'settled_at',v_comp.settled_at); end if;
 v_completion:=greatest(coalesce(v_comp.completion_points,0),0);
 for v_reg in select r.* from public.competition_registrations r where r.competition_id=p_competition_id and r.status in ('active','approved') loop
  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=v_reg.user_id for update;
  if not found then
   insert into public.competition_attendance(competition_id,registration_id,user_id,status,note) values(p_competition_id,v_reg.id,v_reg.user_id,'no_show','活動結算自動判定未到') returning * into v_att;
   v_no_show:=v_no_show+1;
  elsif v_att.status in ('checked_in','late') then
   if v_completion>0 and coalesce(v_att.completion_points_awarded,0)=0 then
    update public.competition_attendance set completion_points_awarded=v_completion,updated_at=now() where id=v_att.id;
    update public.profiles set growth_points=coalesce(growth_points,0)+v_completion where id=v_reg.user_id;
    begin insert into public.growth_point_transactions(user_id,amount,reason,source_type) values(v_reg.user_id,v_completion,'活動完成：'||v_comp.name,'activity_completion'); exception when others then null; end;
    update public.profiles p set growth_level=coalesce((select gl.code from public.growth_levels gl where gl.min_points<=p.growth_points order by gl.min_points desc limit 1),p.growth_level,'newbie') where p.id=v_reg.user_id;
    v_points:=v_points+v_completion;
   end if;
   v_completed:=v_completed+1;
  end if;
 end loop;
 update public.competitions set settled_at=now() where id=p_competition_id;
 v_reward:=public.admin_apply_competition_rewards(p_competition_id);
 return jsonb_build_object('success',true,'already',false,'completed',v_completed,'no_show',v_no_show,'completion_points',v_points,'rewards',v_reward,'settled_at',now());
end $function$
;

CREATE OR REPLACE FUNCTION public.admin_upsert_growth_reward(p_reward_id uuid, p_code text, p_title text, p_description text, p_icon text, p_category text, p_point_cost integer, p_min_level text, p_required_achievement_id uuid, p_user_limit integer, p_total_limit integer, p_coupon_title text, p_coupon_description text, p_coupon_discount text, p_coupon_expires_days integer, p_available_from timestamp with time zone, p_available_until timestamp with time zone, p_sort_order integer, p_enabled boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  caller_role text;
  row_data public.growth_rewards%ROWTYPE;
BEGIN
  SELECT p.role INTO caller_role
  FROM public.profiles AS p
  WHERE p.id = auth.uid()
  LIMIT 1;

  IF auth.uid() IS NULL OR caller_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION '只有管理員可以管理獎勵';
  END IF;

  IF coalesce(pg_catalog.btrim(p_code), '') = '' THEN
    RAISE EXCEPTION '獎勵代碼不可空白';
  END IF;
  IF coalesce(pg_catalog.btrim(p_title), '') = '' THEN
    RAISE EXCEPTION '獎勵名稱不可空白';
  END IF;
  IF p_point_cost IS NULL OR p_point_cost < 1 THEN
    RAISE EXCEPTION '所需積分必須大於 0';
  END IF;
  IF p_user_limit IS NOT NULL AND p_user_limit < 1 THEN
    RAISE EXCEPTION '每人兌換上限必須大於 0';
  END IF;
  IF p_total_limit IS NOT NULL AND p_total_limit < 1 THEN
    RAISE EXCEPTION '總兌換上限必須大於 0';
  END IF;
  IF p_coupon_expires_days IS NOT NULL AND p_coupon_expires_days < 1 THEN
    RAISE EXCEPTION '優惠券有效天數必須大於 0';
  END IF;
  IF p_available_from IS NOT NULL AND p_available_until IS NOT NULL
     AND p_available_from >= p_available_until THEN
    RAISE EXCEPTION '開始時間必須早於結束時間';
  END IF;

  IF p_reward_id IS NULL THEN
    INSERT INTO public.growth_rewards (
      code, title, description, icon, category, reward_type, point_cost,
      min_level, required_achievement_id, user_limit, total_limit,
      coupon_title, coupon_description, coupon_discount, coupon_expires_days,
      available_from, available_until, sort_order, enabled
    ) VALUES (
      p_code, p_title, p_description, p_icon, p_category, 'coupon',
      p_point_cost, p_min_level, p_required_achievement_id, p_user_limit,
      p_total_limit, p_coupon_title, p_coupon_description, p_coupon_discount,
      p_coupon_expires_days, p_available_from, p_available_until, p_sort_order,
      p_enabled
    ) RETURNING * INTO row_data;
  ELSE
    UPDATE public.growth_rewards
    SET code = p_code, title = p_title, description = p_description,
        icon = p_icon, category = p_category, reward_type = 'coupon',
        point_cost = p_point_cost, min_level = p_min_level,
        required_achievement_id = p_required_achievement_id,
        user_limit = p_user_limit, total_limit = p_total_limit,
        coupon_title = p_coupon_title, coupon_description = p_coupon_description,
        coupon_discount = p_coupon_discount, coupon_expires_days = p_coupon_expires_days,
        available_from = p_available_from, available_until = p_available_until,
        sort_order = p_sort_order, enabled = p_enabled,
        updated_at = pg_catalog.now()
    WHERE id = p_reward_id
    RETURNING * INTO row_data;

    IF row_data.id IS NULL THEN
      RAISE EXCEPTION '找不到這個獎勵';
    END IF;
  END IF;

  RETURN pg_catalog.jsonb_build_object(
    'success', true, 'id', row_data.id,
    'action', CASE WHEN p_reward_id IS NULL THEN 'created' ELSE 'updated' END
  );
END;
$function$
;

CREATE OR REPLACE FUNCTION public.admin_upsert_video(p_video jsonb)
 RETURNS videos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.videos;
begin
  if not public.is_admin_user() then raise exception 'not authorized'; end if;
  if nullif(trim(p_video->>'title'),'') is null then raise exception '影片標題不能為空'; end if;
  if nullif(trim(p_video->>'youtube_id'),'') is null then raise exception 'YouTube 影片 ID 不能為空'; end if;
  if nullif(trim(p_video->>'youtube_url'),'') is null then raise exception 'YouTube 網址不能為空'; end if;
  if (p_video->>'id') is not null and nullif(p_video->>'id','') is not null then
    update public.videos set
      title=trim(p_video->>'title'), description=coalesce(p_video->>'description',''), youtube_url=trim(p_video->>'youtube_url'), youtube_id=trim(p_video->>'youtube_id'), thumbnail_url=coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'), category=coalesce(nullif(trim(p_video->>'category'),''),'其他'), featured=coalesce((p_video->>'featured')::boolean,false), published=coalesce((p_video->>'published')::boolean,true), sort_order=coalesce((p_video->>'sort_order')::integer,0), published_at=coalesce(nullif(p_video->>'published_at','')::timestamptz,now()), updated_at=now()
    where id=(p_video->>'id')::uuid returning * into r;
    if r.id is null then raise exception '找不到影片'; end if;
  else
    insert into public.videos(title,description,youtube_url,youtube_id,thumbnail_url,category,featured,published,sort_order,published_at)
    values(trim(p_video->>'title'),coalesce(p_video->>'description',''),trim(p_video->>'youtube_url'),trim(p_video->>'youtube_id'),coalesce(nullif(trim(p_video->>'thumbnail_url'),''),'https://img.youtube.com/vi/'||trim(p_video->>'youtube_id')||'/hqdefault.jpg'),coalesce(nullif(trim(p_video->>'category'),''),'其他'),coalesce((p_video->>'featured')::boolean,false),coalesce((p_video->>'published')::boolean,true),coalesce((p_video->>'sort_order')::integer,0),coalesce(nullif(p_video->>'published_at','')::timestamptz,now())) returning * into r;
  end if;
  return r;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.assign_member_no_and_nickname()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  mail text;
  assigned_no integer;
begin
  if NEW.role='visitor' then
    if NEW.member_no is null then
      update public.member_no_counter
        set next_no=next_no+1
        where id=true
        returning next_no-1 into assigned_no;
      NEW.member_no:=coalesce(assigned_no,1);
    end if;
    if nullif(trim(coalesce(NEW.nickname,'')),'') is null then
      select email into mail from auth.users where id=NEW.id;
      NEW.nickname:=coalesce(nullif(split_part(coalesce(mail,''),'@',1),''),'會員');
    end if;
  end if;
  return NEW;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.award_growth_points(p_user_id uuid, p_amount integer, p_reason text, p_source_type text DEFAULT 'manual'::text, p_source_id text DEFAULT NULL::text, p_source_key text DEFAULT NULL::text, p_admin_user_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  new_points integer;
  old_points integer;
  old_level text;
  new_level text;
  level_name text;
begin
  if p_user_id is null or p_amount=0 then raise exception '積分資料無效'; end if;
  if p_source_key is not null and exists(select 1 from public.growth_point_transactions where source_key=p_source_key) then
    return coalesce((select growth_points from public.profiles where id=p_user_id),0);
  end if;
  select growth_points,growth_level into old_points,old_level from public.profiles where id=p_user_id for update;
  if old_points is null then raise exception '找不到會員'; end if;
  new_points:=old_points+p_amount;
  if new_points<0 then raise exception '積分不足，無法扣除'; end if;
  update public.profiles set growth_points=new_points where id=p_user_id;
  insert into public.growth_point_transactions(user_id,amount,reason,source_type,source_id,source_key,admin_user_id)
  values(p_user_id,p_amount,p_reason,p_source_type,p_source_id,p_source_key,p_admin_user_id);
  new_level:=public.refresh_growth_level(p_user_id);

  if p_source_type <> 'reward' then
    insert into public.notifications(user_id,title,content,type)
    values(
      p_user_id,
      case when p_amount>0 then '💎 獲得成長積分' else '💎 使用成長積分' end,
      case when p_amount>0 then '你獲得 +'||p_amount||' 積分：'||coalesce(p_reason,'')
           else '你使用 '||abs(p_amount)||' 積分：'||coalesce(p_reason,'') end,
      '成長'
    );
  end if;

  if coalesce(old_level,'newbie') is distinct from new_level then
    select name into level_name from public.growth_levels where code=new_level;
    insert into public.notifications(user_id,title,content,type)
    values(p_user_id,'🎉 會員等級升級！','恭喜你從「'||coalesce((select name from public.growth_levels where code=old_level),'新手')||'」升級為「'||coalesce(level_name,new_level)||'」！','成長');
  end if;
  return new_points;
end; $function$
;

CREATE OR REPLACE FUNCTION public.check_activity_badges(p_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=coalesce(p_user_id,auth.uid());
  v_count integer; v_points integer; v_no_show integer; v_unlocked integer:=0; b record;
begin
  if v_user is null then raise exception '請先登入'; end if;
  if p_user_id is not null and p_user_id<>auth.uid() and not exists(select 1 from public.profiles where id=auth.uid() and role='admin') then raise exception '沒有權限'; end if;
  select count(*) into v_count from public.competition_attendance where user_id=v_user and status in ('checked_in','late');
  select coalesce(sum(points_awarded)+sum(completion_points_awarded),0) into v_points from public.competition_attendance where user_id=v_user;
  select count(*) into v_no_show from public.competition_attendance where user_id=v_user and status='no_show';
  for b in select * from public.activity_badges where active=true loop
    if (b.requirement_type='first_activity' and v_count>=1)
       or (b.requirement_type='activity_count' and v_count>=b.requirement_value)
       or (b.requirement_type='total_points' and v_points>=b.requirement_value)
       or (b.requirement_type='perfect_attendance' and v_count>=b.requirement_value and v_no_show=0) then
      insert into public.user_activity_badges(user_id,badge_id) values(v_user,b.id) on conflict do nothing;
      if found then v_unlocked:=v_unlocked+1; end if;
    end if;
  end loop;
  return jsonb_build_object('success',true,'new_badges',v_unlocked,'activity_count',v_count,'activity_points',v_points);
end $function$
;

CREATE OR REPLACE FUNCTION public.check_competition_registration_rules()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.competitions%rowtype;
  active_count integer;
  next_status text;
begin
  select * into c from public.competitions where id=new.competition_id;
  if c.id is null then raise exception '找不到活動／比賽'; end if;
  if new.status in ('cancelled','rejected') then return new; end if;
  if c.registration_deadline is not null and now() > c.registration_deadline then
    raise exception '報名已截止';
  end if;
  if c.registration_capacity is not null and c.registration_capacity > 0 then
    select count(*) into active_count from public.competition_registrations
      where competition_id=new.competition_id
        and user_id<>new.user_id
        and status in ('active','pending','approved');
    if active_count >= c.registration_capacity then raise exception '報名名額已滿'; end if;
  end if;
  next_status := case when c.registration_approval then 'pending' else 'approved' end;
  if tg_op='INSERT' then new.status := next_status; end if;
  if tg_op='UPDATE' and new.status='active' then new.status := next_status; end if;
  return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.check_growth_achievements(p_user_id uuid DEFAULT auth.uid())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 a public.growth_achievements%rowtype;
 unlocked integer:=0;
 n integer:=0;
 pts integer:=0;
 streak integer:=0;
 days integer:=0;
begin
 if p_user_id is null then return 0; end if;
 select growth_points into pts from public.profiles where id=p_user_id;
 select count(*) into days from public.growth_activity_days where user_id=p_user_id and activity_date >= date_trunc('month',current_date)::date;
 if days=0 then select count(*) into days from public.growth_activity_days where user_id=p_user_id; end if;
 if exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=current_date) then
   n:=0; while exists(select 1 from public.growth_activity_days where user_id=p_user_id and activity_date=(current_date-n)) loop n:=n+1; end loop; streak:=n;
 end if;
 for a in select * from public.growth_achievements where active=true loop
   if exists(select 1 from public.growth_user_achievements where user_id=p_user_id and achievement_id=a.id) then continue; end if;
   n:=0;
   if a.achievement_type='registration_count' then
     select count(*) into n from public.competition_registrations where user_id=p_user_id and status in ('active','pending','approved');
   elsif a.achievement_type='result_place' then
     select count(*) into n from public.competition_results where user_id=p_user_id and place=1;
   elsif a.achievement_type='points' then n:=coalesce(pts,0);
   elsif a.achievement_type='active_days' then n:=days;
   elsif a.achievement_type='login_streak' then n:=streak;
   elsif a.achievement_type='registration_streak' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date >= current_date-6;
   elsif a.achievement_type='night_visit' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date=current_date and extract(hour from now()) between 0 and 4;
   elsif a.achievement_type='weekend_visit' then
     select count(*) into n from public.growth_activity_days d where d.user_id=p_user_id and d.activity_date=current_date and extract(isodow from current_date) in (6,7);
   end if;
   if n>=a.requirement_count then
     insert into public.growth_user_achievements(user_id,achievement_id) values(p_user_id,a.id) on conflict do nothing;
     if found then
       unlocked:=unlocked+1;
       insert into public.notifications(user_id,title,content,type)
       values(p_user_id,'🥚 彩蛋成就解鎖！','恭喜你發現「'||a.title||'」'||case when a.reward_points>0 then '，獲得 +'||a.reward_points||' 積分。' else '。' end,'成長');
       if a.reward_points>0 then perform public.award_growth_points(p_user_id,a.reward_points,'解鎖成就：'||a.title,'achievement',a.id::text,'achievement:'||a.id::text||':'||p_user_id::text,null); end if;
     end if;
   end if;
 end loop;
 return unlocked;
end; $function$
;

CREATE OR REPLACE FUNCTION public.checkin_competition(p_competition_id uuid, p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid := auth.uid();
  v_comp public.competitions%rowtype;
  v_reg public.competition_registrations%rowtype;
  v_att public.competition_attendance%rowtype;
  v_points integer := 0;
  v_status text := 'checked_in';
begin
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  select * into v_comp from public.competitions where id=p_competition_id and published=true;
  if not found then raise exception '找不到已公布的活動'; end if;
  if not coalesce(v_comp.checkin_enabled,false) then raise exception '此活動尚未開放簽到'; end if;
  if coalesce(v_comp.checkin_code,'') <> coalesce(trim(p_code),'') then raise exception '簽到碼錯誤'; end if;
  if v_comp.checkin_start_at is not null and now() < v_comp.checkin_start_at then raise exception '尚未到簽到時間'; end if;
  if v_comp.checkin_end_at is not null and now() > v_comp.checkin_end_at then raise exception '簽到時間已結束'; end if;

  select * into v_reg from public.competition_registrations
  where competition_id=p_competition_id and user_id=v_user and status in ('active','approved')
  order by created_at desc limit 1;
  if not found then raise exception '請先完成活動報名'; end if;

  select * into v_att from public.competition_attendance where competition_id=p_competition_id and user_id=v_user;
  if found and v_att.status in ('checked_in','late') then
    return jsonb_build_object('success',true,'already',true,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_att.points_awarded);
  end if;

  v_points := greatest(coalesce(v_comp.checkin_points,0),0);
  if v_att.id is null then
    insert into public.competition_attendance(competition_id,registration_id,user_id,status,checked_in_at,points_awarded)
    values(v_comp.id,v_reg.id,v_user,v_status,now(),v_points)
    returning * into v_att;
  else
    update public.competition_attendance set registration_id=v_reg.id,status=v_status,checked_in_at=now(),points_awarded=v_points,updated_at=now() where id=v_att.id returning * into v_att;
  end if;

  if v_points > 0 then
    update public.profiles
      set growth_points = coalesce(growth_points,0) + v_points
      where id = v_user;
    begin
      insert into public.growth_point_transactions(user_id,amount,reason,source_type)
        values(v_user,v_points,'活動簽到：' || v_comp.name,'activity_checkin');
    exception when others then
      null;
    end;
    update public.profiles p
      set growth_level = coalesce((select gl.code from public.growth_levels gl where gl.min_points <= p.growth_points order by gl.min_points desc limit 1), p.growth_level, 'newbie')
      where p.id=v_user;
  end if;

  begin
    perform public.record_growth_activity();
  exception when others then
    null;
  end;

  return jsonb_build_object('success',true,'already',false,'attendance_id',v_att.id,'status',v_att.status,'points_awarded',v_points);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.close_my_support_ticket(p_ticket_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  update public.support_tickets
     set status='closed', updated_at=now()
   where id=p_ticket_id
     and user_id=auth.uid()
     and status <> 'closed';
  return found;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.complete_growth_task(p_task_code text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); t growth_tasks%rowtype; n integer:=0; cycle text; completed boolean:=false;
begin
 if uid is null then raise exception '請先登入'; end if;
 select * into t from public.growth_tasks where code=p_task_code and active=true and (start_at is null or now()>=start_at) and (end_at is null or now()<=end_at);
 if t.id is null then raise exception '找不到任務'; end if;
 cycle:=case when t.cycle_type='daily' then to_char(now(),'YYYY-MM-DD') when t.cycle_type='weekly' then to_char(date_trunc('week',now()),'YYYY-MM-DD') else 'once' end;
 select exists(select 1 from public.growth_user_tasks where user_id=uid and task_id=t.id and cycle_key=cycle and completed_at is not null) into completed;
 if completed then return true; end if;
 if t.task_type='profile_complete' then select count(*) into n from public.profiles where id=uid and coalesce(nullif(trim(nickname),''),'')<>'';
 elsif t.task_type='first_registration' then select count(*) into n from public.competition_registrations where user_id=uid and status in ('active','pending','approved');
 elsif t.task_type='first_result' then select count(*) into n from public.competition_results r join public.competitions c on c.id=r.competition_id where r.user_id=uid and c.published=true;
 elsif t.task_type='registration_count' then select count(*) into n from public.competition_registrations where user_id=uid and status in ('active','pending','approved') and (t.cycle_type='one_time' or created_at >= case when t.cycle_type='daily' then date_trunc('day',now()) else date_trunc('week',now()) end);
 elsif t.task_type='result_count' then select count(*) into n from public.competition_results r join public.competitions c on c.id=r.competition_id where r.user_id=uid and c.published=true and (t.cycle_type='one_time' or r.created_at >= case when t.cycle_type='daily' then date_trunc('day',now()) else date_trunc('week',now()) end);
 end if;
 insert into public.growth_user_tasks(user_id,task_id,cycle_key,progress) values(uid,t.id,cycle,least(n,t.requirement_count)) on conflict(user_id,task_id,cycle_key) do update set progress=excluded.progress;
 if n>=t.requirement_count then
   update public.growth_user_tasks set completed_at=now(),progress=t.requirement_count where user_id=uid and task_id=t.id and cycle_key=cycle and completed_at is null;
   if t.reward_points>0 then perform public.award_growth_points(uid,t.reward_points,'完成任務：'||t.title,'task',t.id::text,'task:'||t.id::text||':'||uid::text||':'||cycle,null); end if;
   insert into public.notifications(user_id,title,content,type)
   values(uid,'🎯 任務完成！','你已完成「'||t.title||'」'||case when t.reward_points>0 then '，獲得 +'||t.reward_points||' 積分。' else '。' end,'成長');
   return true;
 end if;
 return false;
end; $function$
;

CREATE OR REPLACE FUNCTION public.create_cash_order(p_product_id uuid, p_quantity integer DEFAULT 1, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=auth.uid();
  v_product public.products%rowtype;
  v_order public.orders%rowtype;
  v_total numeric(12,2);
begin
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  if greatest(coalesce(p_quantity,0),0) < 1 then raise exception '購買數量至少為 1'; end if;

  select * into v_product from public.products where id=p_product_id and active=true for update;
  if not found then raise exception '商品不存在或目前未上架'; end if;
  if coalesce(v_product.price,0) < 0 then raise exception '商品價格無效'; end if;

  v_total:=round(coalesce(v_product.price,0)*p_quantity,2);
  insert into public.orders(user_id,status,payment_method,total_amount,note)
  values(v_user,'pending_payment','cash',v_total,left(coalesce(p_note,''),500))
  returning * into v_order;

  insert into public.order_items(order_id,product_id,product_name,unit_price,quantity,subtotal)
  values(v_order.id,v_product.id,v_product.name,v_product.price,p_quantity,v_total);

  begin
    insert into public.notifications(user_id,type,title,content)
    values(v_user,'訂單','🧾 訂單已建立','訂單 '||v_order.order_no||' 已建立，付款方式為線下現金，應付 NT$ '||to_char(v_total,'FM999,999,990.00')||'。');
  exception when others then null;
  end;

  return jsonb_build_object('success',true,'order_id',v_order.id,'order_no',v_order.order_no,'total_amount',v_total,'payment_method','cash');
end $function$
;

CREATE OR REPLACE FUNCTION public.ensure_visitor_profile()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
begin
  insert into public.profiles(id,role)
  values(NEW.id,'visitor')
  on conflict(id) do update set role='visitor';
  return NEW;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.growth_registration_reward()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
 if new.status in ('active','pending','approved') then
   perform public.award_growth_points(new.user_id,5,'完成活動／比賽報名','registration',new.id::text,'registration:'||new.id::text,null);
 end if;
 return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.growth_result_reward()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare pts integer:=10; published boolean;
begin
 if new.user_id is null then return new; end if;
 select c.published into published from public.competitions c where c.id=new.competition_id;
 if coalesce(published,false) then
   pts:=case when new.place=1 then 50 when new.place=2 then 30 when new.place=3 then 20 else 10 end;
   perform public.award_growth_points(new.user_id,pts,'比賽成績：第 '||new.place||' 名','result',new.id::text,'result:'||new.id::text,null);
 end if;
 return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.increment_download_count(p_file_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  UPDATE public.download_files
  SET
    download_count = COALESCE(download_count, 0) + 1,
    updated_at = now()
  WHERE id = p_file_id
    AND published = true;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.is_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select exists(select 1 from public.profiles where id=auth.uid() and role='admin'); $function$
;

CREATE OR REPLACE FUNCTION public.is_admin_user()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin');
$function$
;

CREATE OR REPLACE FUNCTION public.join_competition_waitlist(p_competition_id uuid, p_note text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user uuid:=auth.uid();
  v_comp public.competitions%rowtype;
  v_profile public.profiles%rowtype;
  v_email text;
  v_existing public.competition_waitlist%rowtype;
  v_registered integer;
  v_position integer;
  v_row public.competition_waitlist%rowtype;
begin
  if v_user is null then raise exception '請先登入會員帳號'; end if;
  select * into v_comp from public.competitions where id=p_competition_id and published=true;
  if not found then raise exception '找不到已公布的活動'; end if;
  if not coalesce(v_comp.waitlist_enabled,true) then raise exception '此活動未開放候補'; end if;
  if v_comp.registration_deadline is not null and now()>v_comp.registration_deadline then raise exception '報名已截止'; end if;
  if v_comp.registration_capacity is null then raise exception '此活動沒有設定名額上限'; end if;

  if exists(select 1 from public.competition_registrations r where r.competition_id=p_competition_id and r.user_id=v_user and r.status in ('active','approved','pending')) then
    raise exception '你已經有這場活動的報名紀錄';
  end if;
  select * into v_existing from public.competition_waitlist where competition_id=p_competition_id and user_id=v_user;
  if found and v_existing.status='waiting' then
    return jsonb_build_object('success',true,'already',true,'waitlist_id',v_existing.id,'position',v_existing.position,'status',v_existing.status);
  end if;

  select count(*)::integer into v_registered from public.competition_registrations
  where competition_id=p_competition_id and status in ('active','approved','pending');
  if v_registered < v_comp.registration_capacity then raise exception '目前仍有名額，可以直接報名'; end if;

  select * into v_profile from public.profiles where id=v_user;
  select email into v_email from auth.users where id=v_user;
  select coalesce(max(position),0)+1 into v_position from public.competition_waitlist where competition_id=p_competition_id;
  if found and v_existing.id is not null then
    update public.competition_waitlist set status='waiting',position=v_position,created_at=now(),promoted_at=null,note=nullif(trim(coalesce(p_note,'')),'') where id=v_existing.id returning * into v_row;
  else
    insert into public.competition_waitlist(competition_id,user_id,member_no,nickname,email,note,position)
    values(p_competition_id,v_user,v_profile.member_no,v_profile.nickname,v_email,nullif(trim(coalesce(p_note,'')),''),v_position)
    returning * into v_row;
  end if;
  return jsonb_build_object('success',true,'already',false,'waitlist_id',v_row.id,'position',v_row.position,'status',v_row.status);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.protect_profile_fields()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
    -- Admins may manage member profiles through the existing admin workflow.
    IF auth.uid() IS NOT NULL AND public.is_admin() THEN
        RETURN NEW;
    END IF;

    -- Identity, role, member number and account creation time are never
    -- writable by a regular member.
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.member_no IS DISTINCT FROM OLD.member_no
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
    END IF;

    -- Growth points/level are writable only by trusted database-owned
    -- SECURITY DEFINER routines. The invoking member's auth.uid() remains
    -- available to those routines for their own per-user/admin checks.
    IF (NEW.growth_points IS DISTINCT FROM OLD.growth_points
        OR NEW.growth_level IS DISTINCT FROM OLD.growth_level)
       AND current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'You are not allowed to modify protected profile fields.';
    END IF;

    RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.record_growth_activity()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare uid uuid:=auth.uid(); d date:=current_date; streak integer:=0; days integer:=0; cur date; new_achievements integer:=0;
begin
 if uid is null then raise exception '請先登入'; end if;
 insert into public.growth_activity_days(user_id,activity_date,source) values(uid,d,'visit') on conflict do nothing;
 select count(*) into days from public.growth_activity_days where user_id=uid and activity_date >= date_trunc('month',current_date)::date;
 cur:=d; while exists(select 1 from public.growth_activity_days where user_id=uid and activity_date=cur) loop streak:=streak+1; cur:=cur-1; end loop;
 new_achievements:=public.check_growth_achievements(uid);
 return jsonb_build_object('active_days',days,'login_streak',streak,'new_achievements',new_achievements);
end; $function$
;

CREATE OR REPLACE FUNCTION public.redeem_growth_reward(p_reward_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  uid uuid := auth.uid();
  r public.growth_rewards%rowtype;
  p public.profiles%rowtype;
  unlocked boolean := false;
  user_count integer := 0;
  coupon uuid;
  new_points integer;
  coupon_code text;
  coupon_expires timestamptz;
  level_ok boolean := false;
  now_ts timestamptz := now();
begin
  if uid is null then raise exception '請先登入'; end if;

  select * into r from public.growth_rewards
  where id=p_reward_id and enabled=true
  for update;
  if r.id is null then raise exception '找不到可兌換的獎勵'; end if;

  if r.available_from is not null and r.available_from > now_ts then
    raise exception '此獎勵尚未開始兌換';
  end if;
  if r.available_until is not null and r.available_until < now_ts then
    raise exception '此獎勵已結束兌換';
  end if;

  select * into p from public.profiles where id=uid for update;
  if p.id is null then raise exception '找不到會員'; end if;
  if coalesce(p.growth_points,0) < r.point_cost then
    raise exception '積分不足，還需要 % 點', r.point_cost-coalesce(p.growth_points,0);
  end if;

  select exists(
    select 1 from public.growth_levels g
    where g.code=r.min_level
      and g.min_points <= coalesce(p.growth_points,0)
  ) into level_ok;
  if r.min_level is not null and not level_ok then
    raise exception '會員等級不足，需達到 %', r.min_level;
  end if;

  if r.required_achievement_id is not null then
    select exists(
      select 1 from public.growth_user_achievements
      where user_id=uid and achievement_id=r.required_achievement_id
    ) into unlocked;
    if not unlocked then raise exception '尚未解鎖指定成就'; end if;
  end if;

  select count(*) into user_count
  from public.growth_reward_redemptions
  where reward_id=r.id and user_id=uid and status='redeemed';
  if r.user_limit is not null and user_count >= r.user_limit then
    raise exception '已達此獎勵的個人兌換上限';
  end if;
  if r.total_limit is not null and coalesce(r.redeemed_count,0) >= r.total_limit then
    raise exception '此獎勵已兌換完畢';
  end if;

  new_points := coalesce(p.growth_points,0) - r.point_cost;
  perform public.award_growth_points(
    uid,-r.point_cost,'兌換獎勵：'||r.title,'reward',r.id::text,
    'reward:'||r.id::text||':'||uid::text||':'||to_char(clock_timestamp(),'YYYYMMDDHH24MISSMS'),null
  );

  coupon_code := upper(substr(regexp_replace(coalesce(r.code,'REWARD'),'[^A-Za-z0-9]','','g'),1,12))
    || '-' || upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  if r.coupon_expires_days is not null then
    coupon_expires := now_ts + make_interval(days=>r.coupon_expires_days);
  elsif r.available_until is not null then
    coupon_expires := r.available_until;
  end if;

  insert into public.coupons(user_id,title,description,code,discount,expires_at)
  values(
    uid,
    coalesce(nullif(r.coupon_title,''),r.title),
    coalesce(r.coupon_description,r.description),
    coupon_code,
    r.coupon_discount,
    coupon_expires
  ) returning id into coupon;

  insert into public.growth_reward_redemptions(reward_id,user_id,point_cost,status,coupon_id)
  values(r.id,uid,r.point_cost,'redeemed',coupon);

  update public.growth_rewards
  set redeemed_count=coalesce(redeemed_count,0)+1, updated_at=now()
  where id=r.id;

  insert into public.notifications(user_id,title,content,type)
  values(uid,'🎁 獎勵兌換成功','你已使用 '||r.point_cost||' 點兌換「'||r.title||'」，優惠券已加入「我的 → 我的優惠券」。','優惠券');

  return jsonb_build_object(
    'success',true,
    'reward_id',r.id,
    'coupon_id',coupon,
    'remaining_points',new_points,
    'category',r.category
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.refresh_growth_level(p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lvl growth_levels%rowtype;
begin
 select * into lvl from public.growth_levels where min_points <= coalesce((select growth_points from public.profiles where id=p_user_id),0) order by min_points desc,sort_order desc limit 1;
 if lvl.code is null then lvl.code:='newbie'; end if;
 update public.profiles set growth_level=lvl.code where id=p_user_id;
 return lvl.code;
end; $function$
;

CREATE OR REPLACE FUNCTION public.set_competition_publish_time()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if NEW.published = true then
    NEW.published_at := now();
  else
    NEW.published_at := null;
  end if;
  return NEW;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.use_growth_coupon(p_coupon_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_user_id uuid := auth.uid();
  v_coupon public.coupons%rowtype;
begin
  if v_user_id is null then
    return jsonb_build_object('success', false, 'error', '請先登入');
  end if;
  select * into v_coupon from public.coupons where id=p_coupon_id for update;
  if not found then return jsonb_build_object('success', false, 'error', '找不到這張優惠券'); end if;
  if v_coupon.user_id <> v_user_id then return jsonb_build_object('success', false, 'error', '無權使用這張優惠券'); end if;
  if v_coupon.used then return jsonb_build_object('success', false, 'error', '這張優惠券已使用'); end if;
  if v_coupon.expires_at is not null and v_coupon.expires_at < now() then return jsonb_build_object('success', false, 'error', '這張優惠券已過期'); end if;
  update public.coupons set used=true, used_at=now() where id=v_coupon.id;
  insert into public.notifications(user_id,title,content,type)
  values(v_user_id,'🎟️ 優惠券已使用','你已使用優惠券：'||coalesce(v_coupon.title,v_coupon.code),'優惠券');
  return jsonb_build_object('success',true,'coupon_id',v_coupon.id,'code',v_coupon.code,'used_at',now());
end;
$function$
;

-- Existing Production aggregate view.
CREATE OR REPLACE VIEW public.activity_member_stats AS
 SELECT a.user_id,
    max(COALESCE(p.nickname, a.user_id::text)) AS nickname,
    count(*) FILTER (WHERE a.status = ANY (ARRAY['checked_in'::text, 'late'::text]))::integer AS attended_count,
    count(*) FILTER (WHERE a.status = 'late'::text)::integer AS late_count,
    count(*) FILTER (WHERE a.status = 'no_show'::text)::integer AS no_show_count,
    COALESCE(sum(a.points_awarded), 0::bigint)::integer AS checkin_points,
    COALESCE(sum(a.completion_points_awarded), 0::bigint)::integer AS completion_points,
    (COALESCE(sum(a.points_awarded), 0::bigint) + COALESCE(sum(a.completion_points_awarded), 0::bigint))::integer AS activity_points
   FROM competition_attendance a
     LEFT JOIN profiles p ON p.id = a.user_id
  GROUP BY a.user_id;

-- Existing Production trigger bindings.
-- pg_get_triggerdef catalog reconstruction; not pg_dump output.
CREATE TRIGGER trg_check_competition_registration_rules BEFORE INSERT OR UPDATE ON competition_registrations FOR EACH ROW EXECUTE FUNCTION check_competition_registration_rules();

CREATE TRIGGER trg_growth_registration_reward AFTER INSERT ON competition_registrations FOR EACH ROW EXECUTE FUNCTION growth_registration_reward();

CREATE TRIGGER trg_growth_result_reward AFTER INSERT ON competition_results FOR EACH ROW EXECUTE FUNCTION growth_result_reward();

CREATE TRIGGER trg_competition_publish_time BEFORE INSERT OR UPDATE OF published ON competitions FOR EACH ROW EXECUTE FUNCTION set_competition_publish_time();

CREATE TRIGGER trg_profiles_member_no BEFORE INSERT ON profiles FOR EACH ROW EXECUTE FUNCTION assign_member_no_and_nickname();

CREATE TRIGGER trg_protect_profile_fields BEFORE UPDATE ON profiles FOR EACH ROW EXECUTE FUNCTION protect_profile_fields();

CREATE TRIGGER trg_visitor_accounts_profile AFTER INSERT ON visitor_accounts FOR EACH ROW EXECUTE FUNCTION ensure_visitor_profile();


-- Production RLS policies and table grants.
CREATE POLICY activity_badges_public_select ON public.activity_badges AS permissive FOR SELECT TO authenticated USING (((active = true) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY ai_announcement_generations_owner_insert ON public.ai_announcement_generations AS permissive FOR INSERT TO public WITH CHECK ((auth.uid() = user_id));
CREATE POLICY ai_announcement_generations_owner_select ON public.ai_announcement_generations AS permissive FOR SELECT TO public USING ((auth.uid() = user_id));
CREATE POLICY announcement_read_owner_insert ON public.announcement_reads AS permissive FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY announcement_read_owner_select ON public.announcement_reads AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY announcement_admin_all ON public.announcements AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY announcement_authenticated_read ON public.announcements AS permissive FOR SELECT TO authenticated USING (true);
CREATE POLICY announcement_public_published_read ON public.announcements AS permissive FOR SELECT TO anon USING (((published = true) AND (published_at <= now())));
CREATE POLICY "Admins can delete app releases" ON public.app_releases AS permissive FOR DELETE TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY "Admins can insert app releases" ON public.app_releases AS permissive FOR INSERT TO authenticated WITH CHECK (((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))) AND ((created_by IS NULL) OR (created_by = auth.uid()))));
CREATE POLICY "Admins can read all app releases" ON public.app_releases AS permissive FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY "Admins can update app releases" ON public.app_releases AS permissive FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY "Public can read published app releases" ON public.app_releases AS permissive FOR SELECT TO anon, authenticated USING ((published = true));
CREATE POLICY attendance_admin_all ON public.competition_attendance AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY attendance_member_select ON public.competition_attendance AS permissive FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY competition_categories_admin_all ON public.competition_categories AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY competition_categories_admin_delete ON public.competition_categories AS permissive FOR DELETE TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));
CREATE POLICY competition_categories_admin_insert ON public.competition_categories AS permissive FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));
CREATE POLICY competition_categories_admin_update ON public.competition_categories AS permissive FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));
CREATE POLICY competition_categories_public_select ON public.competition_categories AS permissive FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY competition_registrations_delete ON public.competition_registrations AS permissive FOR DELETE TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_insert ON public.competition_registrations AS permissive FOR INSERT TO authenticated WITH CHECK (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_owner_delete ON public.competition_registrations AS permissive FOR DELETE TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_owner_insert ON public.competition_registrations AS permissive FOR INSERT TO authenticated WITH CHECK (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_owner_select ON public.competition_registrations AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_owner_update ON public.competition_registrations AS permissive FOR UPDATE TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))))) WITH CHECK (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_select ON public.competition_registrations AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_registrations_update ON public.competition_registrations AS permissive FOR UPDATE TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))))) WITH CHECK (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY competition_result_admin_all ON public.competition_results AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY competition_result_public_read ON public.competition_results AS permissive FOR SELECT TO public USING ((is_admin() OR (user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM competitions c
  WHERE ((c.id = competition_results.competition_id) AND (c.published = true) AND ((c.published_at IS NULL) OR (c.published_at <= now())))))));
CREATE POLICY reward_grants_admin_all ON public.competition_reward_grants AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY reward_grants_member_select ON public.competition_reward_grants AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY reward_rules_admin_all ON public.competition_reward_rules AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY reward_rules_member_select ON public.competition_reward_rules AS permissive FOR SELECT TO authenticated USING (true);
CREATE POLICY waitlist_admin_all ON public.competition_waitlist AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY waitlist_member_select ON public.competition_waitlist AS permissive FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY competition_admin_all ON public.competitions AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY competition_public_read ON public.competitions AS permissive FOR SELECT TO public USING ((is_admin() OR ((published = true) AND ((published_at IS NULL) OR (published_at <= now())))));
CREATE POLICY coupon_admin_all ON public.coupons AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY coupon_owner_read ON public.coupons AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY "Users can refresh their own Android push tokens" ON public.device_push_tokens AS permissive FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
CREATE POLICY "Users can register their own Android push tokens" ON public.device_push_tokens AS permissive FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY "Users can view their own Android push tokens" ON public.device_push_tokens AS permissive FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY download_files_admin_all ON public.download_files AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY download_files_public_select ON public.download_files AS permissive FOR SELECT TO authenticated USING (((published = true) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY form_answers_admin_all ON public.form_answers AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY form_answers_insert ON public.form_answers AS permissive FOR INSERT TO public WITH CHECK ((EXISTS ( SELECT 1
   FROM form_responses r
  WHERE ((r.id = form_answers.response_id) AND ((r.user_id = auth.uid()) OR (r.user_id IS NULL))))));
CREATE POLICY form_answers_owner_read ON public.form_answers AS permissive FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM form_responses r
  WHERE ((r.id = form_answers.response_id) AND ((r.user_id = auth.uid()) OR is_admin())))));
CREATE POLICY form_questions_admin_all ON public.form_questions AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY form_questions_public_read ON public.form_questions AS permissive FOR SELECT TO public USING ((EXISTS ( SELECT 1
   FROM forms f
  WHERE ((f.id = form_questions.form_id) AND ((f.published = true) OR is_admin())))));
CREATE POLICY form_responses_admin_all ON public.form_responses AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY form_responses_insert ON public.form_responses AS permissive FOR INSERT TO public WITH CHECK (((EXISTS ( SELECT 1
   FROM forms f
  WHERE ((f.id = form_responses.form_id) AND (f.published = true)))) AND ((user_id IS NULL) OR (user_id = auth.uid()))));
CREATE POLICY form_responses_owner_read ON public.form_responses AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY forms_admin_all ON public.forms AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY forms_public_read ON public.forms AS permissive FOR SELECT TO public USING (((published = true) OR is_admin()));
CREATE POLICY growth_achievement_unlock_history_admin_all ON public.growth_achievement_unlock_history AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_achievements_admin_all ON public.growth_achievements AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_achievements_read ON public.growth_achievements AS permissive FOR SELECT TO authenticated USING ((active OR is_admin()));
CREATE POLICY growth_activity_days_owner ON public.growth_activity_days AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY growth_activity_days_select_own ON public.growth_activity_days AS permissive FOR SELECT TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY growth_levels_public_read ON public.growth_levels AS permissive FOR SELECT TO authenticated USING (true);
CREATE POLICY growth_points_admin_all ON public.growth_point_transactions AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_points_owner_read ON public.growth_point_transactions AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY growth_reset_history_admin_all ON public.growth_reset_history AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_reward_redemptions_admin_all ON public.growth_reward_redemptions AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_reward_redemptions_owner_read ON public.growth_reward_redemptions AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY growth_rewards_admin_all ON public.growth_rewards AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_rewards_read ON public.growth_rewards AS permissive FOR SELECT TO authenticated USING ((enabled OR is_admin()));
CREATE POLICY growth_tasks_admin_all ON public.growth_tasks AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY growth_tasks_read ON public.growth_tasks AS permissive FOR SELECT TO authenticated USING ((active OR is_admin()));
CREATE POLICY growth_user_achievements_owner ON public.growth_user_achievements AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY growth_user_tasks_owner ON public.growth_user_tasks AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY notification_admin_all ON public.notifications AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY notification_owner_delete ON public.notifications AS permissive FOR DELETE TO authenticated USING ((user_id = auth.uid()));
CREATE POLICY notification_owner_read ON public.notifications AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY notification_owner_update ON public.notifications AS permissive FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));
CREATE POLICY order_items_admin_all ON public.order_items AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));
CREATE POLICY order_items_member_select ON public.order_items AS permissive FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM orders o
  WHERE ((o.id = order_items.order_id) AND ((o.user_id = auth.uid()) OR (EXISTS ( SELECT 1
           FROM profiles
          WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))))))));
CREATE POLICY orders_admin_all ON public.orders AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text)))));
CREATE POLICY orders_member_select ON public.orders AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'admin'::text))))));
CREATE POLICY product_admin_all ON public.products AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY product_public_read ON public.products AS permissive FOR SELECT TO public USING ((is_admin() OR (active = true)));
CREATE POLICY profile_admin_all ON public.profiles AS permissive FOR ALL TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY profile_self_read ON public.profiles AS permissive FOR SELECT TO authenticated USING (((id = auth.uid()) OR is_admin()));
CREATE POLICY profile_self_update ON public.profiles AS permissive FOR UPDATE TO authenticated USING ((id = auth.uid())) WITH CHECK (((id = auth.uid()) AND (role = 'visitor'::text)));
CREATE POLICY quick_links_admin_all ON public.quick_links AS permissive FOR ALL TO public USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY quick_links_public_read ON public.quick_links AS permissive FOR SELECT TO public USING ((visible = true));
CREATE POLICY site_admin_update ON public.site_settings AS permissive FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY site_public_read ON public.site_settings AS permissive FOR SELECT TO public USING (true);
CREATE POLICY ticket_admin_all ON public.support_tickets AS permissive FOR UPDATE TO authenticated USING (is_admin()) WITH CHECK (is_admin());
CREATE POLICY ticket_admin_delete ON public.support_tickets AS permissive FOR DELETE TO authenticated USING (is_admin());
CREATE POLICY ticket_owner_insert ON public.support_tickets AS permissive FOR INSERT TO authenticated WITH CHECK ((user_id = auth.uid()));
CREATE POLICY ticket_owner_read ON public.support_tickets AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR is_admin()));
CREATE POLICY user_activity_badges_admin_all ON public.user_activity_badges AS permissive FOR ALL TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY user_activity_badges_member_select ON public.user_activity_badges AS permissive FOR SELECT TO authenticated USING (((user_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text))))));
CREATE POLICY videos_admin_read ON public.videos AS permissive FOR SELECT TO authenticated USING (is_admin_user());
CREATE POLICY videos_public_read ON public.videos AS permissive FOR SELECT TO public USING ((published = true));
CREATE POLICY visitor_admin_read ON public.visitor_accounts AS permissive FOR SELECT TO authenticated USING (is_admin());

-- Table grants

GRANT DELETE ON TABLE public.activity_badges TO anon;
GRANT INSERT ON TABLE public.activity_badges TO anon;
GRANT REFERENCES ON TABLE public.activity_badges TO anon;
GRANT SELECT ON TABLE public.activity_badges TO anon;
GRANT TRIGGER ON TABLE public.activity_badges TO anon;
GRANT TRUNCATE ON TABLE public.activity_badges TO anon;
GRANT UPDATE ON TABLE public.activity_badges TO anon;
GRANT DELETE ON TABLE public.activity_badges TO authenticated;
GRANT INSERT ON TABLE public.activity_badges TO authenticated;
GRANT REFERENCES ON TABLE public.activity_badges TO authenticated;
GRANT SELECT ON TABLE public.activity_badges TO authenticated;
GRANT TRIGGER ON TABLE public.activity_badges TO authenticated;
GRANT TRUNCATE ON TABLE public.activity_badges TO authenticated;
GRANT UPDATE ON TABLE public.activity_badges TO authenticated;
GRANT DELETE ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.activity_badges TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.activity_badges TO service_role;
GRANT INSERT ON TABLE public.activity_badges TO service_role;
GRANT REFERENCES ON TABLE public.activity_badges TO service_role;
GRANT SELECT ON TABLE public.activity_badges TO service_role;
GRANT TRIGGER ON TABLE public.activity_badges TO service_role;
GRANT TRUNCATE ON TABLE public.activity_badges TO service_role;
GRANT UPDATE ON TABLE public.activity_badges TO service_role;
GRANT DELETE ON TABLE public.activity_member_stats TO anon;
GRANT INSERT ON TABLE public.activity_member_stats TO anon;
GRANT REFERENCES ON TABLE public.activity_member_stats TO anon;
GRANT SELECT ON TABLE public.activity_member_stats TO anon;
GRANT TRIGGER ON TABLE public.activity_member_stats TO anon;
GRANT TRUNCATE ON TABLE public.activity_member_stats TO anon;
GRANT UPDATE ON TABLE public.activity_member_stats TO anon;
GRANT DELETE ON TABLE public.activity_member_stats TO authenticated;
GRANT INSERT ON TABLE public.activity_member_stats TO authenticated;
GRANT REFERENCES ON TABLE public.activity_member_stats TO authenticated;
GRANT SELECT ON TABLE public.activity_member_stats TO authenticated;
GRANT TRIGGER ON TABLE public.activity_member_stats TO authenticated;
GRANT TRUNCATE ON TABLE public.activity_member_stats TO authenticated;
GRANT UPDATE ON TABLE public.activity_member_stats TO authenticated;
GRANT DELETE ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.activity_member_stats TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.activity_member_stats TO service_role;
GRANT INSERT ON TABLE public.activity_member_stats TO service_role;
GRANT REFERENCES ON TABLE public.activity_member_stats TO service_role;
GRANT SELECT ON TABLE public.activity_member_stats TO service_role;
GRANT TRIGGER ON TABLE public.activity_member_stats TO service_role;
GRANT TRUNCATE ON TABLE public.activity_member_stats TO service_role;
GRANT UPDATE ON TABLE public.activity_member_stats TO service_role;
GRANT DELETE ON TABLE public.ai_announcement_generations TO anon;
GRANT INSERT ON TABLE public.ai_announcement_generations TO anon;
GRANT REFERENCES ON TABLE public.ai_announcement_generations TO anon;
GRANT SELECT ON TABLE public.ai_announcement_generations TO anon;
GRANT TRIGGER ON TABLE public.ai_announcement_generations TO anon;
GRANT TRUNCATE ON TABLE public.ai_announcement_generations TO anon;
GRANT UPDATE ON TABLE public.ai_announcement_generations TO anon;
GRANT DELETE ON TABLE public.ai_announcement_generations TO authenticated;
GRANT INSERT ON TABLE public.ai_announcement_generations TO authenticated;
GRANT REFERENCES ON TABLE public.ai_announcement_generations TO authenticated;
GRANT SELECT ON TABLE public.ai_announcement_generations TO authenticated;
GRANT TRIGGER ON TABLE public.ai_announcement_generations TO authenticated;
GRANT TRUNCATE ON TABLE public.ai_announcement_generations TO authenticated;
GRANT UPDATE ON TABLE public.ai_announcement_generations TO authenticated;
GRANT DELETE ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.ai_announcement_generations TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.ai_announcement_generations TO service_role;
GRANT INSERT ON TABLE public.ai_announcement_generations TO service_role;
GRANT REFERENCES ON TABLE public.ai_announcement_generations TO service_role;
GRANT SELECT ON TABLE public.ai_announcement_generations TO service_role;
GRANT TRIGGER ON TABLE public.ai_announcement_generations TO service_role;
GRANT TRUNCATE ON TABLE public.ai_announcement_generations TO service_role;
GRANT UPDATE ON TABLE public.ai_announcement_generations TO service_role;
GRANT DELETE ON TABLE public.announcement_reads TO anon;
GRANT INSERT ON TABLE public.announcement_reads TO anon;
GRANT REFERENCES ON TABLE public.announcement_reads TO anon;
GRANT SELECT ON TABLE public.announcement_reads TO anon;
GRANT TRIGGER ON TABLE public.announcement_reads TO anon;
GRANT TRUNCATE ON TABLE public.announcement_reads TO anon;
GRANT UPDATE ON TABLE public.announcement_reads TO anon;
GRANT DELETE ON TABLE public.announcement_reads TO authenticated;
GRANT INSERT ON TABLE public.announcement_reads TO authenticated;
GRANT REFERENCES ON TABLE public.announcement_reads TO authenticated;
GRANT SELECT ON TABLE public.announcement_reads TO authenticated;
GRANT TRIGGER ON TABLE public.announcement_reads TO authenticated;
GRANT TRUNCATE ON TABLE public.announcement_reads TO authenticated;
GRANT UPDATE ON TABLE public.announcement_reads TO authenticated;
GRANT DELETE ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.announcement_reads TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.announcement_reads TO service_role;
GRANT INSERT ON TABLE public.announcement_reads TO service_role;
GRANT REFERENCES ON TABLE public.announcement_reads TO service_role;
GRANT SELECT ON TABLE public.announcement_reads TO service_role;
GRANT TRIGGER ON TABLE public.announcement_reads TO service_role;
GRANT TRUNCATE ON TABLE public.announcement_reads TO service_role;
GRANT UPDATE ON TABLE public.announcement_reads TO service_role;
GRANT SELECT ON TABLE public.announcements TO anon;
GRANT DELETE ON TABLE public.announcements TO authenticated;
GRANT INSERT ON TABLE public.announcements TO authenticated;
GRANT SELECT ON TABLE public.announcements TO authenticated;
GRANT UPDATE ON TABLE public.announcements TO authenticated;
GRANT DELETE ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.announcements TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.announcements TO service_role;
GRANT INSERT ON TABLE public.announcements TO service_role;
GRANT REFERENCES ON TABLE public.announcements TO service_role;
GRANT SELECT ON TABLE public.announcements TO service_role;
GRANT TRIGGER ON TABLE public.announcements TO service_role;
GRANT TRUNCATE ON TABLE public.announcements TO service_role;
GRANT UPDATE ON TABLE public.announcements TO service_role;
GRANT DELETE ON TABLE public.app_releases TO anon;
GRANT INSERT ON TABLE public.app_releases TO anon;
GRANT REFERENCES ON TABLE public.app_releases TO anon;
GRANT SELECT ON TABLE public.app_releases TO anon;
GRANT TRIGGER ON TABLE public.app_releases TO anon;
GRANT TRUNCATE ON TABLE public.app_releases TO anon;
GRANT UPDATE ON TABLE public.app_releases TO anon;
GRANT DELETE ON TABLE public.app_releases TO authenticated;
GRANT INSERT ON TABLE public.app_releases TO authenticated;
GRANT REFERENCES ON TABLE public.app_releases TO authenticated;
GRANT SELECT ON TABLE public.app_releases TO authenticated;
GRANT TRIGGER ON TABLE public.app_releases TO authenticated;
GRANT TRUNCATE ON TABLE public.app_releases TO authenticated;
GRANT UPDATE ON TABLE public.app_releases TO authenticated;
GRANT DELETE ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.app_releases TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.app_releases TO service_role;
GRANT INSERT ON TABLE public.app_releases TO service_role;
GRANT REFERENCES ON TABLE public.app_releases TO service_role;
GRANT SELECT ON TABLE public.app_releases TO service_role;
GRANT TRIGGER ON TABLE public.app_releases TO service_role;
GRANT TRUNCATE ON TABLE public.app_releases TO service_role;
GRANT UPDATE ON TABLE public.app_releases TO service_role;
GRANT DELETE ON TABLE public.competition_attendance TO anon;
GRANT INSERT ON TABLE public.competition_attendance TO anon;
GRANT REFERENCES ON TABLE public.competition_attendance TO anon;
GRANT SELECT ON TABLE public.competition_attendance TO anon;
GRANT TRIGGER ON TABLE public.competition_attendance TO anon;
GRANT TRUNCATE ON TABLE public.competition_attendance TO anon;
GRANT UPDATE ON TABLE public.competition_attendance TO anon;
GRANT DELETE ON TABLE public.competition_attendance TO authenticated;
GRANT INSERT ON TABLE public.competition_attendance TO authenticated;
GRANT REFERENCES ON TABLE public.competition_attendance TO authenticated;
GRANT SELECT ON TABLE public.competition_attendance TO authenticated;
GRANT TRIGGER ON TABLE public.competition_attendance TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_attendance TO authenticated;
GRANT UPDATE ON TABLE public.competition_attendance TO authenticated;
GRANT DELETE ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_attendance TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_attendance TO service_role;
GRANT INSERT ON TABLE public.competition_attendance TO service_role;
GRANT REFERENCES ON TABLE public.competition_attendance TO service_role;
GRANT SELECT ON TABLE public.competition_attendance TO service_role;
GRANT TRIGGER ON TABLE public.competition_attendance TO service_role;
GRANT TRUNCATE ON TABLE public.competition_attendance TO service_role;
GRANT UPDATE ON TABLE public.competition_attendance TO service_role;
GRANT DELETE ON TABLE public.competition_categories TO anon;
GRANT INSERT ON TABLE public.competition_categories TO anon;
GRANT REFERENCES ON TABLE public.competition_categories TO anon;
GRANT SELECT ON TABLE public.competition_categories TO anon;
GRANT TRIGGER ON TABLE public.competition_categories TO anon;
GRANT TRUNCATE ON TABLE public.competition_categories TO anon;
GRANT UPDATE ON TABLE public.competition_categories TO anon;
GRANT DELETE ON TABLE public.competition_categories TO authenticated;
GRANT INSERT ON TABLE public.competition_categories TO authenticated;
GRANT REFERENCES ON TABLE public.competition_categories TO authenticated;
GRANT SELECT ON TABLE public.competition_categories TO authenticated;
GRANT TRIGGER ON TABLE public.competition_categories TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_categories TO authenticated;
GRANT UPDATE ON TABLE public.competition_categories TO authenticated;
GRANT DELETE ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_categories TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_categories TO service_role;
GRANT INSERT ON TABLE public.competition_categories TO service_role;
GRANT REFERENCES ON TABLE public.competition_categories TO service_role;
GRANT SELECT ON TABLE public.competition_categories TO service_role;
GRANT TRIGGER ON TABLE public.competition_categories TO service_role;
GRANT TRUNCATE ON TABLE public.competition_categories TO service_role;
GRANT UPDATE ON TABLE public.competition_categories TO service_role;
GRANT DELETE ON TABLE public.competition_registrations TO anon;
GRANT INSERT ON TABLE public.competition_registrations TO anon;
GRANT REFERENCES ON TABLE public.competition_registrations TO anon;
GRANT SELECT ON TABLE public.competition_registrations TO anon;
GRANT TRIGGER ON TABLE public.competition_registrations TO anon;
GRANT TRUNCATE ON TABLE public.competition_registrations TO anon;
GRANT UPDATE ON TABLE public.competition_registrations TO anon;
GRANT DELETE ON TABLE public.competition_registrations TO authenticated;
GRANT INSERT ON TABLE public.competition_registrations TO authenticated;
GRANT REFERENCES ON TABLE public.competition_registrations TO authenticated;
GRANT SELECT ON TABLE public.competition_registrations TO authenticated;
GRANT TRIGGER ON TABLE public.competition_registrations TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_registrations TO authenticated;
GRANT UPDATE ON TABLE public.competition_registrations TO authenticated;
GRANT DELETE ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_registrations TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_registrations TO service_role;
GRANT INSERT ON TABLE public.competition_registrations TO service_role;
GRANT REFERENCES ON TABLE public.competition_registrations TO service_role;
GRANT SELECT ON TABLE public.competition_registrations TO service_role;
GRANT TRIGGER ON TABLE public.competition_registrations TO service_role;
GRANT TRUNCATE ON TABLE public.competition_registrations TO service_role;
GRANT UPDATE ON TABLE public.competition_registrations TO service_role;
GRANT DELETE ON TABLE public.competition_results TO anon;
GRANT INSERT ON TABLE public.competition_results TO anon;
GRANT REFERENCES ON TABLE public.competition_results TO anon;
GRANT SELECT ON TABLE public.competition_results TO anon;
GRANT TRIGGER ON TABLE public.competition_results TO anon;
GRANT TRUNCATE ON TABLE public.competition_results TO anon;
GRANT UPDATE ON TABLE public.competition_results TO anon;
GRANT DELETE ON TABLE public.competition_results TO authenticated;
GRANT INSERT ON TABLE public.competition_results TO authenticated;
GRANT REFERENCES ON TABLE public.competition_results TO authenticated;
GRANT SELECT ON TABLE public.competition_results TO authenticated;
GRANT TRIGGER ON TABLE public.competition_results TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_results TO authenticated;
GRANT UPDATE ON TABLE public.competition_results TO authenticated;
GRANT DELETE ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_results TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_results TO service_role;
GRANT INSERT ON TABLE public.competition_results TO service_role;
GRANT REFERENCES ON TABLE public.competition_results TO service_role;
GRANT SELECT ON TABLE public.competition_results TO service_role;
GRANT TRIGGER ON TABLE public.competition_results TO service_role;
GRANT TRUNCATE ON TABLE public.competition_results TO service_role;
GRANT UPDATE ON TABLE public.competition_results TO service_role;
GRANT DELETE ON TABLE public.competition_reward_grants TO anon;
GRANT INSERT ON TABLE public.competition_reward_grants TO anon;
GRANT REFERENCES ON TABLE public.competition_reward_grants TO anon;
GRANT SELECT ON TABLE public.competition_reward_grants TO anon;
GRANT TRIGGER ON TABLE public.competition_reward_grants TO anon;
GRANT TRUNCATE ON TABLE public.competition_reward_grants TO anon;
GRANT UPDATE ON TABLE public.competition_reward_grants TO anon;
GRANT DELETE ON TABLE public.competition_reward_grants TO authenticated;
GRANT INSERT ON TABLE public.competition_reward_grants TO authenticated;
GRANT REFERENCES ON TABLE public.competition_reward_grants TO authenticated;
GRANT SELECT ON TABLE public.competition_reward_grants TO authenticated;
GRANT TRIGGER ON TABLE public.competition_reward_grants TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_reward_grants TO authenticated;
GRANT UPDATE ON TABLE public.competition_reward_grants TO authenticated;
GRANT DELETE ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_reward_grants TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_reward_grants TO service_role;
GRANT INSERT ON TABLE public.competition_reward_grants TO service_role;
GRANT REFERENCES ON TABLE public.competition_reward_grants TO service_role;
GRANT SELECT ON TABLE public.competition_reward_grants TO service_role;
GRANT TRIGGER ON TABLE public.competition_reward_grants TO service_role;
GRANT TRUNCATE ON TABLE public.competition_reward_grants TO service_role;
GRANT UPDATE ON TABLE public.competition_reward_grants TO service_role;
GRANT DELETE ON TABLE public.competition_reward_rules TO anon;
GRANT INSERT ON TABLE public.competition_reward_rules TO anon;
GRANT REFERENCES ON TABLE public.competition_reward_rules TO anon;
GRANT SELECT ON TABLE public.competition_reward_rules TO anon;
GRANT TRIGGER ON TABLE public.competition_reward_rules TO anon;
GRANT TRUNCATE ON TABLE public.competition_reward_rules TO anon;
GRANT UPDATE ON TABLE public.competition_reward_rules TO anon;
GRANT DELETE ON TABLE public.competition_reward_rules TO authenticated;
GRANT INSERT ON TABLE public.competition_reward_rules TO authenticated;
GRANT REFERENCES ON TABLE public.competition_reward_rules TO authenticated;
GRANT SELECT ON TABLE public.competition_reward_rules TO authenticated;
GRANT TRIGGER ON TABLE public.competition_reward_rules TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_reward_rules TO authenticated;
GRANT UPDATE ON TABLE public.competition_reward_rules TO authenticated;
GRANT DELETE ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_reward_rules TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_reward_rules TO service_role;
GRANT INSERT ON TABLE public.competition_reward_rules TO service_role;
GRANT REFERENCES ON TABLE public.competition_reward_rules TO service_role;
GRANT SELECT ON TABLE public.competition_reward_rules TO service_role;
GRANT TRIGGER ON TABLE public.competition_reward_rules TO service_role;
GRANT TRUNCATE ON TABLE public.competition_reward_rules TO service_role;
GRANT UPDATE ON TABLE public.competition_reward_rules TO service_role;
GRANT DELETE ON TABLE public.competition_waitlist TO anon;
GRANT INSERT ON TABLE public.competition_waitlist TO anon;
GRANT REFERENCES ON TABLE public.competition_waitlist TO anon;
GRANT SELECT ON TABLE public.competition_waitlist TO anon;
GRANT TRIGGER ON TABLE public.competition_waitlist TO anon;
GRANT TRUNCATE ON TABLE public.competition_waitlist TO anon;
GRANT UPDATE ON TABLE public.competition_waitlist TO anon;
GRANT DELETE ON TABLE public.competition_waitlist TO authenticated;
GRANT INSERT ON TABLE public.competition_waitlist TO authenticated;
GRANT REFERENCES ON TABLE public.competition_waitlist TO authenticated;
GRANT SELECT ON TABLE public.competition_waitlist TO authenticated;
GRANT TRIGGER ON TABLE public.competition_waitlist TO authenticated;
GRANT TRUNCATE ON TABLE public.competition_waitlist TO authenticated;
GRANT UPDATE ON TABLE public.competition_waitlist TO authenticated;
GRANT DELETE ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competition_waitlist TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competition_waitlist TO service_role;
GRANT INSERT ON TABLE public.competition_waitlist TO service_role;
GRANT REFERENCES ON TABLE public.competition_waitlist TO service_role;
GRANT SELECT ON TABLE public.competition_waitlist TO service_role;
GRANT TRIGGER ON TABLE public.competition_waitlist TO service_role;
GRANT TRUNCATE ON TABLE public.competition_waitlist TO service_role;
GRANT UPDATE ON TABLE public.competition_waitlist TO service_role;
GRANT DELETE ON TABLE public.competitions TO anon;
GRANT INSERT ON TABLE public.competitions TO anon;
GRANT REFERENCES ON TABLE public.competitions TO anon;
GRANT SELECT ON TABLE public.competitions TO anon;
GRANT TRIGGER ON TABLE public.competitions TO anon;
GRANT TRUNCATE ON TABLE public.competitions TO anon;
GRANT UPDATE ON TABLE public.competitions TO anon;
GRANT DELETE ON TABLE public.competitions TO authenticated;
GRANT INSERT ON TABLE public.competitions TO authenticated;
GRANT REFERENCES ON TABLE public.competitions TO authenticated;
GRANT SELECT ON TABLE public.competitions TO authenticated;
GRANT TRIGGER ON TABLE public.competitions TO authenticated;
GRANT TRUNCATE ON TABLE public.competitions TO authenticated;
GRANT UPDATE ON TABLE public.competitions TO authenticated;
GRANT DELETE ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.competitions TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.competitions TO service_role;
GRANT INSERT ON TABLE public.competitions TO service_role;
GRANT REFERENCES ON TABLE public.competitions TO service_role;
GRANT SELECT ON TABLE public.competitions TO service_role;
GRANT TRIGGER ON TABLE public.competitions TO service_role;
GRANT TRUNCATE ON TABLE public.competitions TO service_role;
GRANT UPDATE ON TABLE public.competitions TO service_role;
GRANT DELETE ON TABLE public.coupons TO anon;
GRANT INSERT ON TABLE public.coupons TO anon;
GRANT REFERENCES ON TABLE public.coupons TO anon;
GRANT SELECT ON TABLE public.coupons TO anon;
GRANT TRIGGER ON TABLE public.coupons TO anon;
GRANT TRUNCATE ON TABLE public.coupons TO anon;
GRANT UPDATE ON TABLE public.coupons TO anon;
GRANT DELETE ON TABLE public.coupons TO authenticated;
GRANT INSERT ON TABLE public.coupons TO authenticated;
GRANT REFERENCES ON TABLE public.coupons TO authenticated;
GRANT SELECT ON TABLE public.coupons TO authenticated;
GRANT TRIGGER ON TABLE public.coupons TO authenticated;
GRANT TRUNCATE ON TABLE public.coupons TO authenticated;
GRANT UPDATE ON TABLE public.coupons TO authenticated;
GRANT DELETE ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.coupons TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.coupons TO service_role;
GRANT INSERT ON TABLE public.coupons TO service_role;
GRANT REFERENCES ON TABLE public.coupons TO service_role;
GRANT SELECT ON TABLE public.coupons TO service_role;
GRANT TRIGGER ON TABLE public.coupons TO service_role;
GRANT TRUNCATE ON TABLE public.coupons TO service_role;
GRANT UPDATE ON TABLE public.coupons TO service_role;
GRANT DELETE ON TABLE public.device_push_tokens TO anon;
GRANT INSERT ON TABLE public.device_push_tokens TO anon;
GRANT REFERENCES ON TABLE public.device_push_tokens TO anon;
GRANT SELECT ON TABLE public.device_push_tokens TO anon;
GRANT TRIGGER ON TABLE public.device_push_tokens TO anon;
GRANT TRUNCATE ON TABLE public.device_push_tokens TO anon;
GRANT UPDATE ON TABLE public.device_push_tokens TO anon;
GRANT DELETE ON TABLE public.device_push_tokens TO authenticated;
GRANT INSERT ON TABLE public.device_push_tokens TO authenticated;
GRANT REFERENCES ON TABLE public.device_push_tokens TO authenticated;
GRANT SELECT ON TABLE public.device_push_tokens TO authenticated;
GRANT TRIGGER ON TABLE public.device_push_tokens TO authenticated;
GRANT TRUNCATE ON TABLE public.device_push_tokens TO authenticated;
GRANT UPDATE ON TABLE public.device_push_tokens TO authenticated;
GRANT DELETE ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.device_push_tokens TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.device_push_tokens TO service_role;
GRANT INSERT ON TABLE public.device_push_tokens TO service_role;
GRANT REFERENCES ON TABLE public.device_push_tokens TO service_role;
GRANT SELECT ON TABLE public.device_push_tokens TO service_role;
GRANT TRIGGER ON TABLE public.device_push_tokens TO service_role;
GRANT TRUNCATE ON TABLE public.device_push_tokens TO service_role;
GRANT UPDATE ON TABLE public.device_push_tokens TO service_role;
GRANT DELETE ON TABLE public.download_files TO anon;
GRANT INSERT ON TABLE public.download_files TO anon;
GRANT REFERENCES ON TABLE public.download_files TO anon;
GRANT SELECT ON TABLE public.download_files TO anon;
GRANT TRIGGER ON TABLE public.download_files TO anon;
GRANT TRUNCATE ON TABLE public.download_files TO anon;
GRANT UPDATE ON TABLE public.download_files TO anon;
GRANT DELETE ON TABLE public.download_files TO authenticated;
GRANT INSERT ON TABLE public.download_files TO authenticated;
GRANT REFERENCES ON TABLE public.download_files TO authenticated;
GRANT SELECT ON TABLE public.download_files TO authenticated;
GRANT TRIGGER ON TABLE public.download_files TO authenticated;
GRANT TRUNCATE ON TABLE public.download_files TO authenticated;
GRANT UPDATE ON TABLE public.download_files TO authenticated;
GRANT DELETE ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.download_files TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.download_files TO service_role;
GRANT INSERT ON TABLE public.download_files TO service_role;
GRANT REFERENCES ON TABLE public.download_files TO service_role;
GRANT SELECT ON TABLE public.download_files TO service_role;
GRANT TRIGGER ON TABLE public.download_files TO service_role;
GRANT TRUNCATE ON TABLE public.download_files TO service_role;
GRANT UPDATE ON TABLE public.download_files TO service_role;
GRANT DELETE ON TABLE public.form_answers TO anon;
GRANT INSERT ON TABLE public.form_answers TO anon;
GRANT REFERENCES ON TABLE public.form_answers TO anon;
GRANT SELECT ON TABLE public.form_answers TO anon;
GRANT TRIGGER ON TABLE public.form_answers TO anon;
GRANT TRUNCATE ON TABLE public.form_answers TO anon;
GRANT UPDATE ON TABLE public.form_answers TO anon;
GRANT DELETE ON TABLE public.form_answers TO authenticated;
GRANT INSERT ON TABLE public.form_answers TO authenticated;
GRANT REFERENCES ON TABLE public.form_answers TO authenticated;
GRANT SELECT ON TABLE public.form_answers TO authenticated;
GRANT TRIGGER ON TABLE public.form_answers TO authenticated;
GRANT TRUNCATE ON TABLE public.form_answers TO authenticated;
GRANT UPDATE ON TABLE public.form_answers TO authenticated;
GRANT DELETE ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.form_answers TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.form_answers TO service_role;
GRANT INSERT ON TABLE public.form_answers TO service_role;
GRANT REFERENCES ON TABLE public.form_answers TO service_role;
GRANT SELECT ON TABLE public.form_answers TO service_role;
GRANT TRIGGER ON TABLE public.form_answers TO service_role;
GRANT TRUNCATE ON TABLE public.form_answers TO service_role;
GRANT UPDATE ON TABLE public.form_answers TO service_role;
GRANT DELETE ON TABLE public.form_questions TO anon;
GRANT INSERT ON TABLE public.form_questions TO anon;
GRANT REFERENCES ON TABLE public.form_questions TO anon;
GRANT SELECT ON TABLE public.form_questions TO anon;
GRANT TRIGGER ON TABLE public.form_questions TO anon;
GRANT TRUNCATE ON TABLE public.form_questions TO anon;
GRANT UPDATE ON TABLE public.form_questions TO anon;
GRANT DELETE ON TABLE public.form_questions TO authenticated;
GRANT INSERT ON TABLE public.form_questions TO authenticated;
GRANT REFERENCES ON TABLE public.form_questions TO authenticated;
GRANT SELECT ON TABLE public.form_questions TO authenticated;
GRANT TRIGGER ON TABLE public.form_questions TO authenticated;
GRANT TRUNCATE ON TABLE public.form_questions TO authenticated;
GRANT UPDATE ON TABLE public.form_questions TO authenticated;
GRANT DELETE ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.form_questions TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.form_questions TO service_role;
GRANT INSERT ON TABLE public.form_questions TO service_role;
GRANT REFERENCES ON TABLE public.form_questions TO service_role;
GRANT SELECT ON TABLE public.form_questions TO service_role;
GRANT TRIGGER ON TABLE public.form_questions TO service_role;
GRANT TRUNCATE ON TABLE public.form_questions TO service_role;
GRANT UPDATE ON TABLE public.form_questions TO service_role;
GRANT DELETE ON TABLE public.form_responses TO anon;
GRANT INSERT ON TABLE public.form_responses TO anon;
GRANT REFERENCES ON TABLE public.form_responses TO anon;
GRANT SELECT ON TABLE public.form_responses TO anon;
GRANT TRIGGER ON TABLE public.form_responses TO anon;
GRANT TRUNCATE ON TABLE public.form_responses TO anon;
GRANT UPDATE ON TABLE public.form_responses TO anon;
GRANT DELETE ON TABLE public.form_responses TO authenticated;
GRANT INSERT ON TABLE public.form_responses TO authenticated;
GRANT REFERENCES ON TABLE public.form_responses TO authenticated;
GRANT SELECT ON TABLE public.form_responses TO authenticated;
GRANT TRIGGER ON TABLE public.form_responses TO authenticated;
GRANT TRUNCATE ON TABLE public.form_responses TO authenticated;
GRANT UPDATE ON TABLE public.form_responses TO authenticated;
GRANT DELETE ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.form_responses TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.form_responses TO service_role;
GRANT INSERT ON TABLE public.form_responses TO service_role;
GRANT REFERENCES ON TABLE public.form_responses TO service_role;
GRANT SELECT ON TABLE public.form_responses TO service_role;
GRANT TRIGGER ON TABLE public.form_responses TO service_role;
GRANT TRUNCATE ON TABLE public.form_responses TO service_role;
GRANT UPDATE ON TABLE public.form_responses TO service_role;
GRANT DELETE ON TABLE public.forms TO anon;
GRANT INSERT ON TABLE public.forms TO anon;
GRANT REFERENCES ON TABLE public.forms TO anon;
GRANT SELECT ON TABLE public.forms TO anon;
GRANT TRIGGER ON TABLE public.forms TO anon;
GRANT TRUNCATE ON TABLE public.forms TO anon;
GRANT UPDATE ON TABLE public.forms TO anon;
GRANT DELETE ON TABLE public.forms TO authenticated;
GRANT INSERT ON TABLE public.forms TO authenticated;
GRANT REFERENCES ON TABLE public.forms TO authenticated;
GRANT SELECT ON TABLE public.forms TO authenticated;
GRANT TRIGGER ON TABLE public.forms TO authenticated;
GRANT TRUNCATE ON TABLE public.forms TO authenticated;
GRANT UPDATE ON TABLE public.forms TO authenticated;
GRANT DELETE ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.forms TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.forms TO service_role;
GRANT INSERT ON TABLE public.forms TO service_role;
GRANT REFERENCES ON TABLE public.forms TO service_role;
GRANT SELECT ON TABLE public.forms TO service_role;
GRANT TRIGGER ON TABLE public.forms TO service_role;
GRANT TRUNCATE ON TABLE public.forms TO service_role;
GRANT UPDATE ON TABLE public.forms TO service_role;
GRANT DELETE ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT INSERT ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT REFERENCES ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT SELECT ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT TRIGGER ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT TRUNCATE ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT UPDATE ON TABLE public.growth_achievement_unlock_history TO anon;
GRANT DELETE ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT INSERT ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT REFERENCES ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT SELECT ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT TRIGGER ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT UPDATE ON TABLE public.growth_achievement_unlock_history TO authenticated;
GRANT DELETE ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_achievement_unlock_history TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT INSERT ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT REFERENCES ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT SELECT ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT TRIGGER ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT TRUNCATE ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT UPDATE ON TABLE public.growth_achievement_unlock_history TO service_role;
GRANT DELETE ON TABLE public.growth_achievements TO anon;
GRANT INSERT ON TABLE public.growth_achievements TO anon;
GRANT REFERENCES ON TABLE public.growth_achievements TO anon;
GRANT SELECT ON TABLE public.growth_achievements TO anon;
GRANT TRIGGER ON TABLE public.growth_achievements TO anon;
GRANT TRUNCATE ON TABLE public.growth_achievements TO anon;
GRANT UPDATE ON TABLE public.growth_achievements TO anon;
GRANT DELETE ON TABLE public.growth_achievements TO authenticated;
GRANT INSERT ON TABLE public.growth_achievements TO authenticated;
GRANT REFERENCES ON TABLE public.growth_achievements TO authenticated;
GRANT SELECT ON TABLE public.growth_achievements TO authenticated;
GRANT TRIGGER ON TABLE public.growth_achievements TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_achievements TO authenticated;
GRANT UPDATE ON TABLE public.growth_achievements TO authenticated;
GRANT DELETE ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_achievements TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_achievements TO service_role;
GRANT INSERT ON TABLE public.growth_achievements TO service_role;
GRANT REFERENCES ON TABLE public.growth_achievements TO service_role;
GRANT SELECT ON TABLE public.growth_achievements TO service_role;
GRANT TRIGGER ON TABLE public.growth_achievements TO service_role;
GRANT TRUNCATE ON TABLE public.growth_achievements TO service_role;
GRANT UPDATE ON TABLE public.growth_achievements TO service_role;
GRANT DELETE ON TABLE public.growth_activity_days TO anon;
GRANT INSERT ON TABLE public.growth_activity_days TO anon;
GRANT REFERENCES ON TABLE public.growth_activity_days TO anon;
GRANT SELECT ON TABLE public.growth_activity_days TO anon;
GRANT TRIGGER ON TABLE public.growth_activity_days TO anon;
GRANT TRUNCATE ON TABLE public.growth_activity_days TO anon;
GRANT UPDATE ON TABLE public.growth_activity_days TO anon;
GRANT DELETE ON TABLE public.growth_activity_days TO authenticated;
GRANT INSERT ON TABLE public.growth_activity_days TO authenticated;
GRANT REFERENCES ON TABLE public.growth_activity_days TO authenticated;
GRANT SELECT ON TABLE public.growth_activity_days TO authenticated;
GRANT TRIGGER ON TABLE public.growth_activity_days TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_activity_days TO authenticated;
GRANT UPDATE ON TABLE public.growth_activity_days TO authenticated;
GRANT DELETE ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_activity_days TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_activity_days TO service_role;
GRANT INSERT ON TABLE public.growth_activity_days TO service_role;
GRANT REFERENCES ON TABLE public.growth_activity_days TO service_role;
GRANT SELECT ON TABLE public.growth_activity_days TO service_role;
GRANT TRIGGER ON TABLE public.growth_activity_days TO service_role;
GRANT TRUNCATE ON TABLE public.growth_activity_days TO service_role;
GRANT UPDATE ON TABLE public.growth_activity_days TO service_role;
GRANT DELETE ON TABLE public.growth_levels TO anon;
GRANT INSERT ON TABLE public.growth_levels TO anon;
GRANT REFERENCES ON TABLE public.growth_levels TO anon;
GRANT SELECT ON TABLE public.growth_levels TO anon;
GRANT TRIGGER ON TABLE public.growth_levels TO anon;
GRANT TRUNCATE ON TABLE public.growth_levels TO anon;
GRANT UPDATE ON TABLE public.growth_levels TO anon;
GRANT DELETE ON TABLE public.growth_levels TO authenticated;
GRANT INSERT ON TABLE public.growth_levels TO authenticated;
GRANT REFERENCES ON TABLE public.growth_levels TO authenticated;
GRANT SELECT ON TABLE public.growth_levels TO authenticated;
GRANT TRIGGER ON TABLE public.growth_levels TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_levels TO authenticated;
GRANT UPDATE ON TABLE public.growth_levels TO authenticated;
GRANT DELETE ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_levels TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_levels TO service_role;
GRANT INSERT ON TABLE public.growth_levels TO service_role;
GRANT REFERENCES ON TABLE public.growth_levels TO service_role;
GRANT SELECT ON TABLE public.growth_levels TO service_role;
GRANT TRIGGER ON TABLE public.growth_levels TO service_role;
GRANT TRUNCATE ON TABLE public.growth_levels TO service_role;
GRANT UPDATE ON TABLE public.growth_levels TO service_role;
GRANT DELETE ON TABLE public.growth_point_transactions TO anon;
GRANT INSERT ON TABLE public.growth_point_transactions TO anon;
GRANT REFERENCES ON TABLE public.growth_point_transactions TO anon;
GRANT SELECT ON TABLE public.growth_point_transactions TO anon;
GRANT TRIGGER ON TABLE public.growth_point_transactions TO anon;
GRANT TRUNCATE ON TABLE public.growth_point_transactions TO anon;
GRANT UPDATE ON TABLE public.growth_point_transactions TO anon;
GRANT DELETE ON TABLE public.growth_point_transactions TO authenticated;
GRANT INSERT ON TABLE public.growth_point_transactions TO authenticated;
GRANT REFERENCES ON TABLE public.growth_point_transactions TO authenticated;
GRANT SELECT ON TABLE public.growth_point_transactions TO authenticated;
GRANT TRIGGER ON TABLE public.growth_point_transactions TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_point_transactions TO authenticated;
GRANT UPDATE ON TABLE public.growth_point_transactions TO authenticated;
GRANT DELETE ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_point_transactions TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_point_transactions TO service_role;
GRANT INSERT ON TABLE public.growth_point_transactions TO service_role;
GRANT REFERENCES ON TABLE public.growth_point_transactions TO service_role;
GRANT SELECT ON TABLE public.growth_point_transactions TO service_role;
GRANT TRIGGER ON TABLE public.growth_point_transactions TO service_role;
GRANT TRUNCATE ON TABLE public.growth_point_transactions TO service_role;
GRANT UPDATE ON TABLE public.growth_point_transactions TO service_role;
GRANT DELETE ON TABLE public.growth_reset_history TO anon;
GRANT INSERT ON TABLE public.growth_reset_history TO anon;
GRANT REFERENCES ON TABLE public.growth_reset_history TO anon;
GRANT SELECT ON TABLE public.growth_reset_history TO anon;
GRANT TRIGGER ON TABLE public.growth_reset_history TO anon;
GRANT TRUNCATE ON TABLE public.growth_reset_history TO anon;
GRANT UPDATE ON TABLE public.growth_reset_history TO anon;
GRANT DELETE ON TABLE public.growth_reset_history TO authenticated;
GRANT INSERT ON TABLE public.growth_reset_history TO authenticated;
GRANT REFERENCES ON TABLE public.growth_reset_history TO authenticated;
GRANT SELECT ON TABLE public.growth_reset_history TO authenticated;
GRANT TRIGGER ON TABLE public.growth_reset_history TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_reset_history TO authenticated;
GRANT UPDATE ON TABLE public.growth_reset_history TO authenticated;
GRANT DELETE ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_reset_history TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_reset_history TO service_role;
GRANT INSERT ON TABLE public.growth_reset_history TO service_role;
GRANT REFERENCES ON TABLE public.growth_reset_history TO service_role;
GRANT SELECT ON TABLE public.growth_reset_history TO service_role;
GRANT TRIGGER ON TABLE public.growth_reset_history TO service_role;
GRANT TRUNCATE ON TABLE public.growth_reset_history TO service_role;
GRANT UPDATE ON TABLE public.growth_reset_history TO service_role;
GRANT DELETE ON TABLE public.growth_reward_redemptions TO anon;
GRANT INSERT ON TABLE public.growth_reward_redemptions TO anon;
GRANT REFERENCES ON TABLE public.growth_reward_redemptions TO anon;
GRANT SELECT ON TABLE public.growth_reward_redemptions TO anon;
GRANT TRIGGER ON TABLE public.growth_reward_redemptions TO anon;
GRANT TRUNCATE ON TABLE public.growth_reward_redemptions TO anon;
GRANT UPDATE ON TABLE public.growth_reward_redemptions TO anon;
GRANT DELETE ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT INSERT ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT REFERENCES ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT SELECT ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT TRIGGER ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT UPDATE ON TABLE public.growth_reward_redemptions TO authenticated;
GRANT DELETE ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_reward_redemptions TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_reward_redemptions TO service_role;
GRANT INSERT ON TABLE public.growth_reward_redemptions TO service_role;
GRANT REFERENCES ON TABLE public.growth_reward_redemptions TO service_role;
GRANT SELECT ON TABLE public.growth_reward_redemptions TO service_role;
GRANT TRIGGER ON TABLE public.growth_reward_redemptions TO service_role;
GRANT TRUNCATE ON TABLE public.growth_reward_redemptions TO service_role;
GRANT UPDATE ON TABLE public.growth_reward_redemptions TO service_role;
GRANT DELETE ON TABLE public.growth_rewards TO anon;
GRANT INSERT ON TABLE public.growth_rewards TO anon;
GRANT REFERENCES ON TABLE public.growth_rewards TO anon;
GRANT SELECT ON TABLE public.growth_rewards TO anon;
GRANT TRIGGER ON TABLE public.growth_rewards TO anon;
GRANT TRUNCATE ON TABLE public.growth_rewards TO anon;
GRANT UPDATE ON TABLE public.growth_rewards TO anon;
GRANT DELETE ON TABLE public.growth_rewards TO authenticated;
GRANT INSERT ON TABLE public.growth_rewards TO authenticated;
GRANT REFERENCES ON TABLE public.growth_rewards TO authenticated;
GRANT SELECT ON TABLE public.growth_rewards TO authenticated;
GRANT TRIGGER ON TABLE public.growth_rewards TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_rewards TO authenticated;
GRANT UPDATE ON TABLE public.growth_rewards TO authenticated;
GRANT DELETE ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_rewards TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_rewards TO service_role;
GRANT INSERT ON TABLE public.growth_rewards TO service_role;
GRANT REFERENCES ON TABLE public.growth_rewards TO service_role;
GRANT SELECT ON TABLE public.growth_rewards TO service_role;
GRANT TRIGGER ON TABLE public.growth_rewards TO service_role;
GRANT TRUNCATE ON TABLE public.growth_rewards TO service_role;
GRANT UPDATE ON TABLE public.growth_rewards TO service_role;
GRANT DELETE ON TABLE public.growth_tasks TO anon;
GRANT INSERT ON TABLE public.growth_tasks TO anon;
GRANT REFERENCES ON TABLE public.growth_tasks TO anon;
GRANT SELECT ON TABLE public.growth_tasks TO anon;
GRANT TRIGGER ON TABLE public.growth_tasks TO anon;
GRANT TRUNCATE ON TABLE public.growth_tasks TO anon;
GRANT UPDATE ON TABLE public.growth_tasks TO anon;
GRANT DELETE ON TABLE public.growth_tasks TO authenticated;
GRANT INSERT ON TABLE public.growth_tasks TO authenticated;
GRANT REFERENCES ON TABLE public.growth_tasks TO authenticated;
GRANT SELECT ON TABLE public.growth_tasks TO authenticated;
GRANT TRIGGER ON TABLE public.growth_tasks TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_tasks TO authenticated;
GRANT UPDATE ON TABLE public.growth_tasks TO authenticated;
GRANT DELETE ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_tasks TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_tasks TO service_role;
GRANT INSERT ON TABLE public.growth_tasks TO service_role;
GRANT REFERENCES ON TABLE public.growth_tasks TO service_role;
GRANT SELECT ON TABLE public.growth_tasks TO service_role;
GRANT TRIGGER ON TABLE public.growth_tasks TO service_role;
GRANT TRUNCATE ON TABLE public.growth_tasks TO service_role;
GRANT UPDATE ON TABLE public.growth_tasks TO service_role;
GRANT DELETE ON TABLE public.growth_user_achievements TO anon;
GRANT INSERT ON TABLE public.growth_user_achievements TO anon;
GRANT REFERENCES ON TABLE public.growth_user_achievements TO anon;
GRANT SELECT ON TABLE public.growth_user_achievements TO anon;
GRANT TRIGGER ON TABLE public.growth_user_achievements TO anon;
GRANT TRUNCATE ON TABLE public.growth_user_achievements TO anon;
GRANT UPDATE ON TABLE public.growth_user_achievements TO anon;
GRANT DELETE ON TABLE public.growth_user_achievements TO authenticated;
GRANT INSERT ON TABLE public.growth_user_achievements TO authenticated;
GRANT REFERENCES ON TABLE public.growth_user_achievements TO authenticated;
GRANT SELECT ON TABLE public.growth_user_achievements TO authenticated;
GRANT TRIGGER ON TABLE public.growth_user_achievements TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_user_achievements TO authenticated;
GRANT UPDATE ON TABLE public.growth_user_achievements TO authenticated;
GRANT DELETE ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_user_achievements TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_user_achievements TO service_role;
GRANT INSERT ON TABLE public.growth_user_achievements TO service_role;
GRANT REFERENCES ON TABLE public.growth_user_achievements TO service_role;
GRANT SELECT ON TABLE public.growth_user_achievements TO service_role;
GRANT TRIGGER ON TABLE public.growth_user_achievements TO service_role;
GRANT TRUNCATE ON TABLE public.growth_user_achievements TO service_role;
GRANT UPDATE ON TABLE public.growth_user_achievements TO service_role;
GRANT DELETE ON TABLE public.growth_user_tasks TO anon;
GRANT INSERT ON TABLE public.growth_user_tasks TO anon;
GRANT REFERENCES ON TABLE public.growth_user_tasks TO anon;
GRANT SELECT ON TABLE public.growth_user_tasks TO anon;
GRANT TRIGGER ON TABLE public.growth_user_tasks TO anon;
GRANT TRUNCATE ON TABLE public.growth_user_tasks TO anon;
GRANT UPDATE ON TABLE public.growth_user_tasks TO anon;
GRANT DELETE ON TABLE public.growth_user_tasks TO authenticated;
GRANT INSERT ON TABLE public.growth_user_tasks TO authenticated;
GRANT REFERENCES ON TABLE public.growth_user_tasks TO authenticated;
GRANT SELECT ON TABLE public.growth_user_tasks TO authenticated;
GRANT TRIGGER ON TABLE public.growth_user_tasks TO authenticated;
GRANT TRUNCATE ON TABLE public.growth_user_tasks TO authenticated;
GRANT UPDATE ON TABLE public.growth_user_tasks TO authenticated;
GRANT DELETE ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.growth_user_tasks TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.growth_user_tasks TO service_role;
GRANT INSERT ON TABLE public.growth_user_tasks TO service_role;
GRANT REFERENCES ON TABLE public.growth_user_tasks TO service_role;
GRANT SELECT ON TABLE public.growth_user_tasks TO service_role;
GRANT TRIGGER ON TABLE public.growth_user_tasks TO service_role;
GRANT TRUNCATE ON TABLE public.growth_user_tasks TO service_role;
GRANT UPDATE ON TABLE public.growth_user_tasks TO service_role;
GRANT DELETE ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.member_no_counter TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.member_no_counter TO service_role;
GRANT INSERT ON TABLE public.member_no_counter TO service_role;
GRANT REFERENCES ON TABLE public.member_no_counter TO service_role;
GRANT SELECT ON TABLE public.member_no_counter TO service_role;
GRANT TRIGGER ON TABLE public.member_no_counter TO service_role;
GRANT TRUNCATE ON TABLE public.member_no_counter TO service_role;
GRANT UPDATE ON TABLE public.member_no_counter TO service_role;
GRANT DELETE ON TABLE public.notifications TO anon;
GRANT INSERT ON TABLE public.notifications TO anon;
GRANT REFERENCES ON TABLE public.notifications TO anon;
GRANT SELECT ON TABLE public.notifications TO anon;
GRANT TRIGGER ON TABLE public.notifications TO anon;
GRANT TRUNCATE ON TABLE public.notifications TO anon;
GRANT UPDATE ON TABLE public.notifications TO anon;
GRANT DELETE ON TABLE public.notifications TO authenticated;
GRANT INSERT ON TABLE public.notifications TO authenticated;
GRANT REFERENCES ON TABLE public.notifications TO authenticated;
GRANT SELECT ON TABLE public.notifications TO authenticated;
GRANT TRIGGER ON TABLE public.notifications TO authenticated;
GRANT TRUNCATE ON TABLE public.notifications TO authenticated;
GRANT UPDATE ON TABLE public.notifications TO authenticated;
GRANT DELETE ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.notifications TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.notifications TO service_role;
GRANT INSERT ON TABLE public.notifications TO service_role;
GRANT REFERENCES ON TABLE public.notifications TO service_role;
GRANT SELECT ON TABLE public.notifications TO service_role;
GRANT TRIGGER ON TABLE public.notifications TO service_role;
GRANT TRUNCATE ON TABLE public.notifications TO service_role;
GRANT UPDATE ON TABLE public.notifications TO service_role;
GRANT DELETE ON TABLE public.order_items TO anon;
GRANT INSERT ON TABLE public.order_items TO anon;
GRANT REFERENCES ON TABLE public.order_items TO anon;
GRANT SELECT ON TABLE public.order_items TO anon;
GRANT TRIGGER ON TABLE public.order_items TO anon;
GRANT TRUNCATE ON TABLE public.order_items TO anon;
GRANT UPDATE ON TABLE public.order_items TO anon;
GRANT REFERENCES ON TABLE public.order_items TO authenticated;
GRANT SELECT ON TABLE public.order_items TO authenticated;
GRANT TRIGGER ON TABLE public.order_items TO authenticated;
GRANT TRUNCATE ON TABLE public.order_items TO authenticated;
GRANT DELETE ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.order_items TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.order_items TO service_role;
GRANT INSERT ON TABLE public.order_items TO service_role;
GRANT REFERENCES ON TABLE public.order_items TO service_role;
GRANT SELECT ON TABLE public.order_items TO service_role;
GRANT TRIGGER ON TABLE public.order_items TO service_role;
GRANT TRUNCATE ON TABLE public.order_items TO service_role;
GRANT UPDATE ON TABLE public.order_items TO service_role;
GRANT DELETE ON TABLE public.orders TO anon;
GRANT INSERT ON TABLE public.orders TO anon;
GRANT REFERENCES ON TABLE public.orders TO anon;
GRANT SELECT ON TABLE public.orders TO anon;
GRANT TRIGGER ON TABLE public.orders TO anon;
GRANT TRUNCATE ON TABLE public.orders TO anon;
GRANT UPDATE ON TABLE public.orders TO anon;
GRANT REFERENCES ON TABLE public.orders TO authenticated;
GRANT SELECT ON TABLE public.orders TO authenticated;
GRANT TRIGGER ON TABLE public.orders TO authenticated;
GRANT TRUNCATE ON TABLE public.orders TO authenticated;
GRANT DELETE ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.orders TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.orders TO service_role;
GRANT INSERT ON TABLE public.orders TO service_role;
GRANT REFERENCES ON TABLE public.orders TO service_role;
GRANT SELECT ON TABLE public.orders TO service_role;
GRANT TRIGGER ON TABLE public.orders TO service_role;
GRANT TRUNCATE ON TABLE public.orders TO service_role;
GRANT UPDATE ON TABLE public.orders TO service_role;
GRANT DELETE ON TABLE public.products TO anon;
GRANT INSERT ON TABLE public.products TO anon;
GRANT REFERENCES ON TABLE public.products TO anon;
GRANT SELECT ON TABLE public.products TO anon;
GRANT TRIGGER ON TABLE public.products TO anon;
GRANT TRUNCATE ON TABLE public.products TO anon;
GRANT UPDATE ON TABLE public.products TO anon;
GRANT DELETE ON TABLE public.products TO authenticated;
GRANT INSERT ON TABLE public.products TO authenticated;
GRANT REFERENCES ON TABLE public.products TO authenticated;
GRANT SELECT ON TABLE public.products TO authenticated;
GRANT TRIGGER ON TABLE public.products TO authenticated;
GRANT TRUNCATE ON TABLE public.products TO authenticated;
GRANT UPDATE ON TABLE public.products TO authenticated;
GRANT DELETE ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.products TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.products TO service_role;
GRANT INSERT ON TABLE public.products TO service_role;
GRANT REFERENCES ON TABLE public.products TO service_role;
GRANT SELECT ON TABLE public.products TO service_role;
GRANT TRIGGER ON TABLE public.products TO service_role;
GRANT TRUNCATE ON TABLE public.products TO service_role;
GRANT UPDATE ON TABLE public.products TO service_role;
GRANT SELECT ON TABLE public.profiles TO authenticated;
GRANT UPDATE ON TABLE public.profiles TO authenticated;
GRANT DELETE ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.profiles TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.profiles TO service_role;
GRANT INSERT ON TABLE public.profiles TO service_role;
GRANT REFERENCES ON TABLE public.profiles TO service_role;
GRANT SELECT ON TABLE public.profiles TO service_role;
GRANT TRIGGER ON TABLE public.profiles TO service_role;
GRANT TRUNCATE ON TABLE public.profiles TO service_role;
GRANT UPDATE ON TABLE public.profiles TO service_role;
GRANT DELETE ON TABLE public.quick_links TO anon;
GRANT INSERT ON TABLE public.quick_links TO anon;
GRANT REFERENCES ON TABLE public.quick_links TO anon;
GRANT SELECT ON TABLE public.quick_links TO anon;
GRANT TRIGGER ON TABLE public.quick_links TO anon;
GRANT TRUNCATE ON TABLE public.quick_links TO anon;
GRANT UPDATE ON TABLE public.quick_links TO anon;
GRANT DELETE ON TABLE public.quick_links TO authenticated;
GRANT INSERT ON TABLE public.quick_links TO authenticated;
GRANT REFERENCES ON TABLE public.quick_links TO authenticated;
GRANT SELECT ON TABLE public.quick_links TO authenticated;
GRANT TRIGGER ON TABLE public.quick_links TO authenticated;
GRANT TRUNCATE ON TABLE public.quick_links TO authenticated;
GRANT UPDATE ON TABLE public.quick_links TO authenticated;
GRANT DELETE ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.quick_links TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.quick_links TO service_role;
GRANT INSERT ON TABLE public.quick_links TO service_role;
GRANT REFERENCES ON TABLE public.quick_links TO service_role;
GRANT SELECT ON TABLE public.quick_links TO service_role;
GRANT TRIGGER ON TABLE public.quick_links TO service_role;
GRANT TRUNCATE ON TABLE public.quick_links TO service_role;
GRANT UPDATE ON TABLE public.quick_links TO service_role;
GRANT SELECT ON TABLE public.site_settings TO anon;
GRANT SELECT ON TABLE public.site_settings TO authenticated;
GRANT UPDATE ON TABLE public.site_settings TO authenticated;
GRANT DELETE ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.site_settings TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.site_settings TO service_role;
GRANT INSERT ON TABLE public.site_settings TO service_role;
GRANT REFERENCES ON TABLE public.site_settings TO service_role;
GRANT SELECT ON TABLE public.site_settings TO service_role;
GRANT TRIGGER ON TABLE public.site_settings TO service_role;
GRANT TRUNCATE ON TABLE public.site_settings TO service_role;
GRANT UPDATE ON TABLE public.site_settings TO service_role;
GRANT DELETE ON TABLE public.support_tickets TO anon;
GRANT INSERT ON TABLE public.support_tickets TO anon;
GRANT REFERENCES ON TABLE public.support_tickets TO anon;
GRANT SELECT ON TABLE public.support_tickets TO anon;
GRANT TRIGGER ON TABLE public.support_tickets TO anon;
GRANT TRUNCATE ON TABLE public.support_tickets TO anon;
GRANT UPDATE ON TABLE public.support_tickets TO anon;
GRANT DELETE ON TABLE public.support_tickets TO authenticated;
GRANT INSERT ON TABLE public.support_tickets TO authenticated;
GRANT REFERENCES ON TABLE public.support_tickets TO authenticated;
GRANT SELECT ON TABLE public.support_tickets TO authenticated;
GRANT TRIGGER ON TABLE public.support_tickets TO authenticated;
GRANT TRUNCATE ON TABLE public.support_tickets TO authenticated;
GRANT UPDATE ON TABLE public.support_tickets TO authenticated;
GRANT DELETE ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.support_tickets TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.support_tickets TO service_role;
GRANT INSERT ON TABLE public.support_tickets TO service_role;
GRANT REFERENCES ON TABLE public.support_tickets TO service_role;
GRANT SELECT ON TABLE public.support_tickets TO service_role;
GRANT TRIGGER ON TABLE public.support_tickets TO service_role;
GRANT TRUNCATE ON TABLE public.support_tickets TO service_role;
GRANT UPDATE ON TABLE public.support_tickets TO service_role;
GRANT DELETE ON TABLE public.user_activity_badges TO anon;
GRANT INSERT ON TABLE public.user_activity_badges TO anon;
GRANT REFERENCES ON TABLE public.user_activity_badges TO anon;
GRANT SELECT ON TABLE public.user_activity_badges TO anon;
GRANT TRIGGER ON TABLE public.user_activity_badges TO anon;
GRANT TRUNCATE ON TABLE public.user_activity_badges TO anon;
GRANT UPDATE ON TABLE public.user_activity_badges TO anon;
GRANT DELETE ON TABLE public.user_activity_badges TO authenticated;
GRANT INSERT ON TABLE public.user_activity_badges TO authenticated;
GRANT REFERENCES ON TABLE public.user_activity_badges TO authenticated;
GRANT SELECT ON TABLE public.user_activity_badges TO authenticated;
GRANT TRIGGER ON TABLE public.user_activity_badges TO authenticated;
GRANT TRUNCATE ON TABLE public.user_activity_badges TO authenticated;
GRANT UPDATE ON TABLE public.user_activity_badges TO authenticated;
GRANT DELETE ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.user_activity_badges TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.user_activity_badges TO service_role;
GRANT INSERT ON TABLE public.user_activity_badges TO service_role;
GRANT REFERENCES ON TABLE public.user_activity_badges TO service_role;
GRANT SELECT ON TABLE public.user_activity_badges TO service_role;
GRANT TRIGGER ON TABLE public.user_activity_badges TO service_role;
GRANT TRUNCATE ON TABLE public.user_activity_badges TO service_role;
GRANT UPDATE ON TABLE public.user_activity_badges TO service_role;
GRANT DELETE ON TABLE public.videos TO anon;
GRANT INSERT ON TABLE public.videos TO anon;
GRANT REFERENCES ON TABLE public.videos TO anon;
GRANT SELECT ON TABLE public.videos TO anon;
GRANT TRIGGER ON TABLE public.videos TO anon;
GRANT TRUNCATE ON TABLE public.videos TO anon;
GRANT UPDATE ON TABLE public.videos TO anon;
GRANT DELETE ON TABLE public.videos TO authenticated;
GRANT INSERT ON TABLE public.videos TO authenticated;
GRANT REFERENCES ON TABLE public.videos TO authenticated;
GRANT SELECT ON TABLE public.videos TO authenticated;
GRANT TRIGGER ON TABLE public.videos TO authenticated;
GRANT TRUNCATE ON TABLE public.videos TO authenticated;
GRANT UPDATE ON TABLE public.videos TO authenticated;
GRANT DELETE ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.videos TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.videos TO service_role;
GRANT INSERT ON TABLE public.videos TO service_role;
GRANT REFERENCES ON TABLE public.videos TO service_role;
GRANT SELECT ON TABLE public.videos TO service_role;
GRANT TRIGGER ON TABLE public.videos TO service_role;
GRANT TRUNCATE ON TABLE public.videos TO service_role;
GRANT UPDATE ON TABLE public.videos TO service_role;
GRANT DELETE ON TABLE public.visitor_accounts TO anon;
GRANT INSERT ON TABLE public.visitor_accounts TO anon;
GRANT REFERENCES ON TABLE public.visitor_accounts TO anon;
GRANT SELECT ON TABLE public.visitor_accounts TO anon;
GRANT TRIGGER ON TABLE public.visitor_accounts TO anon;
GRANT TRUNCATE ON TABLE public.visitor_accounts TO anon;
GRANT UPDATE ON TABLE public.visitor_accounts TO anon;
GRANT DELETE ON TABLE public.visitor_accounts TO authenticated;
GRANT INSERT ON TABLE public.visitor_accounts TO authenticated;
GRANT REFERENCES ON TABLE public.visitor_accounts TO authenticated;
GRANT SELECT ON TABLE public.visitor_accounts TO authenticated;
GRANT TRIGGER ON TABLE public.visitor_accounts TO authenticated;
GRANT TRUNCATE ON TABLE public.visitor_accounts TO authenticated;
GRANT UPDATE ON TABLE public.visitor_accounts TO authenticated;
GRANT DELETE ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.visitor_accounts TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.visitor_accounts TO service_role;
GRANT INSERT ON TABLE public.visitor_accounts TO service_role;
GRANT REFERENCES ON TABLE public.visitor_accounts TO service_role;
GRANT SELECT ON TABLE public.visitor_accounts TO service_role;
GRANT TRIGGER ON TABLE public.visitor_accounts TO service_role;
GRANT TRUNCATE ON TABLE public.visitor_accounts TO service_role;
GRANT UPDATE ON TABLE public.visitor_accounts TO service_role;
GRANT DELETE ON TABLE public.visitor_profiles TO anon;
GRANT INSERT ON TABLE public.visitor_profiles TO anon;
GRANT REFERENCES ON TABLE public.visitor_profiles TO anon;
GRANT SELECT ON TABLE public.visitor_profiles TO anon;
GRANT TRIGGER ON TABLE public.visitor_profiles TO anon;
GRANT TRUNCATE ON TABLE public.visitor_profiles TO anon;
GRANT UPDATE ON TABLE public.visitor_profiles TO anon;
GRANT DELETE ON TABLE public.visitor_profiles TO authenticated;
GRANT INSERT ON TABLE public.visitor_profiles TO authenticated;
GRANT REFERENCES ON TABLE public.visitor_profiles TO authenticated;
GRANT SELECT ON TABLE public.visitor_profiles TO authenticated;
GRANT TRIGGER ON TABLE public.visitor_profiles TO authenticated;
GRANT TRUNCATE ON TABLE public.visitor_profiles TO authenticated;
GRANT UPDATE ON TABLE public.visitor_profiles TO authenticated;
GRANT DELETE ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT INSERT ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT REFERENCES ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT SELECT ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT TRIGGER ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT TRUNCATE ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT UPDATE ON TABLE public.visitor_profiles TO postgres WITH GRANT OPTION;
GRANT DELETE ON TABLE public.visitor_profiles TO service_role;
GRANT INSERT ON TABLE public.visitor_profiles TO service_role;
GRANT REFERENCES ON TABLE public.visitor_profiles TO service_role;
GRANT SELECT ON TABLE public.visitor_profiles TO service_role;
GRANT TRIGGER ON TABLE public.visitor_profiles TO service_role;
GRANT TRUNCATE ON TABLE public.visitor_profiles TO service_role;
GRANT UPDATE ON TABLE public.visitor_profiles TO service_role;

-- Reconstruct current Production function EXECUTE ACLs exactly before later
-- hardening migrations intentionally tighten SECURITY DEFINER entry points.
REVOKE ALL PRIVILEGES ON FUNCTION public.admin_activity_analytics() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_activity_analytics() TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_adjust_growth_points(uuid,integer,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_adjust_growth_points(uuid,integer,text) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_apply_competition_rewards(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_apply_competition_rewards(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_cancel_order(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_cancel_order(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_complete_order(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_complete_order(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_delete_growth_reward(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_delete_growth_reward(uuid) TO authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_delete_video(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_delete_video(uuid) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_grant_competition_reward(uuid,text,text,text,integer,uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_mark_competition_attendance(uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_mark_competition_attendance(uuid,text,text) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_mark_competition_member_attendance(uuid,uuid,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_mark_competition_member_attendance(uuid,uuid,text,text) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_mark_order_paid(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_mark_order_paid(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_promote_competition_waitlist(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_promote_competition_waitlist(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_reset_growth_member(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_reset_growth_member(uuid,text) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_settle_competition(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_settle_competition(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamp with time zone,timestamp with time zone,integer,boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_upsert_growth_reward(uuid,text,text,text,text,text,integer,text,uuid,integer,integer,text,text,text,integer,timestamp with time zone,timestamp with time zone,integer,boolean) TO authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_upsert_video(jsonb) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.admin_upsert_video(jsonb) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.assign_member_no_and_nickname() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.assign_member_no_and_nickname() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.award_growth_points(uuid,integer,text,text,text,text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.award_growth_points(uuid,integer,text,text,text,text,uuid) TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.check_activity_badges(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_activity_badges(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.check_competition_registration_rules() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_competition_registration_rules() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.check_growth_achievements(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_growth_achievements(uuid) TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.checkin_competition(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.checkin_competition(uuid,text) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.close_my_support_ticket(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.close_my_support_ticket(uuid) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.complete_growth_task(text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.complete_growth_task(text) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.create_cash_order(uuid,integer,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_cash_order(uuid,integer,text) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.ensure_visitor_profile() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.ensure_visitor_profile() TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.growth_registration_reward() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.growth_registration_reward() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.growth_result_reward() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.growth_result_reward() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.increment_download_count(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.increment_download_count(uuid) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.is_admin_user() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin_user() TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.is_admin() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.join_competition_waitlist(uuid,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.join_competition_waitlist(uuid,text) TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.protect_profile_fields() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.protect_profile_fields() TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.record_growth_activity() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_growth_activity() TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.redeem_growth_reward(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.redeem_growth_reward(uuid) TO anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.refresh_growth_level(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.refresh_growth_level(uuid) TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.set_competition_publish_time() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.set_competition_publish_time() TO PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.use_growth_coupon(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.use_growth_coupon(uuid) TO anon, authenticated, service_role;

COMMIT;
