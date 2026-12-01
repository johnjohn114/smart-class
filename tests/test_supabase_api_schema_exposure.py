import pathlib
import tomllib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class SupabaseApiSchemaExposureTests(unittest.TestCase):
    def test_private_schema_is_not_exposed_to_postgrest(self):
        config = tomllib.loads((ROOT / "supabase" / "config.toml").read_text())
        schemas = config["api"]["schemas"]
        self.assertIn("public", schemas)
        self.assertNotIn("private", schemas)
        self.assertEqual(len(schemas), len(set(schemas)))

    def test_maintenance_migration_documents_private_schema_boundary(self):
        sql = (ROOT / "supabase" / "migrations" /
               "20261117121103_maintenance_system_initial.sql").read_text()
        self.assertIn("CREATE SCHEMA private", sql)
        self.assertIn("Keep private excluded from Data API Exposed schemas", sql)
        self.assertIn("SECURITY INVOKER", sql)


if __name__ == "__main__":
    unittest.main()
