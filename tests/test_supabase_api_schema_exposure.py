import pathlib
import tomllib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class SupabaseApiSchemaExposureTests(unittest.TestCase):
    def test_private_schema_is_not_exposed_to_postgrest(self):
        config = tomllib.loads((ROOT / "supabase" / "config.toml").read_text())
        schemas = config["api"]["schemas"]
        self.assertIn("public", schemas)
        self.assertIn("graphql_public", schemas)
        self.assertNotIn("private", schemas)
        self.assertEqual(len(schemas), len(set(schemas)))


if __name__ == "__main__":
    unittest.main()
