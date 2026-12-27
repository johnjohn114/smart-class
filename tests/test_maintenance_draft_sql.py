import re
import unittest
from pathlib import Path

SQL_PATH = Path("supabase/sql/maintenance-private-schema-rpc-draft-v0.1.sql")
TABLES = (
    "maintenance_scopes", "maintenance_events", "maintenance_event_private_notes",
    "maintenance_event_scopes", "maintenance_audit_logs", "maintenance_idempotency",
)
RPCS = (
    "maintenance_status_public", "maintenance_admin_list", "maintenance_event_create",
    "maintenance_event_update", "maintenance_event_action",
)


class MaintenanceDraftSqlTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = SQL_PATH.read_text(encoding="utf-8")

    def test_schema_reuse_is_guarded_and_owned(self):
        self.assertIn("CREATE SCHEMA IF NOT EXISTS private AUTHORIZATION postgres;", self.sql)
        self.assertIn("pg_catalog.pg_get_userbyid(n.nspowner) <> 'postgres'", self.sql)
        self.assertIn("private schema contains existing objects", self.sql)
        self.assertIn("pg_catalog.pg_ts_config", self.sql)

    def test_preflight_requires_postgres_execution_role(self):
        self.assertIn("IF current_user <> 'postgres' THEN", self.sql)
        self.assertIn("SECURITY DEFINER helpers must be owned by the trusted postgres role", self.sql)

    def test_private_schema_default_privileges_are_restricted(self):
        self.assertIn("ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA private", self.sql)
        self.assertIn("REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated", self.sql)
        self.assertIn("REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated", self.sql)
        self.assertNotRegex(
            self.sql,
            r"ALTER DEFAULT PRIVILEGES FOR ROLE postgres\s+REVOKE EXECUTE ON FUNCTIONS",
        )
        self.assertIn("Do not change postgres global default privileges here.", self.sql)
        self.assertIn("a schema-specific", self.sql)
        self.assertIn("global default grants EXECUTE on new functions to PUBLIC", self.sql)
        private_functions = re.findall(
            r"CREATE FUNCTION private\.([a-z0-9_]+)\s*\(",
            self.sql,
            re.I,
        )
        for function_name in private_functions:
            with self.subTest(private_function=function_name):
                self.assertRegex(
                    self.sql,
                    rf"REVOKE ALL ON FUNCTION private\.{function_name}\(",
                )

    def test_every_private_table_has_rls(self):
        for table in TABLES:
            with self.subTest(table=table):
                self.assertRegex(
                    self.sql,
                    rf"ALTER TABLE private\.{table} ENABLE ROW LEVEL SECURITY;",
                )

    def test_public_admin_rpcs_are_invoker_wrappers_and_private_impls_are_hardened(self):
        for rpc in RPCS:
            with self.subTest(rpc=rpc):
                match = re.search(
                    rf"CREATE FUNCTION public\.{rpc}\(p_request jsonb\)(.*?)(?:\n\s*)?\$\$;",
                    self.sql,
                    re.I | re.S,
                )
                self.assertIsNotNone(match)
                self.assertRegex(match.group(1), r"SECURITY INVOKER")
                self.assertRegex(match.group(1), r"SET search_path = ''")
        for rpc in RPCS[1:]:
            with self.subTest(private_impl=rpc):
                match = re.search(
                    rf"CREATE FUNCTION private\.{rpc}_internal\(p_request jsonb\)(.*?)(?:\n\s*)?\$\$;",
                    self.sql,
                    re.I | re.S,
                )
                self.assertIsNotNone(match)
                self.assertRegex(match.group(1), r"SECURITY DEFINER")
                self.assertRegex(match.group(1), r"SET search_path = ''")
                self.assertRegex(match.group(1), r"public\.is_admin\(\)")
                self.assertRegex(match.group(1), r"auth\.uid\(\) IS NULL|v_actor IS NULL")

    def test_authenticated_has_no_direct_private_table_dml_or_sensitive_reads(self):
        self.assertNotRegex(self.sql, r"GRANT\s+(?:INSERT|UPDATE|DELETE)\b[^;]*TO\s+authenticated")
        self.assertIn("REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA private FROM PUBLIC, anon, authenticated;", self.sql)
        for table in (
            "maintenance_event_private_notes",
            "maintenance_audit_logs",
            "maintenance_idempotency",
        ):
            with self.subTest(table=table):
                self.assertNotRegex(
                    self.sql,
                    rf"GRANT\s+SELECT\b[^;]*ON\s+private\.{table}\b[^;]*TO\s+authenticated",
                )
        self.assertIn("Admin listing and audit access go through SECURITY DEFINER RPCs", self.sql)

    def test_admin_rpcs_are_not_executable_by_anon(self):
        for rpc in RPCS[1:]:
            self.assertRegex(
                self.sql,
                rf"REVOKE ALL ON FUNCTION public\.{rpc}\(jsonb\) FROM PUBLIC, anon;",
            )
        self.assertIn(
            "GRANT EXECUTE ON FUNCTION public.maintenance_status_public(jsonb) TO anon, authenticated;",
            self.sql,
        )

    def test_private_notes_are_separated_and_limited_to_5000(self):
        self.assertIn("char_length(internal_note) <= 5000", self.sql)
        self.assertEqual(self.sql.count("char_length(v_note)>5000"), 2)
        self.assertNotRegex(
            self.sql,
            r"CREATE TABLE private\.maintenance_events\s*\([^;]*\binternal_note\b",
        )
        self.assertNotIn("GRANT INSERT (event_id,internal_note)", self.sql)
        self.assertNotIn("GRANT UPDATE (internal_note,updated_at)", self.sql)
        self.assertNotRegex(self.sql, r"GRANT\s+(?:INSERT|UPDATE|DELETE)\b[^;]*TO\s+authenticated")

    def test_audit_log_is_append_only(self):
        self.assertIn("BEFORE UPDATE OR DELETE ON private.maintenance_audit_logs", self.sql)
        self.assertIn("BEFORE TRUNCATE ON private.maintenance_audit_logs", self.sql)

    def test_schedule_conflicts_are_serialized_and_scoped(self):
        self.assertEqual(self.sql.count("pg_catalog.pg_advisory_xact_lock(20261108,1)"), 3)
        self.assertIn("'site_core'=ANY(v_codes)", self.sql)
        self.assertGreaterEqual(
            self.sql.count("es.scope_code='site_core' OR es.scope_code=ANY(v_codes)"),
            3,
        )

    def test_idempotency_uses_server_hash_and_replay_guard(self):
        self.assertEqual(
            self.sql.count("pg_catalog.sha256(pg_catalog.convert_to(v_payload::text,'UTF8'))"),
            3,
        )
        self.assertEqual(self.sql.count("IDEMPOTENCY_KEY_REUSED"), 3)
        self.assertIn("PRIMARY KEY(actor_id, idempotency_key)", self.sql)


if __name__ == "__main__":
    unittest.main()
