import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The order of a copied table's records, from its first grid view in
// Airtable (a stand-in: private.fake). A view that leaves records out
// deletes nothing, a view that can't be read keeps the order there is, and
// an order that didn't change sends nothing.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create function extensions.urlencode(p text) returns text language sql as $$ select replace(p, '/', '%2F') $$;
create table private.airtable_config(id int primary key, base_id text);
insert into private.airtable_config values (1, 'appX');
create table private.airtable_usage(month date primary key, calls int);
create function private.airtable_calls_this_month() returns int language sql as $$ select 0 $$;
create function private.airtable_budget() returns jsonb language sql as $$ select '{"stop_changes": 1000}'::jsonb $$;
create table private.fake(path text primary key, status int default 200, body jsonb);
create table private.asked(n serial, path text);
create function private.airtable_get(p_path text) returns jsonb language plpgsql as $$
begin
  insert into private.asked(path) values (p_path);
  if exists (select 1 from private.fake where path = p_path and status = 0) then
    raise exception 'timed out';
  end if;
  return coalesce((select jsonb_build_object('status', status, 'body', body)
                     from private.fake where path = p_path), '{"status": 404}');
end $$;
insert into private.app_users(id, full_name, role) values (1, 'Ada', 'admin');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
await db.exec(sql("20270108090000_grid_tables"));
await db.exec(sql("20270108100000_grid_import"));
await db.exec(sql("20270112090000_grid_row_order"));
await db.exec(sql("20270112090000_grid_row_order"));

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0])[0];
const fake = (path, body, status = 200) => db.query(
  "insert into private.fake values ($1, $2, $3) on conflict (path) do update set status = $2, body = $3",
  [path, status, JSON.stringify(body)]);
const rec = (n) => "rec" + String(n).padStart(14, "0");
const rows = (...ns) => ns.map((n) => ({ id: rec(n), createdTime: "2026-05-01T08:00:00.000Z", fields: { fName: "N" + n } }));
const meta = (views) => ({ tables: [
  { id: "tblP", name: "PASSWORD MANAGER", fields: [{ id: "fPw", name: "Password", type: "singleLineText" }],
    views: [{ id: "viwP", name: "Grid view", type: "grid" }] },
  { id: "tblA", name: "Clients", fields: [{ id: "fName", name: "Name", type: "singleLineText" }], views },
] });
const grid = [{ id: "viwC", name: "Calendar", type: "calendar" }, { id: "viwG", name: "Grid view", type: "grid" },
  { id: "viw2", name: "Grid 2", type: "grid" }];
await fake("meta/bases/appX/tables", meta(grid));
assert.equal(await scalar("select private.grid_import_schema($1)", [["tblA", "tblP"]]), 1);
const a = await scalar("select id from private.grid_tables where airtable_id = 'tblA'");
assert.equal(await scalar("select airtable_view from private.grid_tables where id = $1", [a]), "viwG");

const all = "appX/tblA?pageSize=100&returnFieldsByFieldId=true";
const view = "appX/tblA?pageSize=100&view=viwG&fields%5B%5D=fName";
const run = () => scalar("select private.grid_import($1)", [a]);
const order = async () => (await db.query(
  "select rec from private.grid_rows where table_id = $1 and deleted_at is null order by position, id", [a]))
  .rows.map((r) => Number(r.rec.slice(3)));
const version = () => scalar("select version from private.grid_versions where table_id = $1", [a]);

// Over two pages; 4 is left out by the view's filter, and stays.
await fake(all, { records: rows(1, 2, 3, 4, 5) });
await fake(view, { records: rows(5, 3), offset: "itr/2" });
await fake(view + "&offset=itr%2F2", { records: rows(1, 2) });
assert.deepEqual(await run(), { added: 5, changed: 0, deleted: 0, records: 5, differences: 0 });
assert.deepEqual(await order(), [5, 3, 1, 2, 4]);
const v = await version();
assert.equal((await run()).changed, 0);
assert.equal(await version(), v, "the same order: nothing to send");

// Moved in Airtable: only the order changes, with no history.
await fake(view, { records: rows(2, 5, 3, 1, 2, 77) });
assert.deepEqual(await run(), { added: 0, changed: 0, deleted: 0, records: 5, differences: 0 });
assert.deepEqual(await order(), [2, 5, 3, 1, 4], "one twice, and one that isn't there");
assert.ok(await version() > v);
assert.equal(await scalar("select count(*)::int from private.grid_history"), 0);

// The view can't be read (refused, or no answer): as it was, new ones last.
await fake(all, { records: rows(6, 1, 2, 3, 4, 5) });
for (const status of [404, 429, 0]) {
  await fake(view, {}, status);
  assert.equal((await run()).error, undefined);
  assert.deepEqual(await order(), [2, 5, 3, 1, 4, 6]);
}

// Another view first; none at all: Airtable's own order.
await fake("meta/bases/appX/tables", meta([grid[2], grid[1]]));
await db.exec("select private.grid_import_schema()");
assert.equal(await scalar("select airtable_view from private.grid_tables where id = $1", [a]), "viw2");
await fake("meta/bases/appX/tables", meta([grid[0]]));
await db.exec("select private.grid_import_schema()");
await run();
assert.deepEqual(await order(), [6, 1, 2, 3, 4, 5]);

assert.equal(await scalar("select count(*)::int from private.asked where path like '%tblP%'"), 0, "never the passwords");
assert.equal(await scalar(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname like 'grid%' and has_function_privilege('anon', p.oid, 'execute')`), 0);
console.log("tables row order SQL test passed");
