import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Table access for many tables at once: admins only, whoever else has a
// table keeps it unless cleared, and a refused list changes nothing.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text, active boolean default true);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
insert into private.app_users(id, full_name, role) values
  (1, 'Ada', 'admin'), (2, 'Eda', 'team'), (3, 'Max', 'admin_team');
insert into private.app_users(id, username, role, active) values (4, 'zed', 'team', true), (5, 'off', 'team', false);
insert into private.account_roles values (1, 'Visa desk');
insert into public.departments values (1, 'Admissions', true), (2, 'Closed', false), (3, 'Old', false);
`);
await db.exec(readFileSync("supabase/migrations/20270108090000_grid_tables.sql", "utf8"));
await db.exec(readFileSync("supabase/migrations/20270109090000_grid_practice.sql", "utf8"));
const migration = readFileSync("supabase/migrations/20270120090000_grid_access_many.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const give = (w, ids, rules, clear = false) =>
  db.query("select public.grid_access_give($1, $2::bigint[], $3::jsonb, $4)", [w, ids, JSON.stringify(rules), clear]);
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });

const a = await call("grid_table_save", "t1", { name: "Clients" });
const b = await call("grid_table_save", "t1", { name: "Schools" });
const c = await call("grid_table_save", "t1", { name: "Old" });
await db.query("update private.grid_tables set archived_at = now() where id = $1", [c]);
await call("grid_access_set", "t1", a, [{ user: 2, level: 3 }, { department: 1, level: 1 }]);
const rules = async (id) => (await call("grid_access_all", "t1")).tables.find((t) => t.id === id).rules;
const level = (user, id) => scalar("select private.grid_level($1, $2)", [user, id]);

const all = await call("grid_access_all", "t1");
assert.deepEqual(all.tables.map((t) => t.name), ["Clients", "Schools"], "not archived ones");
assert.deepEqual(all.tables[1].rules, []);
assert.deepEqual(all.people.map((p) => p.name), ["Eda", "Max", "zed"], "not admins, nor closed accounts");
assert.deepEqual(all.departments.map((d) => d.name), ["Admissions"]);

// Nobody but an admin, not even someone managing the table.
for (const w of ["t2", "t3"]) {
  await fails(call("grid_access_all", w), "not_allowed");
  await fails(give(w, [a], [{ user: 4, level: 1 }]), "not_allowed");
}

// Everyone gets both, and whoever had one keeps it.
assert.equal(await level(4, b), 0);
await give("t1", [a, b, a], [{ everyone: true, level: 2 }]);
assert.deepEqual(await rules(a), [{ user: 2, level: 3 }, { department: 1, level: 1 }, { everyone: true, level: 2 }]);
assert.deepEqual(await rules(b), [{ everyone: true, level: 2 }]);
assert.equal(await level(4, b), 2);
assert.equal(await level(2, a), 3);
assert.equal(await level(5, a), 0, "a closed account has nothing");

// Given again: the new level, once.
await give("t1", [a, b], [{ everyone: true, level: 1 }]);
assert.deepEqual(await rules(b), [{ everyone: true, level: 1 }]);
assert.equal((await rules(a)).length, 3);

// Refused: nothing changes.
await fails(give("t1", [a, 999], [{ user: 4, level: 1 }]), "unknown_table");
await fails(give("t1", [], [{ user: 4, level: 1 }]), "unknown_table");
await fails(give("t1", [a, b], [{ user: 4, level: 9 }], true), "bad_access");
await fails(give("t1", [a, b], [{ user: 999, level: 1 }], true), "bad_access");
await fails(give("t1", [a], { user: 4 }), "bad_access");
assert.equal((await rules(a)).length, 3);

// Cleared: only admins.
await give("t1", [a], [], true);
assert.deepEqual(await rules(a), []);
assert.equal(await level(2, a), 0);
assert.equal(await level(1, a), 3);
assert.deepEqual(await rules(b), [{ everyone: true, level: 1 }]);

assert.equal(await scalar(`select count(*)::int from pg_proc p where proname in
  ('grid_access_all', 'grid_access_give')
  and prosecdef and has_function_privilege('anon', p.oid, 'execute')`), 2);
console.log("access to many tables SQL test passed");
