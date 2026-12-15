"""Regression checks for the activity leaderboard privacy boundary."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
MIGRATION = (
    ROOT / "supabase" / "migrations"
    / "20261214125121_activity_leaderboard_privacy_hardening.sql"
)


class ActivityLeaderboardPrivacyTests(unittest.TestCase):
    def test_canonical_migration_hardens_private_member_view(self):
        source = MIGRATION.read_text(encoding="utf-8").lower()
        self.assertIn("alter view public.activity_member_stats", source)
        self.assertIn("security_invoker = true", source)
        self.assertIn("revoke all privileges on table public.activity_member_stats", source)
        self.assertIn("grant select on table public.activity_member_stats", source)

    def test_public_projection_is_limited_and_invoker_view(self):
        source = MIGRATION.read_text(encoding="utf-8").lower()
        self.assertIn("create schema if not exists private", source)
        self.assertIn("private.activity_public_leaderboard_rows", source)
        self.assertIn("security definer", source)
        self.assertIn("set search_path = ''", source)
        self.assertIn("with (security_barrier = true, security_invoker = true)", source)
        view_definition = source.split(
            "create or replace view public.activity_public_leaderboard", 1
        )[1]
        view_select = view_definition.split(";", 1)[0]
        self.assertIn("select nickname, attended_count, activity_points", view_select)
        for private_field in ("user_id", "late_count", "no_show_count", "checkin_points", "completion_points"):
            self.assertNotIn(private_field, view_select)

    def test_frontend_never_falls_back_to_private_stats_view(self):
        source = (ROOT / "app.js").read_text(encoding="utf-8")
        start = source.index("async function loadActivityLeaderboard(){")
        end = source.index("\n}", start) + 2
        function = source[start:end]
        self.assertIn("activity_public_leaderboard", function)
        self.assertNotIn("activity_member_stats", function)
        self.assertNotIn("late_count", function)
        self.assertNotIn("no_show_count", function)
        self.assertIn("if(!r.ok)", function)
        self.assertIn("return;", function)


if __name__ == "__main__":
    unittest.main()
