import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]
BOOTSTRAP = ROOT / "schema_upgrade_rerunnable.sql"


class LegacyBootstrapOrderTests(unittest.TestCase):
    def test_growth_achievement_table_exists_before_constraint_changes(self):
        sql = BOOTSTRAP.read_text(encoding="utf-8").lower()
        create = sql.index("create table if not exists public.growth_achievements")
        drop = sql.index(
            "alter table public.growth_achievements drop constraint if exists "
            "growth_achievements_achievement_type_check"
        )
        add = sql.index(
            "alter table public.growth_achievements add constraint "
            "growth_achievements_achievement_type_check"
        )
        self.assertLess(create, drop)
        self.assertLess(drop, add)
        self.assertEqual(
            sql.count(
                "alter table public.growth_achievements drop constraint if exists "
                "growth_achievements_achievement_type_check"
            ),
            1,
        )


if __name__ == "__main__":
    unittest.main()
