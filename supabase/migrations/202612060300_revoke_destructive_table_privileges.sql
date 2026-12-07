-- Remove TRUNCATE, REFERENCES and TRIGGER from the client roles.
--
-- Signed-in users held TRUNCATE on 15 public tables (mother, encounter,
-- appointments, patients, ...). TRUNCATE ignores row level security, so any
-- signed-in account could empty those tables through the API. The app never
-- uses these privileges; it reads and writes through SELECT/INSERT/UPDATE/
-- DELETE under RLS and through RPCs.
--
-- Revoked on every table and view in public (a superset of the 15), and from
-- the default privileges for tables the postgres role creates later.

begin;

do $$
declare
  rel record;
begin
  for rel in
    select c.relname
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'f')
  loop
    execute format('revoke truncate, references, trigger on table public.%I from anon, authenticated', rel.relname);
  end loop;
end;
$$;

alter default privileges for role postgres in schema public
  revoke truncate, references, trigger on tables from anon, authenticated;

commit;
