import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "supabase/migrations/20261030000100_profiles_foundation.sql"
WORKFLOW = ROOT / ".github/workflows/maintenance-edge-functions.yml"


class ProfilesFoundationMigrationTests(unittest.TestCase):
    def test_foundation_precedes_app_releases_migration(self):
        files = sorted((ROOT / "supabase/migrations").glob("*.sql"))
        foundation = next(i for i, path in enumerate(files) if path.name == MIGRATION.name)
        app_releases = next(i for i, path in enumerate(files) if path.name == "202610310001_app_releases.sql")
        self.assertLess(foundation, app_releases)

    def test_migration_contains_production_profile_contract(self):
        sql = MIGRATION.read_text(encoding="utf-8").lower()
        for fragment in (
            "nickname text",
            "member_no integer",
            "growth_points integer not null default 0",
            "growth_level text not null default 'newbie'",
            "profiles_member_no_uidx",
            "profile_admin_all",
            "profile_self_read",
            "profile_self_update",
            "trg_profiles_member_no",
            "trg_protect_profile_fields",
            "security definer",
            "set search_path = ''",
            "member_no_counter",
        ):
            with self.subTest(fragment=fragment):
                self.assertIn(fragment, sql)

    def test_workflow_runs_disposable_foundation_regression(self):
        workflow = WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("profiles-foundation.test.sql", workflow)
        self.assertIn("test_profiles_foundation_migration.py", workflow)


if __name__ == "__main__":
    unittest.main()
