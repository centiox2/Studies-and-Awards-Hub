// The office's whole database, made from nothing in memory: schema.sql, then
// every migration after it, in order. What Supabase brings itself (its
// roles, cron, the vault, calls to the internet) is stood in for. So a test
// can ask something of every function there is, and a move to another server
// is known to work.
import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { pg_trgm } from "npm:@electric-sql/pglite@0.5.16/contrib/pg_trgm";
import { fuzzystrmatch } from "npm:@electric-sql/pglite@0.5.16/contrib/fuzzystrmatch";
import { unaccent } from "npm:@electric-sql/pglite@0.5.16/contrib/unaccent";
import { readdirSync, readFileSync } from "node:fs";

const folder = "supabase/migrations/";

const standIns = `
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema extensions;
create extension pgcrypto with schema extensions;
grant usage on schema extensions, public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
create function public.rls_auto_enable() returns event_trigger language plpgsql as $$begin end$$;
create publication supabase_realtime;
create schema vault;
create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique,
  description text not null default '', secret text, decrypted_secret text);
create view vault.decrypted_secrets as select * from vault.secrets;
create function vault.create_secret(text, text default null, text default '') returns uuid language sql as
  $$insert into vault.secrets(secret, decrypted_secret, name, description) values ('', $1, $2, $3) returning id$$;
create function vault.update_secret(uuid, text default null, text default null, text default null) returns void language sql as
  $$update vault.secrets set decrypted_secret = coalesce($2, decrypted_secret) where id = $1$$;
create schema cron;
create table cron.job(jobid bigint generated always as identity primary key, jobname text unique,
  schedule text, command text, active boolean default true);
create table cron.job_run_details(jobid bigint, runid bigint, status text, return_message text,
  start_time timestamptz, end_time timestamptz);
create function cron.schedule(text, text, text) returns bigint language sql as
  $$insert into cron.job(jobname, schedule, command) values ($1, $2, $3)
    on conflict (jobname) do update set schedule = $2, command = $3 returning jobid$$;
create function cron.unschedule(text) returns boolean language sql as
  $$delete from cron.job where jobname = $1 returning true$$;
create function cron.unschedule(bigint) returns boolean language sql as
  $$delete from cron.job where jobid = $1 returning true$$;
create function cron.alter_job(job_id bigint, schedule text default null, command text default null,
  database text default null, username text default null, active boolean default null) returns void language sql as
  $$update cron.job j set schedule = coalesce($2, j.schedule), command = coalesce($3, j.command) where jobid = $1$$;
create schema net;
create table net._http_response(id bigint, status_code int, content text, error_msg text, timed_out boolean, created timestamptz default now());
create table net.asked(url text, body jsonb, headers jsonb);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}',
  timeout_milliseconds int default 5000) returns bigint language sql as
  $$insert into net.asked values (url, body, headers) returning 1::bigint$$;
create type extensions.http_header as (field text, value text);
create type extensions.http_request as (method text, uri text, headers extensions.http_header[], content_type text, content text);
create type extensions.http_response as (status int, content_type text, headers extensions.http_header[], content text);
create function extensions.http_header(text, text) returns extensions.http_header language sql as $$select row($1, $2)::extensions.http_header$$;
create function extensions.http(extensions.http_request) returns extensions.http_response language sql as
  $$select row(503, 'text/plain', null, '')::extensions.http_response$$;
create function extensions.http_set_curlopt(text, text) returns boolean language sql as $$select true$$;
create function extensions.http_get(text) returns extensions.http_response language sql as
  $$select row(503, 'text/plain', null, '')::extensions.http_response$$;
create function extensions.urlencode(text) returns text language sql as $$select $1$$;
`;

export async function wholeDatabase({ upTo } = {}) {
  const db = new PGlite({ extensions: { pgcrypto, pg_trgm, fuzzystrmatch, unaccent } });
  await db.exec(standIns);
  const run = async (name, sql) => {
    try {
      await db.exec(
        // (A checkout on Windows may have other line ends.)
        sql.replaceAll("\r\n", "\n").replace(/create extension if not exists "?(http|pg_cron|pg_net)"?[^;]*;/gi, ""),
      );
    } catch (e) {
      throw new Error(`${name}: ${e.message}${e.where ? `\n${e.where}` : ""}`);
    }
  };
  const schema = readFileSync(`${folder}../schema.sql`, "utf8");
  await run("schema.sql", schema);
  // schema.sql says itself which it holds.
  const last = Number(/Holds every migration up to (\d{14})/.exec(schema)?.[1] ?? 20261125064349);
  for (const file of readdirSync(folder).sort()) {
    const at = Number(file.slice(0, 14));
    if (at <= last || (upTo && at > upTo)) continue;
    await run(file, readFileSync(`${folder}${file}`, "utf8"));
  }
  return db;
}
