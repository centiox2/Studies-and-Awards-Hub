import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Tables in the app, on their own (the accounts, token check and activity
// log are stand-ins). Checks who sees and changes which table, that
// sensitive columns never reach those who don't manage it, what each kind
// of column takes, that a cell changed meanwhile isn't overwritten, adding
// twice, deleting and putting back, history, reading only what's newer,
// that Airtable's tables can't be changed here, and views.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(
  id bigint primary key, username text, full_name text, role text default 'team',
  active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare uid bigint;
begin
  select id into uid from private.app_users
   where id = substr(p_token, 2)::bigint and active;
  if uid is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return uid;
end $$;
create table private.audit_seen(table_name text, op text);
create function private.audit_row() returns trigger language plpgsql as $$
begin insert into private.audit_seen values (tg_table_name, tg_op); return null; end $$;
insert into private.account_roles values (1, 'Visa desk');
insert into public.departments values (1, 'Admissions'), (2, 'Finance');
insert into private.app_users(id, username, full_name, role, active, role_id, department_id) values
  (1, 'ada', 'Ada Admin', 'admin', true, null, null),
  (2, 'eda', 'Eda Editor', 'team', true, null, 1),
  (3, 'vic', 'Vic Viewer', 'team', true, 1, null),
  (4, 'max', 'Max Manager', 'admin_team', true, null, 2),
  (5, 'dee', 'Dee Director', 'director', true, null, null),
  (6, 'ned', 'Ned Nothing', 'team', true, null, null),
  (7, 'off', 'Off Person', 'admin', false, null, null);
`);
const migration = readFileSync("supabase/migrations/20270108090000_grid_tables.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = (promise, code) =>
  assert.rejects(promise, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const rec = (n) => "rec" + String(n).padStart(14, "0");

// ---- Tables and access
await fails(call("grid_table_save", "t2", { name: "Mine" }), "not_allowed");
await fails(call("grid_table_save", "t1", { name: "  " }), "bad_name");
const t = await call("grid_table_save", "t1", { name: "Welfare", group: "Money" });
const other = await call("grid_table_save", "t1", { name: "Institutions" });
assert.deepEqual((await call("grid_list", "t1")).map((x) => x.name), ["Welfare", "Institutions"]);
for (const who of ["t2", "t3", "t4", "t5", "t6"]) {
  assert.deepEqual(await call("grid_list", who), [], "nobody sees one until given it");
  await fails(call("grid_read", who, t), "unknown_table");
}
await fails(call("grid_list", "t7"), "not_signed_in");
const rules = [
  { department: 1, level: 2 }, { role: 1, level: 1 },
  { user: 4, level: 3 }, { user: 5, level: 3 },
];
await fails(call("grid_access_set", "t4", t, rules), "not_allowed");
await call("grid_access_set", "t1", t, rules);
assert.deepEqual(await call("grid_access_list", "t1", t), rules);
await fails(call("grid_access_set", "t4", t, [{ everyone: true, level: 3 }]), "not_allowed");
await fails(call("grid_access_set", "t1", t, [{ user: 2, role: 1, level: 1 }]), "bad_access");
await fails(call("grid_access_set", "t1", t, [{ user: 2, level: 9 }]), "bad_access");
assert.equal((await call("grid_access_list", "t1", t)).length, 4, "a refused list changes nothing");
const level = async (who) => (await call("grid_list", who)).find((x) => x.id === t)?.level;
assert.deepEqual([await level("t1"), await level("t2"), await level("t3"), await level("t4"), await level("t5"), await level("t6")],
  [3, 2, 1, 3, 1, undefined], "a director only sees");
await fails(call("grid_access_list", "t2", t), "not_allowed");
await fails(call("grid_read", "t2", other), "unknown_table");

// ---- Columns
await fails(call("grid_field_save", "t2", t, { name: "X" }), "not_allowed");
const field = (p) => call("grid_field_save", "t1", t, p);
const name = (await call("grid_read", "t1", t)).fields[0].id;
const status = await field({ name: "Status", type: "choice", choices: [{ name: "Open", color: "blue" }, { name: "Done" }] });
const tags = await field({ name: "Tags", type: "choices", choices: [{ name: "A" }, { name: "B" }] });
const paid = await field({ name: "Paid", type: "money", currency: "KES" });
const day = await field({ name: "Day", type: "date" });
const at = await field({ name: "At", type: "datetime" });
const tick = await field({ name: "Tick", type: "checkbox" });
const who = await field({ name: "Who", type: "people" });
const link = await field({ name: "School", type: "links", table: other });
const files = await field({ name: "Files", type: "files" });
const account = await field({ name: "Account number", type: "text", sensitive: true });
await fails(field({ name: "Z", type: "formula" }), "bad_type");
await fails(field({ id: status, type: "text" }), "type_fixed");
await fails(call("grid_field_save", "t1", other, { id: status, name: "Stolen" }), "unknown_column");
let read = await call("grid_read", "t1", t);
const choices = read.fields.find((f) => f.id === status).options.choices;
const [open, done] = choices.map((c) => c.id);
const tagIds = read.fields.find((f) => f.id === tags).options.choices.map((c) => c.id);

// ---- Adding, and what each kind of column takes
await call("grid_add", "t1", other, rec(900), {});
const add = (n, cells, w = "t2") => call("grid_add", w, t, rec(n), cells);
const first = await add(1, {
  [name]: "Mary", [status]: open, [tags]: [tagIds[1], tagIds[0], tagIds[1]], [paid]: 1500.5,
  [day]: "2026-12-22", [at]: "2026-12-22T10:00:00+03:00", [tick]: true, [who]: [2], [link]: [rec(900)],
});
assert.deepEqual(first.cells, {
  [name]: "Mary", [status]: open, [tags]: [tagIds[1], tagIds[0]], [paid]: 1500.5,
  [day]: "2026-12-22", [at]: "2026-12-22T07:00:00Z", [tick]: true, [who]: [2], [link]: [rec(900)],
});
for (const [cells, code] of [
  [{ [name]: 5 }, "bad_value"], [{ [name]: "x".repeat(10001) }, "too_long"],
  [{ [status]: "selNope" }, "unknown_choice"], [{ [tags]: ["selNope"] }, "unknown_choice"],
  [{ [tags]: "A" }, "bad_value"], [{ [paid]: "12" }, "bad_value"],
  [{ [day]: "2026-02-30" }, "bad_value"], [{ [day]: "22/12/2026" }, "bad_value"],
  [{ [at]: "2026-12-22T10:00:00" }, "bad_value"], [{ [tick]: "yes" }, "bad_value"],
  [{ [who]: [99] }, "unknown_person"], [{ [link]: [rec(1)] }, "unknown_record"],
  [{ [files]: [] }, "read_only"], [{ 99999: "x" }, "unknown_column"],
  [{ [account]: "123" }, "unknown_column"],
]) await fails(add(50, cells), code);
await fails(call("grid_add", "t2", t, "rec1", {}), "bad_value");
await fails(add(2, {}, "t3"), "not_allowed");
await fails(add(2, {}, "t5"), "not_allowed");
await fails(add(2, {}, "t6"), "unknown_table");
// Sent twice: added once. Someone else's id is refused.
assert.equal((await add(1, { [name]: "Mary" })).cells[status], open);
await fails(add(1, {}, "t4"), "record_exists");
assert.equal((await call("grid_list", "t2"))[0].records, 1);
// Nothing written: an unticked box and spaces are empty cells.
assert.deepEqual((await add(2, { [tick]: false, [name]: "  ", [paid]: null })).cells, {});

// ---- Changing: a cell changed meanwhile is left alone
const save = (w, n, changes) => call("grid_save", w, t, rec(n), changes);
let out = await save("t2", 1, { [name]: { from: "Mary", to: "Mary W" }, [status]: { from: open, to: done } });
assert.deepEqual(out.conflicts, {});
assert.equal(out.row.cells[name], "Mary W");
out = await save("t4", 1, { [name]: { from: "Mary", to: "Maria" }, [paid]: { from: 1500.5, to: 2000 } });
assert.deepEqual(out.conflicts, { [name]: "Mary W" }, "kept, and told");
assert.equal(out.row.cells[name], "Mary W");
assert.equal(out.row.cells[paid], 2000, "the other cell is saved");
// The same value from two people is no conflict; nor is a box unticked.
assert.deepEqual((await save("t4", 1, { [name]: { from: "Mary", to: "Mary W" } })).conflicts, {});
assert.deepEqual((await save("t2", 2, { [tick]: { from: false, to: true } })).conflicts, {});
assert.deepEqual((await save("t2", 1, { [day]: { from: "2026-12-22", to: null } })).conflicts, {});
await fails(save("t3", 1, { [name]: { from: "Mary W", to: "x" } }), "not_allowed");
await fails(save("t2", 1, { [account]: { from: null, to: "1" } }), "unknown_column");
await fails(save("t2", 77, {}), "unknown_record");
// One bad cell: none are saved.
await fails(save("t2", 1, { [name]: { from: "Mary W", to: "Half" }, [paid]: { from: 2000, to: "x" } }), "bad_value");
assert.equal(await scalar("select cells->>$1 from private.grid_rows where rec = $2 and table_id = $3", [String(name), rec(1), t]), "Mary W");

// ---- Sensitive columns
await save("t4", 1, { [account]: { from: null, to: "0123456789" } });
for (const w of ["t2", "t3", "t5"]) {
  read = await call("grid_read", w, t);
  assert.ok(!read.fields.some((f) => f.id === account));
  assert.ok(!JSON.stringify([read, await call("grid_record_history", w, t, rec(1))]).includes("0123456789"));
}
assert.ok(!JSON.stringify(await save("t2", 1, {})).includes("0123456789"));
assert.equal((await call("grid_read", "t4", t)).rows[0].cells[account], "0123456789");
const seen = await call("grid_record_history", "t2", t, rec(1));
const all = await call("grid_record_history", "t4", t, rec(1));
assert.equal(all.length, seen.length + 1, "a change only to it isn't mentioned");
assert.deepEqual([all.at(-1).action, all.at(-1).who], ["added", "Eda Editor"]);
assert.deepEqual([all.at(-2).before[name], all.at(-2).after[name]], ["Mary", "Mary W"]);
assert.deepEqual(Object.keys(all.at(-2).after).map(Number).sort((a, b) => a - b), [name, status], "only what changed");

// ---- Reading only what's newer
read = await call("grid_read", "t2", t);
assert.equal(read.full, true);
let next = await call("grid_read", "t2", t, read.version, read.stamp);
assert.deepEqual([next.full, next.rows, next.gone], [false, [], []]);
await add(3, { [name]: "New" });
await call("grid_delete", "t2", t, rec(2), true);
next = await call("grid_read", "t2", t, read.version, read.stamp);
assert.deepEqual([next.rows.map((r) => r.rec), next.gone], [[rec(3)], [rec(2)]]);
await fails(save("t2", 2, { [name]: { from: null, to: "x" } }), "unknown_record");
assert.deepEqual((await call("grid_deleted", "t2", t)).map((r) => r.rec), [rec(2)]);
await fails(call("grid_deleted", "t3", t), "not_allowed");
await call("grid_delete", "t2", t, rec(2), false);
assert.equal((await call("grid_read", "t2", t)).rows.length, 3);
assert.equal((await call("grid_record_history", "t2", t, rec(2)))[0].action, "restored");
// A column changed, or other access: everything again.
await field({ id: day, name: "Date" });
assert.equal((await call("grid_read", "t2", t, next.version, next.stamp)).full, true);
read = await call("grid_read", "t2", t);
await call("grid_access_set", "t1", t, [...rules, { user: 2, level: 3 }]);
next = await call("grid_read", "t2", t, read.version, read.stamp);
assert.deepEqual([next.full, next.level], [true, 3]);
await call("grid_access_set", "t1", t, rules);
// A newer version than the server's (put back from a backup): all of it.
assert.equal((await call("grid_read", "t2", t, 999999, read.stamp)).full, true);

// ---- Choices renamed and left out, columns taken away and put back
await field({ id: status, choices: [{ id: open, name: "Active" }] });
let f = (await call("grid_read", "t1", t)).fields.find((x) => x.id === status);
assert.deepEqual(f.options.choices.map((c) => [c.id, c.name, !!c.gone]), [[open, "Active", false], [done, "Done", true]]);
await fails(field({ id: status, choices: [{ id: open, name: "A" }, { id: open, name: "B" }] }), "bad_choices");
await field({ id: paid, deleted: true });
assert.equal((await call("grid_read", "t1", t)).rows[0].cells[paid], undefined);
await fails(save("t1", 1, { [paid]: { from: 2000, to: 1 } }), "unknown_column");
await field({ id: paid, deleted: false });
assert.equal((await call("grid_read", "t1", t)).rows[0].cells[paid], 2000, "nothing was lost");

// ---- While Airtable is in charge
await db.query("update private.grid_tables set source = 'airtable' where id = $1", [t]);
await fails(add(9, {}), "table_read_only");
await fails(save("t1", 1, { [name]: { from: "Mary W", to: "x" } }), "table_read_only");
await fails(call("grid_delete", "t1", t, rec(1), true), "table_read_only");
await fails(field({ id: name, name: "x" }), "table_read_only");
await field({ id: account, sensitive: true });
assert.equal((await call("grid_read", "t2", t)).rows.length, 3);
await db.query("update private.grid_tables set source = 'app' where id = $1", [t]);

// ---- Views
const view = (w, p) => call("grid_view_save", w, t, { config: { sort: [name] }, ...p });
const mine = await view("t3", { name: "Mine" });
await fails(view("t2", { name: "All", shared: true }), "not_allowed");
const shared = await view("t4", { name: "All", shared: true });
assert.deepEqual((await call("grid_read", "t3", t)).views.map((v) => v.id), [shared, mine]);
assert.deepEqual((await call("grid_read", "t2", t)).views.map((v) => v.id), [shared]);
await fails(view("t2", { id: mine, name: "Taken" }), "unknown_view");
await fails(view("t2", { id: shared, name: "Changed" }), "not_allowed");
await fails(call("grid_view_delete", "t2", t, shared), "unknown_view");
await call("grid_view_delete", "t3", t, mine);

// ---- Archived: gone for everyone but those who manage it
await call("grid_table_save", "t1", { id: t, archived: true });
assert.deepEqual(await call("grid_list", "t2"), []);
await fails(call("grid_read", "t2", t), "unknown_table");
assert.equal((await call("grid_list", "t4"))[0].archived, true);

// ---- Only the app's own calls, and the activity log
for (const role of ["anon", "authenticated"]) {
  assert.equal(await scalar(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname like 'grid%' and has_function_privilege('${role}', p.oid, 'execute')`), 0);
  assert.equal(await scalar(`select count(*)::int from pg_tables where schemaname = 'private' and tablename like 'grid%'
    and has_table_privilege('${role}', 'private.' || tablename, 'select')`), 0);
}
assert.equal(await scalar("select count(*)::int from pg_proc p where proname like 'grid%' and not (prosecdef and coalesce(proconfig::text, '') like '%search_path=%')"), 0);
assert.deepEqual((await db.query("select distinct table_name from private.audit_seen order by 1")).rows.map((r) => r.table_name),
  ["grid_access", "grid_fields", "grid_tables"]);
console.log("tables SQL test passed");
