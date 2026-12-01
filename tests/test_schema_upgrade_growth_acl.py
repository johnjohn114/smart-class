import re
import unittest
from pathlib import Path


SQL_PATH = Path(__file__).resolve().parents[1] / "schema_upgrade_rerunnable.sql"
SQL = SQL_PATH.read_text(encoding="utf-8")


class SchemaUpgradeGrowthAclTests(unittest.TestCase):
    def assert_revoke_is_final_for(self, signature):
        pattern = re.compile(
            r"REVOKE EXECUTE ON FUNCTION public\."
            + re.escape(signature)
            + r"\s+FROM PUBLIC, anon, authenticated;",
            re.IGNORECASE,
        )
        matches = list(pattern.finditer(SQL))
        self.assertTrue(matches, f"missing final API-role revoke for {signature}")
        last_revoke = matches[-1].start()
        trailing = SQL[last_revoke:]
        self.assertNotRegex(
            trailing,
            r"GRANT EXECUTE ON FUNCTION public\."
            + re.escape(signature)
            + r"\s+TO\s+(?:PUBLIC|anon|authenticated)\b",
            f"later grant reopens member access for {signature}",
        )

    def test_internal_growth_rpcs_end_with_member_execute_revoked(self):
        for signature in (
            "award_growth_points(uuid, integer, text, text, text, text, uuid)",
            "refresh_growth_level(uuid)",
            "check_growth_achievements(uuid)",
        ):
            with self.subTest(signature=signature):
                self.assert_revoke_is_final_for(signature)

    def test_service_role_remains_allowed_for_server_growth_rpcs(self):
        for signature in (
            "award_growth_points(uuid, integer, text, text, text, text, uuid)",
            "refresh_growth_level(uuid)",
            "check_growth_achievements(uuid)",
        ):
            with self.subTest(signature=signature):
                self.assertRegex(
                    SQL,
                    r"GRANT EXECUTE ON FUNCTION public\."
                    + re.escape(signature)
                    + r"\s+TO service_role;",
                )

    def test_trigger_functions_end_with_direct_api_execute_revoked(self):
        for signature in (
            "growth_registration_reward()",
            "growth_result_reward()",
            "check_competition_registration_rules()",
        ):
            with self.subTest(signature=signature):
                self.assert_revoke_is_final_for(signature)


if __name__ == "__main__":
    unittest.main()
