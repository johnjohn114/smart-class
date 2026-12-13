import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parents[1]
BOOTSTRAP = ROOT / "schema_upgrade_rerunnable.sql"


class LegacyBootstrapOrderTests(unittest.TestCase):
    def test_growth_achievement_table_exists_before_constraint_changes(self):
        sql = BOOTSTRAP.read_text(encoding="utf-8").lower()
        create = sql.index("create table if not exists public.growth_achievements")
        drop_statement = (
            "alter table public.growth_achievements drop constraint if exists "
            "growth_achievements_achievement_type_check"
        )
        add_statement = (
            "alter table public.growth_achievements add constraint "
            "growth_achievements_achievement_type_check"
        )
        drop_positions = []
        start = 0
        while True:
            position = sql.find(drop_statement, start)
            if position < 0:
                break
            drop_positions.append(position)
            start = position + len(drop_statement)

        self.assertTrue(drop_positions, "expected at least one constraint replacement")
        self.assertTrue(all(position > create for position in drop_positions))
        for position in drop_positions:
            following_add = sql.find(add_statement, position)
            self.assertGreater(following_add, position)

    def test_growth_achievement_function_is_after_dependent_tables(self):
        sql = BOOTSTRAP.read_text(encoding="utf-8").lower()
        achievement_table = sql.index("create table if not exists public.growth_achievements")
        user_achievement_table = sql.index(
            "create table if not exists public.growth_user_achievements"
        )
        function = sql.index(
            "create or replace function public.check_growth_achievements"
        )
        self.assertLess(achievement_table, function)
        self.assertLess(user_achievement_table, function)


if __name__ == "__main__":
    unittest.main()
