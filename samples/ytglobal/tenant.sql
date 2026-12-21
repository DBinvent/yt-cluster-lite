-- SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
-- YT global node: one tenant (a developer's account), as postgres. A tenant is a database of its own, named
-- a_<12 lowercase letters or digits>, owned by a role of the same name that cannot log in: the SQL proxy enters
-- it (SET, never INHERIT); nothing else of the instance reaches into it.
--
--   psql -d postgres -v db=a_7f3k00000001 -f tenant.sql                          the database and its role
--   psql -d a_7f3k00000001 -v part=tenant -v org=<organization> -v iss="<issuer> <JWKS>" -f tenant.sql
--   psql -d a_7f3k00000001 -v part=table -v t=public.items -f tenant.sql         a table synced with its cells
--
-- On a YT global node the back office does these steps through SECURITY DEFINER functions of postgres that
-- check every name first; its own role may run nothing else (it reads no tenant's table).

\if :{?part}
\else
\set part catalog
\endif
select (:'part' = 'catalog') as is_catalog, (:'part' = 'tenant') as is_tenant, (:'part' = 'table') as is_table \gset

\if :is_catalog
\if :{?db}
\else
\echo 'db: the tenant database, a_<12>'
\quit
\endif
select :'db' ~ '^a_[a-z0-9]{12}$' as ok \gset
\if :ok
\else
\echo 'not a tenant database name'
\quit
\endif
-- yt_info's orders make and drop databases on every node: no one but postgres may give them
revoke execute on function public.yt_info(text) from public;
-- 1. the database, made on every node by its ytserv: the extension and its config table in it, and
--    yt_setup('public.%') run there (ytctl --users-db <db> --create --tables public.% is the same order)
select public.yt_info('U+create:' || :'db' || ':public.%');
select format('do $w$ begin for i in 1..60 loop exit when exists (select 1 from pg_database where datname = %L); '
  'perform pg_sleep(1); end loop; end $w$', :'db') \gexec
-- 2. its role: no login, no rights on the instance; the instance's per-tenant limits (connections, timeouts,
--    temporary files, work memory) set on the role, the same for every tenant of a tier
select format('create role %I nologin', :'db') where not exists (select 1 from pg_roles where rolname = :'db') \gexec
select format('alter role %I nosuperuser nocreatedb nocreaterole noreplication nobypassrls connection limit 20', :'db') \gexec
select format('alter role %I set statement_timeout = %L', :'db', '2s') \gexec
select format('alter role %I set idle_in_transaction_session_timeout = %L', :'db', '30s') \gexec
select format('alter role %I set temp_file_limit = %L', :'db', '256MB') \gexec
select format('alter role %I set work_mem = %L', :'db', '4MB') \gexec
-- 3. the database its role's alone: PUBLIC may not connect; the proxy enters the role with SET only
select format('alter database %I owner to %I', :'db', :'db') \gexec
select format('revoke connect, temporary on database %I from public', :'db') \gexec
select format('grant connect on database %I to %I', :'db', :'db') \gexec
select format('grant %I to ytproxy with inherit false, set true', :'db') \gexec
select format('grant connect on database %I to ytproxy', :'db') \gexec
\endif

\if :is_tenant
revoke execute on function public.yt_info(text) from public;
-- the proxy enters a person's session with the extension's session lock
grant execute on function public.yt_session_enter(text, text) to ytproxy;
-- the Database-scope rows the gateway reads (through ytserv): who owns the database - a token's organization
-- must be it - and, when the developer has one, its own sign-in for its users ("<issuer> <JWKS>")
delete from public.yt_config where module = 'C' and name in ('tenant_org', 'tenant_issuer');
insert into public.yt_config (name, module, value) values ('tenant_org', 'C', :'org');
\if :{?iss}
insert into public.yt_config (name, module, value) values ('tenant_issuer', 'C', :'iss');
\endif
select public.yt_complete(true);
\endif

\if :is_table
-- a table of the tenant's set up to sync (its capture trigger and its A row), then routed to the cells:
-- a node of YT global has no zones, so every routed table crosses to the cells and back ('az=cells',
-- as `ytctl --encode-table-cfg` writes it)
select public.yt_setup(:'t', '', true, 'public.yt_config');
update public.yt_config set value = 'CgqiAQcKBWNlbGxz' where module = 'A' and name = :'t';
select public.yt_complete(true);
\endif
