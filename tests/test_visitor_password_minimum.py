"""Regression checks for the visitor password minimum policy."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]
FUNCTIONS = (
    "manage-visitors",
    "create-visitor",
    "set-visitor-password",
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

    def test_password_input_is_not_trimmed(self):
        for function in ("create-visitor", "set-visitor-password"):
            with self.subTest(function=function):
                source = (
                    ROOT / "supabase" / "functions" / function / "index.ts"
                ).read_text(encoding="utf-8")
                self.assertIn('const password = String(body.password || "");', source)
                self.assertNotIn('String(body.password || "").trim()', source)


if __name__ == "__main__":
    unittest.main()
