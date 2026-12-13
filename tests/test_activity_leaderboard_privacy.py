"""Regression checks for the public activity leaderboard privacy boundary."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class ActivityLeaderboardPrivacyTests(unittest.TestCase):
    def test_public_view_exposes_only_approved_aggregate_fields(self):
        source = (
            ROOT / "supabase" / "candidate_sql"
            / "activity_public_leaderboard_view.sql"
        ).read_text(encoding="utf-8")
        select_part = source.split("FROM public.competition_attendance", 1)[0]
        self.assertIn("AS nickname", select_part)
        self.assertIn("AS attended_count", select_part)
        self.assertIn("AS activity_points", select_part)
        self.assertNotIn("late_count", select_part)
        self.assertNotIn("no_show_count", select_part)
        self.assertNotIn("user_id", select_part)

    def test_public_leaderboard_never_falls_back_to_private_stats_view(self):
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
