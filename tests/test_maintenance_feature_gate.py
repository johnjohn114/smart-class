from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class MaintenanceFeatureGateTests(unittest.TestCase):
    def test_public_client_is_disabled_until_explicit_enable(self):
        config = (ROOT / "config.js").read_text(encoding="utf-8")
        client = (ROOT / "maintenance-client.js").read_text(encoding="utf-8")
        self.assertIn("const MAINTENANCE_FEATURE_ENABLED = false;", config)
        guard = "if (typeof MAINTENANCE_FEATURE_ENABLED === 'undefined' || MAINTENANCE_FEATURE_ENABLED !== true) return;"
        self.assertIn(guard, client)
        self.assertLess(client.index(guard), client.index("async function fetchStatus"))

    def test_public_config_does_not_ship_demo_visitor_password(self):
        config = (ROOT / "config.js").read_text(encoding="utf-8")
        app = (ROOT / "app.js").read_text(encoding="utf-8")
        self.assertNotIn("DEMO_VISITOR_PASSWORD", config)
        self.assertIn("const email=$('visitorEmail').value.trim(),password=$('visitorPassword').value;", app)
        self.assertIn("body:JSON.stringify({email,password})", app)

    def test_admin_mutations_stay_disabled_until_backend_list_succeeds(self):
        script = (ROOT / "admin.js").read_text(encoding="utf-8")
        html = (ROOT / "admin.html").read_text(encoding="utf-8")
        self.assertIn("let maintenanceBackendReady = false;", script)
        self.assertIn("if (save) save.disabled = !maintenanceBackendReady;", script)
        self.assertIn("maintenanceSetBackendState(true, '維護後端連線正常，可以使用管理功能。');", script)
        self.assertIn("maintenanceSetBackendState(false, statusMessage);", script)
        self.assertIn('id="maintenanceBackendStatus"', html)
        self.assertIn("function maintenanceIsMissingBackend(error, includeRpcNotFound = false)", script)

    def test_admin_maintenance_tab_is_hidden_by_default(self):
        html = (ROOT / "admin.html").read_text(encoding="utf-8")
        script = (ROOT / "admin.js").read_text(encoding="utf-8")
        self.assertIn('data-tab="maintenanceTab" hidden', html)
        self.assertIn("if (maintenanceEnabled) maintenanceTabButton?.removeAttribute('hidden');", script)
        self.assertIn("if (!maintenanceEnabled) return;", script)


    def test_app_release_download_waits_for_maintenance_guard(self):
        center = (ROOT / "app-release-center.js").read_text(encoding="utf-8")
        html = (ROOT / "app-updates.html").read_text(encoding="utf-8")
        self.assertIn("data-app-release-download", center)
        self.assertIn("await assertDownloadAvailable();", center)
        self.assertIn("await client.assertAvailable('downloads_app');", center)
        self.assertIn("if(!client||typeof client.assertAvailable!=='function')", center)
        self.assertNotIn('href=\'+esc(x.apk_url)+\'', center)
        self.assertIn('id="appReleaseList"', html)


if __name__ == "__main__":
    unittest.main()
