"""Regression checks for the visitor-account deletion endpoint."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
EDGE = ROOT / "supabase" / "functions" / "delete-visitor" / "index.ts"


class VisitorAccountDeleteTests(unittest.TestCase):
    def test_frontend_calls_the_matching_endpoint_and_warns_about_permanent_data_removal(self):
        source = (ROOT / "admin.js").read_text(encoding="utf-8")
        self.assertIn("callEdge('delete-visitor',{user_id:id})", source)
        self.assertIn("無法復原", source)
        self.assertIn("data-vdel", source)

    def test_edge_function_uses_current_named_api_key_environment(self):
        source = EDGE.read_text(encoding="utf-8")
        self.assertIn('Deno.env.get("SUPABASE_PUBLISHABLE_KEYS")', source)
        self.assertIn('Deno.env.get("SUPABASE_SECRET_KEYS")', source)
        self.assertIn('from "./api-keys.ts"', source)
        self.assertNotIn('Deno.env.get("SUPABASE_ANON_KEY")', source)
        self.assertNotIn('Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")', source)

    def test_edge_function_supports_supabase_retry_preflight_header(self):
        source = EDGE.read_text(encoding="utf-8")
        self.assertIn("x-retry-count", source)
        self.assertIn("OPTIONS", source)
        self.assertIn("Access-Control-Allow-Origin", source)

    def test_edge_function_authenticates_admin_and_visitor_target(self):
        source = EDGE.read_text(encoding="utf-8")
        self.assertIn("callerClient.auth.getUser(tokenMatch[1])", source)
        self.assertIn('callerProfile?.role !== "admin"', source)
        self.assertIn('targetProfile?.role !== "visitor"', source)
        self.assertIn('.from("visitor_accounts")', source)
        self.assertIn("caller.id === userId", source)
        self.assertIn("deleteUser(userId)", source)

    def test_edge_function_fails_closed_when_release_history_references_target(self):
        source = EDGE.read_text(encoding="utf-8")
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
