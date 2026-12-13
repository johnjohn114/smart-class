-- SECURITY DEFINER RPCs bypass table RLS. Inject an active-account guard
-- into every authenticated member RPC that reads or mutates private member data.
BEGIN;

DO $$
DECLARE
  target record;
  target_names text[] := ARRAY[
    'checkin_competition',
    'close_my_support_ticket',
    'complete_growth_task',
    'create_cash_order',
    'join_competition_waitlist',
    'record_growth_activity',
    'redeem_growth_reward',
    'use_growth_coupon',
    'check_activity_badges',
    'increment_download_count'
  ];
  found_count integer := 0;
  ddl text;
  begin_pos integer;
BEGIN
  FOR target IN
    SELECT p.oid, p.proname
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace
    JOIN pg_language l ON l.oid=p.prolang
    WHERE n.nspname='public'
      AND p.proname=ANY(target_names)
      AND p.prosecdef
      AND l.lanname='plpgsql'
      AND has_function_privilege('authenticated',p.oid,'EXECUTE')
  LOOP
    ddl := pg_get_functiondef(target.oid);
    IF position('public.is_visitor_account_active()' IN ddl)>0 THEN
      found_count := found_count + 1;
      CONTINUE;
    END IF;

    begin_pos := strpos(upper(ddl),'BEGIN');
    IF begin_pos=0 THEN
      RAISE EXCEPTION 'Could not find PL/pgSQL BEGIN in %',target.proname;
    END IF;

    ddl := overlay(
      ddl placing
        E'BEGIN\n  IF NOT public.is_visitor_account_active() THEN\n    RAISE EXCEPTION ''此帳號目前已停用或無法確認狀態'';\n  END IF;\n'
      from begin_pos for 5
    );
    EXECUTE ddl;
    found_count := found_count + 1;
  END LOOP;

  IF found_count <> cardinality(target_names) THEN
    RAISE EXCEPTION 'Expected to guard % SECURITY DEFINER RPCs, but found %',
      cardinality(target_names),found_count;
  END IF;
END;
$$;

COMMIT;
