-- 26.11.7 production baseline preflight (READ ONLY)
-- SELECT statements only. Does not install or modify database objects.
select current_database() as database_name,
       current_setting('server_version') as postgres_version,
       now() as inspected_at;

select version, name
from supabase_migrations.schema_migrations
order by version;

select
  to_regnamespace('private') is not null as private_schema_exists,
  to_regprocedure('public.is_admin()') is not null as has_is_admin,
  to_regprocedure('auth.uid()') is not null as has_auth_uid,
  to_regprocedure('pg_catalog.sha256(bytea)') is not null as has_sha256,
  to_regprocedure('public.maintenance_status_public(jsonb)') is not null as has_public_status_rpc,
  to_regprocedure('public.maintenance_admin_list(jsonb)') is not null as has_admin_list_rpc,
  to_regprocedure('public.maintenance_event_create(jsonb)') is not null as has_event_create_rpc,
  to_regprocedure('public.maintenance_event_update(jsonb)') is not null as has_event_update_rpc,
  to_regprocedure('public.maintenance_event_action(jsonb)') is not null as has_event_action_rpc;

select n.nspname as schema_name, c.relname as object_name, c.relkind as object_kind
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname in ('public','private')
  and (c.relname like '%maintenance%'
       or c.relname in ('profiles','competition_registrations'))
order by n.nspname, c.relname;

select p.oid::regprocedure as function_signature,
       p.prosecdef as security_definer,
       p.provolatile as volatility,
       has_function_privilege('anon', p.oid, 'EXECUTE') as anon_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_execute
from pg_proc p
where p.oid in (
  to_regprocedure('public.is_admin()'),
  to_regprocedure('public.maintenance_status_public(jsonb)'),
  to_regprocedure('public.maintenance_admin_list(jsonb)'),
  to_regprocedure('public.maintenance_event_create(jsonb)'),
  to_regprocedure('public.maintenance_event_update(jsonb)'),
  to_regprocedure('public.maintenance_event_action(jsonb)')
)
order by 1;
