import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SQL_PATH = ROOT / "supabase/sql/maintenance-test-account-isolation-draft-v0.1.sql"
TEST_PATH = ROOT / "supabase/tests/sql/maintenance-test-account-isolation.test.sql"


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
            with self.subTest(function=function_name):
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
            with self.subTest(function=function_name):
                match = re.search(
                    rf"CREATE FUNCTION private\.{function_name}\(.*?\$\$(.*?)\$\$;",
                    self.sql,
                    re.I | re.S,
                )
                self.assertIsNotNone(match, function_name)
                self.assertIn(target_table, match.group(1))
                self.assertIn("private.maintenance_test_assert_member()", match.group(1))
                self.assertNotRegex(match.group(1), r"public\.competition_(registrations|waitlist|attendance)")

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

    def test_fixture_proves_denials_and_admin_exception(self):
        for marker in (
            "ordinary_visitor_denied",
            "ordinary_member_denied",
            "disabled_test_account_denied",
            "production_admin_management_exception",
            "maintenance_test_registrations",
            "maintenance_test_waitlist",
            "maintenance_test_attendance",
        ):
            self.assertIn(marker, self.test_sql)
        self.assertNotIn("production_write_stays_blocked", self.test_sql)

    def test_test_account_flow_never_writes_production_event_tables(self):
        # A single explicit admin-management fixture is allowed to touch production
        # tables. Outside that verified-admin block, no production event DML is allowed.
        start = self.test_sql.index("DO $production_admin_management_exception$")
        end = self.test_sql.index("$production_admin_management_exception$;", start)
        admin_block = self.test_sql[start:end]
        member_flow = self.test_sql[:start] + self.test_sql[end + len("$production_admin_management_exception$;"):]
        self.assertRegex(
            admin_block,
            r"INSERT\s+INTO\s+public\.competition_registrations",
        )
        production_dml = re.compile(
            r"(?im)^\\s*(?:INSERT\\s+INTO|UPDATE|DELETE\\s+FROM)\\s+public\\.competition_(?:registrations|waitlist|attendance)\\b"
        )
        self.assertIsNone(production_dml.search(member_flow))
        self.assertIsNotNone(production_dml.search(
            "INSERT INTO public.competition_registrations(id) VALUES('fixture');"
        ), "guard must detect a production-table INSERT")
        self.assertIsNotNone(production_dml.search(
            "UPDATE public.competition_waitlist SET id=id;"
        ), "guard must detect a production-table UPDATE")
        self.assertIsNotNone(production_dml.search(
            "DELETE FROM public.competition_attendance WHERE id='fixture';"
        ), "guard must detect a production-table DELETE")
        self.assertIn("maintenance_test_register(first_test_id)", self.test_sql)
        self.assertIn("maintenance_test_join_waitlist(second_test_id)", self.test_sql)
        self.assertIn("maintenance_test_checkin(first_test_id)", self.test_sql)

    def test_admin_exception_is_checked_under_admin_identity_only(self):
        start = self.test_sql.index("DO $production_admin_management_exception$")
        end = self.test_sql.index("$production_admin_management_exception$;", start)
        block = self.test_sql[start:end]
        self.assertIn("INSERT INTO public.competition_registrations", block)
        self.assertIn("DELETE FROM public.competition_registrations", block)
        self.assertIn("00000000-0000-4000-8000-000000000001", self.test_sql[max(0, start - 180):start])


if __name__ == "__main__":
    unittest.main()
