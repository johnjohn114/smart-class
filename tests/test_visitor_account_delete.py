"""Regression checks for the visitor-account deletion endpoint."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class VisitorAccountDeleteTests(unittest.TestCase):
    def test_frontend_calls_the_matching_endpoint_and_warns_about_permanent_data_removal(self):
        source = (ROOT / "admin.js").read_text(encoding="utf-8")
        self.assertIn("callEdge('delete-visitor',{user_id:id})", source)
        self.assertIn("無法復原", source)
        self.assertIn("data-vdel", source)

    def test_edge_function_requires_exact_origin_and_post(self):
        source = (ROOT / "supabase" / "functions" / "delete-visitor" / "index.ts").read_text(encoding="utf-8")
        self.assertIn('const ALLOWED_ORIGIN = "https://johnjohn114.github.io"', source)
        self.assertIn('if (origin !== ALLOWED_ORIGIN)', source)
        self.assertIn('req.method === "OPTIONS"', source)
        self.assertIn('req.method !== "POST"', source)
        self.assertIn("application/json", source)

    def test_edge_function_authenticates_admin_and_visitor_target(self):
        source = (ROOT / "supabase" / "functions" / "delete-visitor" / "index.ts").read_text(encoding="utf-8")
        self.assertIn("callerClient.auth.getUser(tokenMatch[1])", source)
        self.assertIn('callerProfile?.role !== "admin"', source)
        self.assertIn('targetProfile?.role !== "visitor"', source)
        self.assertIn('.from("visitor_accounts")', source)
        self.assertIn("caller.id === userId", source)
        self.assertIn("deleteUser(userId)", source)

    def test_edge_function_fails_closed_when_release_history_references_target(self):
        source = (ROOT / "supabase" / "functions" / "delete-visitor" / "index.ts").read_text(encoding="utf-8")
        self.assertIn('.from("app_releases")', source)
        self.assertIn('.eq("created_by", userId)', source)
        self.assertIn("releaseCount || 0", source)
        self.assertIn("未執行刪除", source)

    def test_config_enables_gateway_jwt_verification(self):
        source = (ROOT / "supabase" / "config.toml").read_text(encoding="utf-8")
        self.assertIn("[functions.delete-visitor]", source)
        self.assertIn("verify_jwt = true", source.split("[functions.delete-visitor]", 1)[1].split("[", 1)[0])


if __name__ == "__main__":
    unittest.main()
