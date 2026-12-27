import re
import unittest
from pathlib import Path

SQL_PATH = Path("supabase/sql/maintenance-test-account-isolation-draft-v0.1.sql")
TEST_PATH = Path("supabase/tests/sql/maintenance-test-account-isolation.test.sql")


class MaintenanceTestAccountIsolationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = SQL_PATH.read_text(encoding="utf-8")
        cls.test_sql = TEST_PATH.read_text(encoding="utf-8")

    def test_singleton_designation_is_database_controlled(self):
        self.assertIn("CREATE TABLE private.maintenance_test_account_designation", self.sql)
        self.assertIn("singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton IS TRUE)", self.sql)
        self.assertIn("user_id uuid NOT NULL UNIQUE", self.sql)
        self.assertIn("p.role='visitor'", self.sql)
        self.assertIn("va.active IS TRUE", self.sql)
        self.assertIn("va.is_active IS TRUE", self.sql)
        self.assertIn("pg_catalog.lower(pg_catalog.btrim(p.nickname))='test'", self.sql)

    def test_runtime_authorization_uses_auth_uid_and_private_designation(self):
        self.assertIn("v_actor uuid := auth.uid()", self.sql)
        self.assertIn("private.maintenance_test_is_designated_account(v_actor)", self.sql)
        self.assertIn("private.maintenance_scope_is_active('events_competitions')", self.sql)
        self.assertNotRegex(self.sql, r"raw_user_meta_data|user_metadata|request\.jwt\.claim\.email")

    def test_only_admin_can_designate_or_revoke(self):
        for function_name in (
            "maintenance_test_account_set_internal",
            "maintenance_test_account_revoke_internal",
            "maintenance_test_competition_create_internal",
        ):
            match = re.search(
                rf"CREATE FUNCTION private\.{function_name}\(.*?\$\$(.*?)\$\$;",
                self.sql,
                re.I | re.S,
            )
            self.assertIsNotNone(match, function_name)
            self.assertIn("public.is_admin()", match.group(1), function_name)
            self.assertIn("auth.uid()", match.group(1), function_name)

    def test_test_member_operations_only_write_private_test_tables(self):
        for function_name, target_table in (
            ("maintenance_test_register_internal", "private.maintenance_test_registrations"),
            ("maintenance_test_join_waitlist_internal", "private.maintenance_test_waitlist"),
            ("maintenance_test_checkin_internal", "private.maintenance_test_attendance"),
        ):
            match = re.search(
                rf"CREATE FUNCTION private\.{function_name}\(.*?\$\$(.*?)\$\$;",
                self.sql,
                re.I | re.S,
            )
            self.assertIsNotNone(match, function_name)
            self.assertIn(target_table, match.group(1))
            self.assertIn("private.maintenance_test_assert_member()", match.group(1))
            self.assertNotRegex(
                match.group(1),
                r"public\.competition_(registrations|waitlist|attendance)",
            )

    def test_every_private_table_has_rls_and_no_client_dml(self):
        tables = (
            "maintenance_test_account_designation",
            "maintenance_test_account_audit",
            "maintenance_test_competitions",
            "maintenance_test_registrations",
            "maintenance_test_waitlist",
            "maintenance_test_attendance",
        )
        for table in tables:
            self.assertIn(f"ALTER TABLE private.{table} ENABLE ROW LEVEL SECURITY;", self.sql)
        self.assertIn("FROM PUBLIC, anon, authenticated;", self.sql)
        self.assertNotRegex(self.sql, r"GRANT\s+(?:INSERT|UPDATE|DELETE)\b[^;]*TO\s+authenticated")

    def test_all_private_functions_have_empty_search_path_and_explicit_revoke(self):
        functions = re.findall(
            r"CREATE FUNCTION private\.([a-z0-9_]+)\s*\((.*?)\)\s*"
            r"(?:RETURNS .*?\n)?(.*?)(?:\$\$;)",
            self.sql,
            re.I | re.S,
        )
        self.assertGreaterEqual(len(functions), 8)
        for name, args, body in functions:
            self.assertIn("SET search_path = ''", body, name)
            identity_args = ", ".join(
                part.strip().split()[-1]
                for part in args.split(",")
                if part.strip()
            )
            signature = f"private.{name}({identity_args})"
            self.assertRegex(
                self.sql,
                rf"REVOKE ALL ON FUNCTION {re.escape(signature)} FROM PUBLIC, anon, authenticated;",
            )

    def test_test_fixture_proves_denials_and_production_rows_unchanged(self):
        for marker in (
            "ordinary_visitor_denied",
            "ordinary_member_denied",
            "disabled_test_account_denied",
            "production_admin_management_exception",
            "production event tables",
            "maintenance_test_registrations",
            "maintenance_test_waitlist",
            "maintenance_test_attendance",
        ):
            self.assertIn(marker, self.test_sql)

    def test_fixture_only_attempts_one_denied_production_write(self):
        # This single direct INSERT is deliberately wrapped in a test that
        # expects MAINTENANCE_ACTIVE. No fixture data is seeded into production tables.
        self.assertEqual(
            len(re.findall(
                r"INSERT\s+INTO\s+public\.competition_registrations",
                self.test_sql,
                re.I,
            )),
            1,
        )
        self.assertNotRegex(
            self.test_sql,
            r"UPDATE\s+public\.competition_(registrations|waitlist|attendance)",
        )
        self.assertNotRegex(
            self.test_sql,
            r"DELETE\s+FROM\s+public\.competition_(registrations|waitlist|attendance)",
        )
        self.assertIn("MAINTENANCE_ACTIVE", self.test_sql)


if __name__ == "__main__":
    unittest.main()
