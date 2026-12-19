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

    def test_older_authorization_migration_does_not_downgrade_admin_search_path(self):
        older = Path(
            "supabase/migrations/202611160001_growth_function_authorization_hardening.sql"
        ).read_text(encoding="utf-8").lower()
        for function in ("admin_delete_growth_reward", "admin_upsert_growth_reward"):
            start = older.index(f"create or replace function public.{function}(")
            end = older.index("$function$;", start)
            definition = older[start:end]
            self.assertIn("security definer", definition)
            self.assertIn("set search_path = ''", definition)
            self.assertNotIn("set search_path to 'public'", definition)
            self.assertIn("caller_role is distinct from 'admin'", definition)

    def test_migration_verifies_effective_acl(self):
        self.assertIn("has_function_privilege('anon'", self.sql)
        self.assertIn("has_function_privilege('authenticated'", self.sql)
        self.assertIn("anon still has execute", self.sql)


if __name__ == "__main__":
    unittest.main()
