"""Regression checks for visitor Edge Function password and authorization guards."""

from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
PASSWORD_FUNCTIONS = (
    "manage-visitors",
    "create-visitor",
    "set-visitor-password",
    "reset-visitor-password",
)
ADMIN_FUNCTIONS = ("create-visitor", "reset-visitor-password", "delete-visitor")


class VisitorEdgeFunctionGuardTests(unittest.TestCase):
    def read_function(self, name):
        return (ROOT / "supabase" / "functions" / name / "index.ts").read_text(encoding="utf-8")

    def test_all_password_functions_require_eight_characters(self):
        for name in PASSWORD_FUNCTIONS:
            with self.subTest(function=name):
                source = self.read_function(name)
                self.assertIn("password.length < 8", source)
                self.assertIn("密碼至少需要 8 個字元", source)
                self.assertNotIn("password.length < 6", source)

    def test_frontend_used_functions_verify_admin(self):
        for name in ADMIN_FUNCTIONS:
            with self.subTest(function=name):
                source = self.read_function(name)
                self.assertIn("auth.getUser()", source)
                self.assertIn('.from("profiles")', source)
                self.assertTrue(
                    'profile.role !== "admin"' in source
                    or 'profile?.role !== "admin"' in source
                )

    def test_delete_checks_visitor_identity_before_auth_deletion(self):
        source = self.read_function("delete-visitor")
        self.assertIn('.from("visitor_accounts")', source)
        self.assertIn('targetProfile?.role !== "visitor"', source)
        self.assertIn("auth.admin.deleteUser(userId)", source)
        self.assertLess(source.index("targetProfile?.role"), source.index("auth.admin.deleteUser(userId)"))
        self.assertIn("不能刪除目前登入的管理員帳號", source)

    def test_password_values_are_not_trimmed(self):
        for name in ("create-visitor", "set-visitor-password", "reset-visitor-password"):
            with self.subTest(function=name):
                source = self.read_function(name)
                self.assertTrue(
                    'const password = String(body.password || "");' in source
                    or 'const password = String(body?.password || "");' in source
                )


if __name__ == "__main__":
    unittest.main()
