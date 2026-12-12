"""Regression checks for the visitor password minimum policy."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
FUNCTIONS = (
    "manage-visitors",
    "create-visitor",
    "set-visitor-password",
    "reset-visitor-password",
)


class VisitorPasswordMinimumTests(unittest.TestCase):
    def test_all_visitor_password_functions_require_eight_characters(self):
        for function in FUNCTIONS:
            with self.subTest(function=function):
                source = (
                    ROOT / "supabase" / "functions" / function / "index.ts"
                ).read_text(encoding="utf-8")
                self.assertIn("password.length < 8", source)
                self.assertIn("密碼至少需要 8 個字元", source)
                self.assertNotIn("password.length < 6", source)
                self.assertNotIn("密碼至少需要 6 個字元", source)

    def test_frontend_visitor_endpoints_require_admin_checks(self):
        for function in ("create-visitor", "reset-visitor-password", "delete-visitor"):
            with self.subTest(function=function):
                source = (ROOT / "supabase" / "functions" / function / "index.ts").read_text(encoding="utf-8")
                self.assertIn("auth.getUser()", source)
                self.assertIn('.from("profiles")', source)
                self.assertRegex(source, r'profile(?:\\.|\\?\\.)role !== "admin"')

    def test_delete_endpoint_checks_visitor_identity(self):
        source = (ROOT / "supabase" / "functions" / "delete-visitor" / "index.ts").read_text(encoding="utf-8")
        self.assertIn('.from("visitor_accounts")', source)
        self.assertIn('targetProfile?.role !== "visitor"', source)
        self.assertIn("auth.admin.deleteUser(userId)", source)
        self.assertIn("不能刪除目前登入的管理員帳號", source)

    def test_password_input_is_not_trimmed(self):
        for function in ("create-visitor", "set-visitor-password", "reset-visitor-password"):
            with self.subTest(function=function):
                source = (
                    ROOT / "supabase" / "functions" / function / "index.ts"
                ).read_text(encoding="utf-8")
                self.assertRegex(source, r'const password = String\(body(?:\?\.)?\.password \|\| ""\);' )
                self.assertNotIn(".trim()", source[source.find("const password"):source.find("const password") + 100])


if __name__ == "__main__":
    unittest.main()
