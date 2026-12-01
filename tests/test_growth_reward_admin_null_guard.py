from pathlib import Path
import unittest


MIGRATION = Path("supabase/migrations/20261202003649_growth_reward_admin_null_guard.sql")


class GrowthRewardAdminNullGuardTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = MIGRATION.read_text(encoding="utf-8").lower()

    def test_both_functions_reject_missing_identity_and_null_role(self):
        self.assertGreaterEqual(self.sql.count("auth.uid() is null or caller_role is distinct from 'admin'"), 2)

    def test_definer_functions_use_empty_search_path(self):
        self.assertGreaterEqual(self.sql.count("security definer\nset search_path = ''"), 2)

    def test_anon_and_public_execute_are_revoked(self):
        self.assertGreaterEqual(self.sql.count("from public, anon"), 2)

    def test_authenticated_admin_ui_execute_is_preserved(self):
        self.assertGreaterEqual(self.sql.count("to authenticated"), 2)

    def test_migration_verifies_effective_acl(self):
        self.assertIn("has_function_privilege('anon'", self.sql)
        self.assertIn("has_function_privilege('authenticated'", self.sql)
        self.assertIn("anon still has execute", self.sql)


if __name__ == "__main__":
    unittest.main()
