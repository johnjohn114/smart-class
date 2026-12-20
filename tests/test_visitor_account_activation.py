"""Regression checks for visitor account activation and access gates."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class VisitorAccountActivationTests(unittest.TestCase):
    def test_login_and_session_restore_fail_closed_on_inactive_or_unknown_state(self):
        source = (ROOT / "app.js").read_text(encoding="utf-8")
        self.assertIn("async function getVisitorAccountActive(userId)", source)
        self.assertIn("rows[0].active===true&&rows[0].is_active===true", source)
        self.assertIn("if(active!==true)", source)
        self.assertIn("clearVisitorSession();", source)
        self.assertIn("await getVisitorAccountActive(user.id)", source)

    def test_public_config_does_not_ship_a_demo_visitor_password(self):
        config = (ROOT / "config.js").read_text(encoding="utf-8")
        self.assertNotIn("DEMO_VISITOR_PASSWORD", config)

    def test_admin_ui_exposes_activation_toggle_and_uses_both_flags(self):
        source = (ROOT / "admin.js").read_text(encoding="utf-8")
        self.assertIn("data-vstatus", source)
        self.assertIn("setVisitorStatus(", source)
        self.assertIn("set-visitor-status", source)
        self.assertIn("v.active===true&&v.is_active===true", source)
        self.assertIn("is_active=eq.true", source)

    def test_status_edge_function_requires_admin_and_validates_target(self):
        source = (
            ROOT / "supabase" / "functions" / "set-visitor-status" / "index.ts"
        ).read_text(encoding="utf-8")
        self.assertIn('callerProfile?.role !== "admin"', source)
        self.assertIn('targetProfile?.role !== "visitor"', source)
        self.assertNotIn("ban_duration", source)
        self.assertNotIn("auth.admin.updateUserById", source)
        self.assertIn("Do not change Supabase Auth ban state", source)
        self.assertIn(".update({ active, is_active: active })", source)
        self.assertIn('.eq("active", visitor.active)', source)
        self.assertIn('.eq("is_active", visitor.is_active)', source)
        self.assertIn(".select(\"id\")", source)
        self.assertIn("visitor_accounts", source)

    def test_profile_status_display_requires_both_activation_flags(self):
        source = (ROOT / "app.js").read_text(encoding="utf-8")
        self.assertIn("select=active,is_active", source)
        self.assertIn("va?.active===true&&va?.is_active===true", source)

    def test_security_definer_member_rpcs_check_active_account(self):
        source = (
            ROOT / "supabase" / "migrations"
            / "202612200002_visitor_secdef_rpc_active_guard.sql"
        ).read_text(encoding="utf-8")
        function_sections = source.split("CREATE OR REPLACE FUNCTION public.")
        definitions = {
            section.split("(", 1)[0].strip(): section
            for section in function_sections[1:]
        }
        for function in (
            "checkin_competition", "close_my_support_ticket",
            "complete_growth_task", "create_cash_order",
            "join_competition_waitlist", "record_growth_activity",
            "redeem_growth_reward", "use_growth_coupon",
            "check_activity_badges",
        ):
            with self.subTest(function=function):
                self.assertIn(function, definitions)
                self.assertIn("IF NOT public.is_visitor_account_active()", definitions[function])
        self.assertNotIn("pg_get_functiondef", source)
        self.assertNotIn("overlay(", source)

    def test_member_rpc_execute_acl_is_explicitly_restricted(self):
        source = (
            ROOT / "supabase" / "migrations"
            / "202612200002_visitor_secdef_rpc_active_guard.sql"
        ).read_text(encoding="utf-8")
        acl_section = source.split("-- Restrict direct API execution", 1)[1]
        for function in (
            "check_activity_badges", "checkin_competition",
            "close_my_support_ticket", "complete_growth_task",
            "create_cash_order", "join_competition_waitlist",
            "record_growth_activity", "redeem_growth_reward",
            "use_growth_coupon",
        ):
            with self.subTest(function=function):
                self.assertIn(f"public.{function}(", acl_section)
        self.assertIn("FROM PUBLIC, anon", acl_section)
        self.assertIn("TO authenticated, service_role", acl_section)

    def test_disabled_visitor_can_still_read_own_status_row(self):
        migration = (
            ROOT / "supabase" / "migrations"
            / "202612200001_visitor_account_disable_enable.sql"
        ).read_text(encoding="utf-8")
        self.assertIn("USING (id = (SELECT auth.uid()));", migration)
        self.assertNotIn(
            "AND active IS TRUE\n    AND is_active IS TRUE",
            migration,
        )

    def test_frontend_distinguishes_disabled_from_unknown_visitor_status(self):
        source = (ROOT / "app.js").read_text(encoding="utf-8")
        self.assertIn("此訪客帳號目前已停用", source)
        self.assertIn("目前無法確認訪客帳號狀態", source)

    def test_migration_installs_restrictive_active_account_gates(self):
        migration = (
            ROOT / "supabase" / "migrations"
            / "202612200001_visitor_account_disable_enable.sql"
        ).read_text(encoding="utf-8")
        self.assertIn("CHECK (active = is_active)", migration)
        self.assertIn("SECURITY DEFINER", migration)
        self.assertIn("RESTRICTIVE FOR ALL TO authenticated", migration)
        self.assertIn("public.is_visitor_account_active()", migration)
        self.assertIn("ON public.profiles", migration)


if __name__ == "__main__":
    unittest.main()
