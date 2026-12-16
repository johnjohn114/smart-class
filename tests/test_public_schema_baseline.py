import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "supabase/migrations/20261030000000_public_schema_baseline.sql"
WORKFLOW = ROOT / ".github/workflows/maintenance-edge-functions.yml"
AUDIT_WORKFLOW = ROOT / ".github/workflows/26-11-7-migration-replay-audit.yml"


class PublicSchemaBaselineTests(unittest.TestCase):
    def test_baseline_precedes_all_following_application_migrations(self):
        files = sorted((ROOT / "supabase/migrations").glob("*.sql"))
        self.assertEqual(files[0].name, MIGRATION.name)

    def test_baseline_declares_production_schema_inventory(self):
        sql = MIGRATION.read_text(encoding="utf-8").lower()
        for fragment in (
            "create table public.profiles",
            "create table public.competition_waitlist",
            '"position" integer not null',
            "create schema if not exists extensions",
            "create extension if not exists pgcrypto with schema extensions",
            "create extension if not exists \"uuid-ossp\" with schema extensions",
            "activity_member_stats",
            "profile_self_read",
            "trg_profiles_member_no",
            "member_no_counter",
            "revoke all privileges on function public.is_admin()",
        ):
            with self.subTest(fragment=fragment):
                self.assertIn(fragment, sql)

    def test_workflows_run_full_baseline_regression(self):
        for workflow in (WORKFLOW, AUDIT_WORKFLOW):
            source = workflow.read_text(encoding="utf-8")
            self.assertIn("public-schema-baseline.test.sql", source)
            self.assertIn("test_public_schema_baseline.py", source)


if __name__ == "__main__":
    unittest.main()
