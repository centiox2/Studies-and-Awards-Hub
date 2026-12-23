import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Managing the app's tables: the first column always stays, names aren't
// used twice, a choice added meanwhile isn't lost, columns keep an order
// and come back with their cells, and only admins see and set who has a
// table.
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
  (1, 'Ada', 'admin'), (2, 'Eve', 'team'), (3, 'Max', 'admin_team');
insert into private.app_users(id, username, role, active) values (4, 'zed', 'team', true), (5, 'off', 'team', false);
insert into private.account_roles values (1, 'Visa desk');
insert into public.departments values (1, 'Admissions', true), (2, 'Closed', false), (3, 'Old', false);
`);
await db.exec(readFileSync("supabase/migrations/20270108090000_grid_tables.sql", "utf8"));
const migration = readFileSync("supabase/migrations/20270110090000_grid_manage.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");


const t = await call("grid_table_save", "t1", { name: "Clients" });
await call("grid_access_set", "t1", t, [{ user: 2, level: 2 }, { user: 3, level: 3 }, { department: 2, level: 1 }]);
const field = (p, w = "t3") => call("grid_field_save", w, t, p);
const fields = async (w = "t3") => (await call("grid_read", w, t)).fields;
const name = (await fields())[0].id;
const status = await field({ name: "Status", type: "choice", choices: [{ name: "Open", color: "blueLight2" }, { name: "Done" }] });
const fees = await field({ name: "Fees", type: "money", currency: "KSh", precision: 0 });
const note = await field({ name: "Note", type: "text" });

// ---- Columns
await fails(field({ name: "Mine", type: "text" }, "t2"), "not_allowed");
await fails(field({ name: " status ", type: "text" }), "name_taken");
await fails(field({ id: note, name: "FEES" }), "name_taken");
await field({ id: note, name: "note" }); // Its own name, written another way.
await field({ id: note, name: "Note" });
await fails(field({ id: name, deleted: true }), "first_column");
await fails(field({ id: name, sensitive: true }), "first_column");
await field({ id: name, name: "Client", sensitive: false, deleted: false });
for (const precision of [9, -1, 1.5, "2", null]) await fails(field({ id: fees, precision }), "bad_value");
await field({ id: fees, precision: 2, currency: "USD" });
assert.deepEqual((await fields()).find((f) => f.id === fees).options, { currency: "USD", precision: 2 });

// ---- Choices: one added by someone else meanwhile stays
const choices = async () => (await fields()).find((f) => f.id === status).options.choices;
const [open, done] = await choices();
await field({ id: status, choices: [open, done, { name: "Paused" }], seen: [open.id, done.id] });
await field({ id: status, choices: [{ ...open, name: "Active" }], seen: [open.id, done.id] });
assert.deepEqual((await choices()).map((c) => [c.name, !!c.gone]), [["Active", false], ["Done", true], ["Paused", false]]);
// A gone one stays gone, and comes back when it's named again.
const all = await choices();
await field({ id: status, choices: [all[0], all[2]], seen: all.map((c) => c.id) });
assert.deepEqual((await choices()).map((c) => [c.name, !!c.gone]), [["Active", false], ["Paused", false], ["Done", true]]);
await field({ id: status, choices: all.map(({ id, name, color }) => ({ id, name, color })), seen: all.map((c) => c.id) });
assert.deepEqual((await choices()).map((c) => [c.id, !!c.gone]), all.map((c) => [c.id, false]));

// ---- Order
const order = (ids, w = "t3") => call("grid_fields_order", w, t, ids);
const stamp = (await call("grid_read", "t2", t)).stamp;
await order([note, status]);
assert.deepEqual((await fields()).map((f) => f.id), [name, note, status, fees], "the first stays, those not named come last");
assert.notEqual((await call("grid_read", "t2", t)).stamp, stamp, "others read the columns again");
await order([fees, name, fees, 999, "x", status, note]);
assert.deepEqual((await fields()).map((f) => f.id), [name, fees, status, note]);
const last = await field({ name: "Last", type: "checkbox" });
assert.equal((await fields()).at(-1).id, last);
await fails(order([note], "t2"), "not_allowed");
await fails(order({}), "bad_value");

// ---- Taken away, and put back with its cells
await call("grid_add", "t2", t, rec(1), { [name]: "Mary", [note]: "Call" });
await call("grid_add", "t2", t, rec(2), { [name]: "Ken" });
await field({ id: note, deleted: true });
const gone = await call("grid_fields_deleted", "t3", t);
assert.deepEqual(gone.map((f) => [f.id, f.name, f.type, f.records]), [[note, "Note", "text", 1]]);
await fails(call("grid_fields_deleted", "t2", t), "not_allowed");
await field({ id: note, deleted: false });
assert.deepEqual(await call("grid_fields_deleted", "t3", t), []);
assert.equal((await call("grid_read", "t2", t)).rows[0].cells[note], "Call");

// ---- Access
const access = await call("grid_access_read", "t1", t);
assert.deepEqual(access.rules, [{ user: 2, level: 2 }, { user: 3, level: 3 }, { department: 2, level: 1 }]);
assert.deepEqual(access.people.map((p) => p.name), ["Eve", "Max", "zed"], "not admins, nor closed accounts");
assert.deepEqual(access.roles, [{ id: 1, name: "Visa desk" }]);
assert.deepEqual(access.departments.map((d) => d.name), ["Admissions", "Closed"], "a closed one only while it has the table");
for (const w of ["t2", "t3"]) await fails(call("grid_access_read", w, t), "not_allowed");
await fails(call("grid_access_read", "t1", 999), "unknown_table");

// ---- While Airtable is in charge: only who sees a column
await db.query("update private.grid_tables set source = 'airtable' where id = $1", [t]);
await fails(order([fees, note]), "table_read_only");
await fails(field({ id: note, deleted: true }), "table_read_only");
await field({ id: note, sensitive: true });
assert.ok(!(await fields("t2")).some((f) => f.id === note));
await fails(field({ id: name, sensitive: true }), "first_column");

assert.equal(await scalar(`select count(*)::int from pg_proc p where proname in
  ('grid_field_save', 'grid_fields_order', 'grid_fields_deleted', 'grid_access_read')
  and prosecdef and has_function_privilege('anon', p.oid, 'execute')`), 4);
console.log("managing tables SQL test passed");
