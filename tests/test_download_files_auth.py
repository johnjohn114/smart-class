from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class DownloadFilesAuthTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = (ROOT / "app.js").read_text(encoding="utf-8")

    def function_body(self, name):
        match = re.search(
            rf"async function {re.escape(name)}\\(\\)\\s*\\{{([\\s\\S]*?)(?=\\n(?:async )?function |\\Z)",
            self.app,
        )
        self.assertIsNotNone(match, f"Missing function: {name}")
        return match.group(1)

    def test_download_list_requires_visitor_session_before_request(self):
        body = self.function_body("loadDownloadFilesPublic")
        self.assertLess(body.index("const token=visitorToken()"),
                        body.index("fetch(SUPABASE_URL+'/rest/v1/download_files"))
        self.assertIn("if(!token)throw new Error(", body)
        self.assertIn("Authorization:'Bearer '+token", body)
        self.assertIn("apikey:SUPABASE_ANON_KEY", body)

    def test_http_errors_are_not_reported_as_empty_results(self):
        body = self.function_body("loadDownloadFilesPublic")
        self.assertIn("if(!r.ok)", body)
        self.assertIn("下載清單讀取失敗（HTTP '+r.status+'）", body)
        self.assertIn("const rows=await r.json()", body)
        self.assertNotIn("const rows=r.ok?await r.json():[]", body)

    def test_download_action_keeps_authenticated_token_and_maintenance_guard(self):
        body = self.function_body("loadDownloadFilesPublic")
        self.assertIn("await assertMaintenanceFeatureAvailable('downloads_app')", body)
        self.assertIn("Authorization:'Bearer '+visitorToken()", body)
        self.assertIn("Authorization:'Bearer '+t", body)

    def test_page_waits_for_session_validation_before_loading_downloads(self):
        match = re.search(
            r"window\.addEventListener\('DOMContentLoaded',async\(\)=>\{([\s\S]*?)\}\);",
            self.app,
        )
        self.assertIsNotNone(match)
        body = match.group(1)
        self.assertLess(body.index("await ensureVisitorSession()"),
                        body.index("loadDownloadFilesPublic()"))

    def test_download_list_is_published_only_and_uses_expected_order(self):
        body = self.function_body("loadDownloadFilesPublic")
        self.assertIn("/rest/v1/download_files?select=*&published=eq.true&order=created_at.desc", body)


if __name__ == "__main__":
    unittest.main()
