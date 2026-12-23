import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Practice copies of the app's tables: every column, choice and record
// comes over under the copy's own columns, sensitive ones stay sensitive,
// the table copied never changes, starting again keeps who has access, and
// only admins make or remove one (and never a real table).
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
insert into private.app_users(id, full_name, role) values
  (1, 'Ada', 'admin'), (2, 'Eve', 'team'), (3, 'Max', 'admin_team');
`);
await db.exec(readFileSync("supabase/migrations/20270108090000_grid_tables.sql", "utf8"));
const migration = readFileSync("supabase/migrations/20270109090000_grid_practice.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");

const t = await call("grid_table_save", "t1", { name: "Clients", group: "Office" });
const name = (await call("grid_read", "t1", t)).fields[0].id;
const status = await call("grid_field_save", "t1", t, { name: "Status", type: "choice", choices: [{ name: "Open", color: "blue" }, { name: "Done" }] });
const account = await call("grid_field_save", "t1", t, { name: "Account number", type: "text", sensitive: true });
const old = await call("grid_field_save", "t1", t, { name: "Old", type: "text" });
const [open, done] = (await call("grid_read", "t1", t)).fields.find((f) => f.id === status).options.choices.map((c) => c.id);
await call("grid_add", "t1", t, rec(1), { [name]: "Mary", [status]: open, [account]: "0123", [old]: "x" });
await call("grid_add", "t1", t, rec(2), {});
await call("grid_add", "t1", t, rec(3), { [name]: "Gone" });
await call("grid_delete", "t1", t, rec(3), true);
await call("grid_field_save", "t1", t, { id: old, deleted: true });
// As one that is still Airtable's.
await db.query("update private.grid_tables set source = 'airtable', airtable_id = 'tblA' where id = $1", [t]);
await db.query("update private.grid_fields set airtable_id = 'fld' || id where table_id = $1", [t]);
await call("grid_access_set", "t1", t, [{ user: 2, level: 3 }]);
const before = await call("grid_read", "t1", t);

for (const who of ["t2", "t3"]) await fails(call("grid_practice_make", who, t), "not_allowed");
await fails(call("grid_practice_make", "t1", 999), "unknown_table");
const p = await call("grid_practice_make", "t1", t);
const read = async () => {
  const r = await call("grid_read", "t1", p);
  return { ...r, id: Object.fromEntries(r.fields.map((f) => [f.name, f.id])) };
};
let copy = await read();
assert.equal(copy.source, "app");
assert.deepEqual(copy.fields.map((f) => [f.name, f.type, f.sensitive]),
  [["Name", "text", false], ["Status", "choice", false], ["Account number", "text", true]]);
assert.deepEqual(copy.rows.map((r) => [r.rec, r.cells]), [
  [rec(1), { [copy.id.Name]: "Mary", [copy.id.Status]: open, [copy.id["Account number"]]: "0123" }],
  [rec(2), {}],
]);
const listed = (await call("grid_list", "t1")).find((x) => x.id === p);
assert.deepEqual([listed.name, listed.group, listed.practice_of], ["Practice: Clients", "Office", t]);
assert.deepEqual((await call("grid_list", "t2")).map((x) => x.id), [t], "its access isn't passed on");
await fails(call("grid_practice_make", "t1", p), "unknown_table");

// ---- Changed freely, and the table itself stays as it was
await call("grid_save", "t1", p, rec(1), { [copy.id.Status]: { from: open, to: done } });
await call("grid_add", "t1", p, rec(9), { [copy.id.Name]: "New" });
await call("grid_delete", "t1", p, rec(2), true);
await fails(call("grid_save", "t1", t, rec(1), { [status]: { from: open, to: done } }), "table_read_only");
assert.deepEqual(await call("grid_read", "t1", t), before);

// ---- Started again: the same table, as copied, for the same people
await call("grid_access_set", "t1", p, [{ user: 2, level: 2 }]);
const stale = copy;
assert.equal(await call("grid_practice_make", "t1", t), p);
copy = await read();
assert.deepEqual(copy.rows.map((r) => [r.rec, Object.values(r.cells).sort()]),
  [[rec(1), ["0123", "Mary", open].sort()], [rec(2), []]]);
assert.equal((await call("grid_read", "t1", p, stale.version, stale.stamp)).full, true, "read afresh");
assert.deepEqual(await call("grid_record_history", "t1", p, rec(1)), []);
assert.equal((await call("grid_read", "t2", p)).fields.length, 2, "not the sensitive one");
await call("grid_save", "t2", p, rec(1), { [copy.id.Name]: { from: "Mary", to: "Maria" } });

// ---- Removed: only a practice copy
await fails(call("grid_practice_remove", "t2", p), "not_allowed");
await fails(call("grid_practice_remove", "t1", t), "unknown_table");
await call("grid_practice_remove", "t1", p);
assert.deepEqual((await call("grid_list", "t1")).map((x) => x.id), [t]);
assert.equal(await scalar("select count(*)::int from private.grid_rows where table_id = $1", [p]), 0);
assert.deepEqual(await call("grid_read", "t1", t), before);
assert.equal(await scalar(`select count(*)::int from pg_proc p where proname like 'grid%'
  and not (prosecdef and coalesce(proconfig::text, '') like '%search_path=%')`), 0);
console.log("practice copies SQL test passed");
