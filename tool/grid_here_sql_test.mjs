import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Who has a table open: only people who may open it are told, a column only
// managers see is never named to others, and whoever isn't heard from goes.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private;
create table private.app_users(id bigint primary key, full_name text, active boolean default true);
create table private.grid_tables(id bigint primary key);
create table private.grid_fields(id bigint primary key, table_id bigint, sensitive boolean default false);
create table private.grid_versions(table_id bigint primary key, version bigint);
create table private.levels(user_id bigint, table_id bigint, level int);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.grid_level(p_user bigint, p_table bigint) returns int language sql as
  $$ select coalesce((select level from private.levels where user_id = p_user and table_id = p_table), 0) $$;
create function private.grid_require(p_user bigint, p_table bigint, p_min int) returns int language plpgsql as $$
begin
  if private.grid_level(p_user, p_table) < p_min then raise exception 'unknown_table'; end if;
  return private.grid_level(p_user, p_table);
end $$;
insert into private.app_users values (1, 'Ellis', true), (2, 'Devon', true), (3, 'Tori', true), (4, 'Jem', false);
insert into private.grid_tables values (1), (2);
insert into private.grid_fields values (11, 1, false), (12, 1, true), (21, 2, false);
insert into private.grid_versions values (1, 7);
insert into private.levels values (1,1,3), (2,1,2), (3,1,1), (4,1,3), (1,2,3), (2,2,2);
`);
const sql = readFileSync("supabase/migrations/20270125110000_grid_here.sql", "utf8");
for (let i = 0; i < 2; i++) await db.exec(sql);
const here = async (who, table, { rec = null, field = null, editing = false, leave = false } = {}) =>
  (await db.query("select public.grid_here($1, $2, $3, $4, $5, $6) as x", [who, table, rec, field, editing, leave])).rows[0].x;
const rec = "rec00000000000001";

assert.deepEqual(await here("t1", 1), { version: 7, people: [], tables: [] });
await here("t2", 1, { rec, field: 11, editing: true });
assert.deepEqual((await here("t1", 1)).people,
  [{ id: 2, name: "Devon", rec, field: 11, editing: true, lately: true }]);
// Stopped: they changed something lately all the same.
await here("t2", 1, { rec, field: 11 });
assert.deepEqual((await here("t1", 1)).people,
  [{ id: 2, name: "Devon", rec, field: 11, editing: false, lately: true }]);
// A column only managers see isn't named to the others.
await here("t1", 1, { rec, field: 12, editing: true });
assert.deepEqual((await here("t2", 1)).people,
  [{ id: 1, name: "Ellis", rec, field: null, editing: true, lately: true }]);
// Someone who may only look is there, and changes nothing.
await here("t3", 1, { rec, field: 11, editing: true });
assert.deepEqual((await here("t1", 1)).people.find((p) => p.id === 3),
  { id: 3, name: "Tori", rec, field: 11, editing: false, lately: false });
// A record's id of another shape and another table's column aren't kept.
await here("t2", 1, { rec: "<b>", field: 21 });
const two = (await here("t1", 1)).people.find((p) => p.id === 2);
assert.deepEqual([two.rec, two.field], [null, null]);
// Someone who left the office isn't shown.
await here("t4", 1, { editing: true });
assert.ok(!(await here("t1", 1)).people.some((p) => p.id === 4));

// Another table: who changes something there, for those who may open it.
await here("t2", 2, { editing: true });
assert.deepEqual((await here("t1", 1)).tables, [{ table: 2, id: 2, name: "Devon" }]);
assert.deepEqual((await here("t3", 1)).tables, []);
await assert.rejects(here("t3", 2), /unknown_table/);
await here("t2", 2, { leave: true });
assert.deepEqual((await here("t1", 1)).tables, []);

// Not heard from for a while.
await db.exec("update private.grid_here set at = now() - interval '31 seconds' where user_id = 2");
assert.ok(!(await here("t1", 1)).people.some((p) => p.id === 2));
await db.exec("update private.grid_here set edited_at = now() - interval '2 minutes'");
await here("t2", 1);
assert.equal((await here("t1", 1)).people.find((p) => p.id === 2).lately, false);
assert.equal((await db.query("select count(*)::int n from private.grid_here where table_id = 1")).rows[0].n, 4);

assert.equal((await db.query("select has_table_privilege('anon', 'private.grid_here', 'select') x")).rows[0].x, false);
assert.equal((await db.query("select has_function_privilege('anon', 'public.grid_here(text,bigint,text,bigint,boolean,boolean)', 'execute') x")).rows[0].x, true);
console.log("grid_here: all passed");
