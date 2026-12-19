import pathlib
import tomllib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class SupabaseApiSchemaExposureTests(unittest.TestCase):
    def test_private_schema_is_not_exposed_to_postgrest(self):
        config = tomllib.loads((ROOT / "supabase" / "config.toml").read_text())
        schemas = config["api"]["schemas"]
        self.assertIn("public", schemas)
        self.assertIn("graphql_public", schemas)
        self.assertNotIn("private", schemas)
        self.assertEqual(len(schemas), len(set(schemas)))

    def test_member_activity_frontend_requests_only_required_columns(self):
        app = (ROOT / "app.js").read_text()
        start = app.index("async function loadMyActivityHistory")
        end = app.index("async function loadActivityLeaderboard", start)
        member_loader = app[start:end]
        self.assertIn(
            "select=attended_count,late_count,no_show_count,activity_points",
            member_loader,
        )
        self.assertNotIn("select=*", member_loader)
        self.assertIn("活動統計讀取失敗", member_loader)

    def test_public_leaderboard_frontend_never_falls_back_to_member_view(self):
        app = (ROOT / "app.js").read_text()
        start = app.index("async function loadActivityLeaderboard")
        end = app.index("async function loadMyCompetitions", start)
        leaderboard_loader = app[start:end]
        self.assertIn(
            "select=nickname,attended_count,activity_points",
            leaderboard_loader,
        )
        self.assertNotIn("activity_member_stats", leaderboard_loader)

    def test_candidate_migration_uses_private_security_definer_projection(self):
        migration = next((ROOT / "supabase" / "migrations").glob(
            "*_activity_leaderboard_privacy_hardening.sql"
        )).read_text()
        self.assertIn("CREATE SCHEMA IF NOT EXISTS private", migration)
        self.assertIn("REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated, service_role", migration)
        self.assertIn("SECURITY DEFINER", migration)
        self.assertIn("SET search_path = ''", migration)
        self.assertIn("OWNER TO postgres", migration)
        self.assertIn("security_invoker = true", migration)
        self.assertIn("security_barrier = true", migration)
        self.assertIn("GRANT EXECUTE ON FUNCTION private.activity_public_leaderboard_rows()", migration)

    def test_public_leaderboard_contract_has_only_three_fields(self):
        migration = next((ROOT / "supabase" / "migrations").glob(
            "*_activity_leaderboard_privacy_hardening.sql"
        )).read_text()
        self.assertIn("nickname text", migration)
        self.assertIn("attended_count integer", migration)
        self.assertIn("activity_points integer", migration)
        self.assertNotIn("user_id text", migration)
        self.assertNotIn("late_count integer", migration)


if __name__ == "__main__":
    unittest.main()
