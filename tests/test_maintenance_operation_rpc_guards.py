from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SQL_PATH = ROOT / "supabase/sql/maintenance-operation-rpc-guards-draft-v0.1.sql"


EXPECTED = {
    "checkin_competition": "events_competitions",
    "join_competition_waitlist": "events_competitions",
    "complete_growth_task": "membership_growth",
    "record_growth_activity": "membership_growth",
    "redeem_growth_reward": "membership_growth",
    "use_growth_coupon": "membership_growth",
    "create_cash_order": "store_support",
    "close_my_support_ticket": "store_support",
    "increment_download_count": "downloads_app",
    "admin_promote_competition_waitlist": "events_competitions",
    "admin_settle_competition": "events_competitions",
    "admin_mark_competition_member_attendance": "events_competitions",
    "admin_grant_competition_reward": "events_competitions",
    "admin_reset_growth_member": "membership_growth",
    "admin_adjust_growth_points": "membership_growth",
    "admin_upsert_video": "video_content",
    "admin_delete_video": "video_content",
}


def function_definition(sql: str, name: str) -> str:
    match = re.search(
        rf"CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.{re.escape(name)}\b"
        rf"[\s\S]*?\$function\$",
        sql,
        re.IGNORECASE,
    )
    if not match:
        raise AssertionError(f"Missing function definition: {name}")
    # Include the body through the closing delimiter.
    end = sql.find("$function$", match.end())
    if end < 0:
        raise AssertionError(f"Unterminated function body: {name}")
    return sql[match.start():end + len("$function$")]


class MaintenanceOperationRpcGuardTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = SQL_PATH.read_text(encoding="utf-8")

    def test_draft_is_explicitly_non_production_and_transactional(self):
        self.assertIn("DEVELOPMENT DRAFT ONLY. DO NOT RUN AGAINST PRODUCTION.", self.sql)
        self.assertRegex(self.sql, r"(?is)^\s*--[\s\S]*?\bBEGIN\s*;")
        self.assertRegex(self.sql, r"(?is)\bCOMMIT\s*;\s*$")

    def test_every_member_operation_has_the_expected_early_guard(self):
        for name, scope in EXPECTED.items():
            with self.subTest(function=name):
                definition = function_definition(self.sql, name)
                guard = (
                    f"IF private.maintenance_scope_is_active('{scope}') THEN"
                )
                self.assertIn(guard, definition)
                self.assertIn("MESSAGE = 'MAINTENANCE_ACTIVE'", definition)
                self.assertIn(f"DETAIL = '{scope}'", definition)
                begin = re.search(r"\bBEGIN\b", definition, re.IGNORECASE)
                self.assertIsNotNone(begin)
                dml = re.search(
                    r"\b(?:INSERT\s+INTO|UPDATE\s+(?:public\.)?|DELETE\s+FROM|RETURN\s+public\.award_growth_points)\b",
                    definition[begin.end():],
                    re.IGNORECASE,
                )
                self.assertIsNotNone(dml, f"{name} has no detectable DML")
                first_dml = begin.end() + dml.start()
                self.assertLess(definition.index(guard), first_dml)

    def test_admin_management_rpcs_are_guarded_before_writes(self):
        for name, scope in EXPECTED.items():
            if not name.startswith("admin_"):
                continue
            with self.subTest(function=name):
                definition = function_definition(self.sql, name)
                guard = f"IF private.maintenance_scope_is_active('{scope}') THEN"
                self.assertIn(guard, definition)
                self.assertIn("MESSAGE = 'MAINTENANCE_ACTIVE'", definition)
                begin = re.search(r"\bBEGIN\b", definition, re.IGNORECASE)
                self.assertIsNotNone(begin)
                auth_end = re.search(r"\bend\\s+if\\s*;", definition[begin.end():], re.IGNORECASE)
                self.assertIsNotNone(auth_end, f"{name} has no detectable admin authorization check")
                self.assertGreater(definition.index(guard), begin.end() + auth_end.end())
                first_dml = re.search(
                    r"\b(?:INSERT\s+INTO|UPDATE\s+(?:public\.)?|DELETE\s+FROM|RETURN\s+public\.award_growth_points)\b",
                    definition[begin.end():],
                    re.IGNORECASE,
                )
                self.assertIsNotNone(first_dml, f"{name} has no detectable DML")
                self.assertLess(definition.index(guard), begin.end() + first_dml.start())

    def test_preflight_requires_private_gate_and_postgres_owned_definer_functions(self):
        self.assertIn("private.maintenance_scope_is_active(text)", self.sql)
        self.assertIn("p.prosecdef IS TRUE", self.sql)
        self.assertIn("pg_catalog.pg_get_userbyid(p.proowner)='postgres'", self.sql)

    def test_acl_changes_are_not_hidden_in_this_function_replacement(self):
        self.assertNotRegex(self.sql, r"(?i)\b(GRANT|REVOKE)\b")
        self.assertIn("CREATE OR REPLACE FUNCTION", self.sql)


if __name__ == "__main__":
    unittest.main()
