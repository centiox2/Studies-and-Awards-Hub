import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Copying Airtable's tables into the app's, with a stand-in for Airtable
// (private.fake: what each address answers). Checks that every kind of
// column comes over and is checked against what Airtable said, that the
// Password Manager is never read, that a broken or suspiciously short read
// changes nothing, changes and deletions with their history, that a wrong
// copy is found, the nightly turn, and who may ask.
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
create function private.airtable_calls_this_month() returns int language sql as
  $$ select coalesce(max(calls), 0) from private.airtable_usage $$;
create function private.airtable_budget() returns jsonb language sql as $$ select '{"stop_changes": 1000}'::jsonb $$;
create table private.fake(path text primary key, status int default 200, body jsonb);
create table private.asked(n serial, path text);
create function private.airtable_get(p_path text) returns jsonb language plpgsql as $$
begin
  insert into private.asked(path) values (p_path);
  insert into private.airtable_usage values ('2026-12-01', 1)
    on conflict (month) do update set calls = private.airtable_usage.calls + 1;
  return coalesce((select jsonb_build_object('status', status, 'body', body)
                     from private.fake where path = p_path), '{"status": 404}');
end $$;
insert into private.app_users(id, full_name, role) values (1, 'Ada', 'admin'), (2, 'Eve', 'team');
`);
await db.exec(readFileSync("supabase/migrations/20270108090000_grid_tables.sql", "utf8"));
const migration = readFileSync("supabase/migrations/20270108100000_grid_import.sql", "utf8");
await db.exec(migration);
await db.exec(migration);

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const fake = (path, body, status = 200) => db.query(
  "insert into private.fake values ($1, $2, $3) on conflict (path) do update set status = $2, body = $3",
  [path, status, JSON.stringify(body)]);
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });

const kinds = [
  ["fName", "Name", "singleLineText"], ["fNotes", "Notes", "multilineText"],
  ["fAi", "Summary", "aiText"], ["fNum", "Age", "number", { precision: 1 }],
  ["fPaid", "Paid", "currency", { symbol: "KES ", precision: 2 }], ["fDay", "Day", "date"],
  ["fAt", "At", "dateTime"], ["fTick", "Tick", "checkbox"],
  ["fStatus", "Status", "singleSelect", { choices: [{ id: "selO", name: "Open", color: "blueLight2" }, { id: "selD", name: "Done" }] }],
  ["fTags", "Tags", "multipleSelects", { choices: [{ id: "selA", name: "A" }, { id: "selB", name: "B" }] }],
  ["fMail", "Email", "email"], ["fPhone", "Phone", "phoneNumber"],
  ["fWho", "Assignee", "singleCollaborator"], ["fFiles", "Files", "multipleAttachments"],
  ["fLink", "School", "multipleRecordLinks", { linkedTableId: "tblB", inverseLinkFieldId: "fBack" }],
  ["fAcc", "Account Number", "singleLineText"], ["fBal", "SavingsBal", "currency", { symbol: "KES" }],
].map(([id, name, type, options]) => ({ id, name, type, options }));
const meta = (fields = kinds) => ({ tables: [
  { id: "tblP", name: "PASSWORD MANAGER", fields: [{ id: "fPw", name: "Password", type: "singleLineText" }] },
  { id: "tblA", name: "Clients", fields },
  { id: "tblB", name: "Schools", fields: [{ id: "fS", name: "Name", type: "singleLineText" }] },
  { id: "tblC", name: "Not asked for", fields: [] },
] });
await fake("meta/bases/appX/tables", meta());
assert.equal(await scalar("select private.grid_import_schema($1)", [["tblA", "tblB", "tblP"]]), 2);
assert.equal(await scalar("select private.grid_import_schema()"), 0, "again: none added");
assert.deepEqual((await db.query("select name, source from private.grid_tables order by id")).rows,
  [{ name: "Clients", source: "airtable" }, { name: "Schools", source: "airtable" }]);
const a = await scalar("select id from private.grid_tables where airtable_id = 'tblA'");
const b = await scalar("select id from private.grid_tables where airtable_id = 'tblB'");
const fields = Object.fromEntries((await db.query("select * from private.grid_fields where table_id = $1", [a])).rows.map((f) => [f.airtable_id, f]));
assert.deepEqual(Object.values(fields).filter((f) => f.sensitive).map((f) => f.name).sort(), ["Account Number", "SavingsBal"]);
assert.equal(fields.fLink.options.table, b);
assert.equal(fields.fPaid.options.currency, "KES");
assert.equal(await scalar("select schema_version from private.grid_versions where table_id = $1", [a]), 1, "unchanged columns: no news");

// ---- The records, over two pages
const rec = (n) => "rec" + String(n).padStart(14, "0");
const url = "appX/tblA?pageSize=100&returnFieldsByFieldId=true";
const row = (n, f) => ({ id: rec(n), createdTime: "2026-05-01T08:00:00.000Z", fields: f });
const full = {
  fName: "Mary", fNotes: "One\nTwo", fAi: { state: "generated", value: "Short", isStale: false },
  fNum: 21.5, fPaid: 1500.25, fDay: "2026-12-22", fAt: "2026-12-22T07:00:00.500Z", fTick: true,
  fStatus: "Open", fTags: ["B", "A"], fMail: "m@example.com", fPhone: "0700 000 000",
  fWho: { id: "usr1", email: "o@example.com", name: "Otis" },
  fFiles: [{ id: "att1", url: "https://dl.airtable.example/secret", filename: "cv.pdf", size: 10, type: "application/pdf" }],
  fLink: [rec(900)], fAcc: "0123", fBal: 0,
};
const pages = async (rows1, rows2) => {
  await fake(url, { records: rows1, offset: "itr/next" });
  await fake(url + "&offset=itr%2Fnext", { records: rows2 });
};
await pages([row(1, full), row(2, {})], [row(3, { fName: "Zed", fAi: { state: "empty", value: null } })]);
const run = () => scalar("select private.grid_import($1)", [a]);
assert.deepEqual(await run(), { added: 3, changed: 0, deleted: 0, records: 3, differences: 0 });
const cells = async (n) => scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [a, rec(n)]);
const c = await cells(1);
const at = (id) => c[fields[id].id];
assert.deepEqual([at("fName"), at("fAi"), at("fPaid"), at("fAt"), at("fTick"), at("fStatus"), at("fTags"), at("fWho"), at("fLink"), at("fBal")],
  ["Mary", "Short", 1500.25, "2026-12-22T07:00:00Z", true, "selO", ["selB", "selA"], "Otis", [rec(900)], 0]);
assert.deepEqual(at("fFiles"), [{ id: "att1", name: "cv.pdf", size: 10, type: "application/pdf" }]);
assert.deepEqual(await cells(2), {});
assert.equal(await scalar("select count(*)::int from private.grid_history"), 0, "the first copy isn't changes");
assert.equal(await scalar("select count(*)::int from private.grid_staged"), 0);
const version = () => scalar("select version from private.grid_versions where table_id = $1", [a]);
const v1 = await version();
assert.equal((await run()).changed, 0);
assert.equal(await version(), v1, "nothing changed: nothing to send");

// ---- Changed, added, deleted
await pages([row(1, { ...full, fName: "Maria", fTick: undefined })], [row(3, { fName: "Zed" }), row(4, { fName: "New" })]);
assert.deepEqual(await run(), { added: 1, changed: 1, deleted: 1, records: 3, differences: 0 });
const history = (await db.query("select rec, action, who, before, after from private.grid_history order by id")).rows;
assert.deepEqual(history.map((h) => [h.rec, h.action, h.who]).sort(),
  [[rec(1), "changed", "Airtable"], [rec(2), "deleted", "Airtable"], [rec(4), "added", "Airtable"]]);
const h = history.find((x) => x.action === "changed");
assert.deepEqual([h.before, h.after], [{ [fields.fName.id]: "Mary", [fields.fTick.id]: true }, { [fields.fName.id]: "Maria" }]);
await pages([row(1, { ...full, fName: "Maria" }), row(2, {})], [row(3, { fName: "Zed" }), row(4, { fName: "New" })]);
await run();
assert.equal(await scalar("select deleted_at from private.grid_rows where rec = $1", [rec(2)]), null, "back again");

// ---- A broken or far too short read changes nothing
const before = JSON.stringify((await db.query("select * from private.grid_rows order by id")).rows);
const calls = await scalar("select calls from private.airtable_usage");
await fake(url + "&offset=itr%2Fnext", {}, 500);
assert.deepEqual(await run(), { error: "airtable_error_500" });
assert.equal(await scalar("select sum(calls)::int from private.airtable_usage"), calls + 2, "the calls still count");
await fake(url, { records: [] });
assert.deepEqual(await run(), { error: "airtable_too_few" });
await fake(url, {}, 429);
assert.deepEqual(await run(), { error: "airtable_limit" });
assert.equal(JSON.stringify((await db.query("select * from private.grid_rows order by id")).rows), before);
assert.equal(await scalar("select tries from private.grid_imports where table_id = $1", [a]), 3);

// ---- A choice the columns don't know yet is found by the check
await fake(url, { records: [row(1, { fStatus: "Brand new", fName: "Maria" }), row(2, {}), row(3, {}), row(4, {})] });
assert.equal((await run()).differences, 1);
let status = await scalar("select public.grid_import_status('t1')");
assert.deepEqual([status[0].differences, status[0].sample, status[0].clean_days],
  [1, [{ rec: rec(1), column: "Status" }], 0]);
// Its columns read again: right; but the day stays marked.
await fake("meta/bases/appX/tables", meta(kinds.filter((k) => k.id !== "fNotes").map((k) =>
  k.id === "fStatus" ? { ...k, options: { choices: [...k.options.choices, { id: "selN", name: "Brand new" }] } } : k)));
await db.exec("select private.grid_import_schema()");
assert.equal((await run()).differences, 0);
assert.equal((await scalar("select public.grid_import_status('t1')"))[0].differences, 1);
assert.notEqual(await scalar("select deleted_at from private.grid_fields where airtable_id = 'fNotes'"), null);
// What each kind of mistake in a copy looks like.
const same = (id, raw, cell) => scalar(
  "select private.grid_same(f, $2::jsonb, $3::jsonb) from private.grid_fields f where airtable_id = $1",
  [id, raw === null ? null : JSON.stringify(raw), cell === null ? null : JSON.stringify(cell)]);
for (const [id, raw, good, bad] of [
  ["fName", "Mary", "Mary", "Mari"], ["fPaid", 10.5, 10.5, 10], ["fStatus", "Open", "selO", "selD"],
  ["fTags", ["A", "B"], ["selA", "selB"], ["selA"]], ["fTick", true, true, null],
  ["fDay", "2026-01-02", "2026-01-02", "2026-02-01"], ["fLink", [rec(1)], [rec(1)], [rec(2)]],
  ["fAt", "2026-12-22T07:00:00.000Z", "2026-12-22T07:00:00Z", "2026-12-22T10:00:00Z"],
  ["fFiles", [{ id: "att1" }], [{ id: "att1" }], [{ id: "att2" }]], ["fName", null, null, "x"],
]) {
  assert.equal(await same(id, raw, good), true, id);
  assert.equal(await same(id, raw, bad), false, id);
}

// ---- Its turn: asked for by an admin, one at a time
await fails(scalar("select public.grid_import_status('t2')"), "not_allowed");
await fails(db.query("select public.grid_import_now('t2', $1)", [a]), "not_allowed");
await db.exec("update private.grid_imports set wanted_at = null, last_at = now(), tries = 0, error = null");
assert.equal(await scalar("select private.grid_import_next()"), null, "nothing to do");
await db.query("select public.grid_import_now('t1', $1)", [a]);
assert.equal((await scalar("select private.grid_import_next()")).table, a);
assert.equal(await scalar("select private.grid_import_next()"), null);
await db.query("select public.grid_import_now('t1', $1)", [a]);
await db.exec("update private.airtable_usage set calls = 1000");
assert.deepEqual(await scalar("select private.grid_import_next()"), { skipped: "budget" });

// ---- Once the app is in charge, Airtable changes nothing here
await db.query("update private.grid_tables set source = 'app' where id = $1", [a]);
assert.deepEqual(await run(), { error: "table_not_airtable" });
await fails(db.query("select public.grid_import_now('t1', $1)", [a]), "unknown_table");
await fake("meta/bases/appX/tables", meta([]));
await db.exec("select private.grid_import_schema()");
assert.ok(await scalar("select count(*)::int from private.grid_fields where table_id = $1 and deleted_at is null", [a]) > 10);

assert.equal(await scalar("select count(*)::int from private.asked where path like '%tblP%'"), 0, "never the passwords");
assert.equal(await scalar("select count(*)::int from private.grid_rows where cells::text like '%https:%'"), 0);
assert.equal(await scalar(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname like 'grid%' and has_function_privilege('anon', p.oid, 'execute')`), 0);
console.log("tables import SQL test passed");
