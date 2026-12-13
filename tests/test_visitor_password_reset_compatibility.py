"""Regression checks for visitor password reset endpoint compatibility."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class VisitorPasswordResetCompatibilityTests(unittest.TestCase):
    def test_reset_endpoint_requires_admin_and_targets_visitor_only(self):
        source = (
            ROOT / "supabase" / "functions" / "reset-visitor-password"
            / "index.ts"
        ).read_text(encoding="utf-8")
        self.assertIn("auth.getUser()", source)
        self.assertIn('profile?.role !== "admin"', source)
        self.assertIn('.from("visitor_accounts")', source)
        self.assertIn('if (!visitor)', source)

    def test_reset_endpoint_enforces_eight_characters_without_trimming(self):
        source = (
            ROOT / "supabase" / "functions" / "reset-visitor-password"
            / "index.ts"
        ).read_text(encoding="utf-8")
        self.assertIn("password.length < 8", source)
        self.assertIn('const password = String(body.password || "");', source)
        self.assertNotIn('String(body.password || "").trim()', source)


if __name__ == "__main__":
    unittest.main()
