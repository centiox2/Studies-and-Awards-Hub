import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Links between tables (both ends change together, only where the app is
// in charge, never the real tables from a practice copy, and only for
// those who may see the other table) and files (who may open or add one,
// taking one off and putting it back, copying Airtable's a few at a time,
// and that only the server's own function reaches where they are). Drive
// and Airtable are stand-ins.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create schema vault; create schema net;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language plpgsql as
  $$ begin if p_token is null then raise exception 'not_signed_in'; end if; return substr(p_token, 2)::bigint; end $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create function private.risky_file_name(n text) returns boolean language sql as $$ select lower(n) like '%.exe' $$;
create function extensions.urlencode(p text) returns text language sql as $$ select p $$;
create table private.airtable_config(id int primary key, base_id text);
insert into private.airtable_config values (1, 'appX');
create table private.airtable_usage(month date primary key, calls int);
create table private.budget(used int); insert into private.budget values (0);
create function private.airtable_calls_this_month() returns int language sql as $$ select used from private.budget $$;
create function private.airtable_budget() returns jsonb language sql as $$ select '{"stop_changes": 1000}'::jsonb $$;
create table private.fake(path text primary key, status int default 200, body jsonb);
create table private.asked(n serial, path text);
create function private.airtable_get(p_path text) returns jsonb language plpgsql as $$
begin
  insert into private.asked(path) values (p_path);
  return coalesce((select jsonb_build_object('status', status, 'body', body)
                     from private.fake where path = p_path), '{"status": 404}');
end $$;
create table private.drive_account(id boolean primary key default true, secret_id uuid);
create table vault.decrypted_secrets(name text, decrypted_secret text);
insert into vault.decrypted_secrets values ('drive_job_key', 'k'), ('drive_function_url', 'https://x');
create table net.sent(body jsonb);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
  language sql as $$ insert into net.sent values (body); select 1::bigint $$;
insert into private.app_users(id, full_name, role) values
  (1, 'Ada', 'admin'), (2, 'Eve', 'team'), (3, 'Tom', 'team'), (4, 'Dee', 'director');
`);
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import",
  "20270109090000_grid_practice", "20270110090000_grid_manage"]) {
  await db.exec(readFileSync(`supabase/migrations/${m}.sql`, "utf8"));
}
const migration = readFileSync("supabase/migrations/20270111090000_grid_links_files.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const cells = async (t, n) => scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [t, rec(n)]);
const put = async (who, t, n, column, to) =>
  call("grid_save", who, t, rec(n), { [column]: { from: (await cells(t, n))[column] ?? null, to } });

// ---- Links: two tables, each showing the other
const people = await call("grid_table_save", "t1", { name: "People" });
const schools = await call("grid_table_save", "t1", { name: "Schools" });
const nameOf = async (t) => (await call("grid_read", "t1", t)).fields[0].id;
const [pn, sn] = [await nameOf(people), await nameOf(schools)];
const goes = await call("grid_field_save", "t1", people, { name: "School", type: "links", table: schools });
const has = await call("grid_field_save", "t1", schools, { name: "Students", type: "links", table: people });
await db.query("update private.grid_fields set airtable_id = 'fldG', options = options || '{\"inverse\":\"fldH\"}' where id = $1", [goes]);
await db.query("update private.grid_fields set airtable_id = 'fldH', options = options || '{\"inverse\":\"fldG\"}' where id = $1", [has]);
for (const n of [1, 2]) await call("grid_add", "t1", people, rec(n), { [pn]: "P" + n });
for (const n of [11, 12]) await call("grid_add", "t1", schools, rec(n), { [sn]: "S" + n });

const seen = await call("grid_read", "t1", schools);
await put("t1", people, 1, goes, [rec(11), rec(12)]);
assert.deepEqual((await cells(schools, 11))[has], [rec(1)]);
assert.deepEqual((await cells(schools, 12))[has], [rec(1)]);
const news = await call("grid_read", "t1", schools, seen.version, seen.stamp);
assert.deepEqual(news.rows.map((r) => r.rec), [rec(11), rec(12)], "the other table's readers get it");
const h = await call("grid_record_history", "t1", schools, rec(11));
assert.deepEqual([h[0].who, h[0].before, h[0].after], ["Ada", {}, { [has]: [rec(1)] }]);
// From the other end, one added and one taken off.
await put("t1", schools, 11, has, [rec(2)]);
assert.deepEqual((await cells(people, 1))[goes], [rec(12)]);
assert.deepEqual((await cells(people, 2))[goes], [rec(11)]);
// All off: the cell is empty, not [].
await put("t1", people, 2, goes, null);
assert.equal((await cells(schools, 11))[has], undefined);
assert.equal((await cells(people, 2))[goes], undefined);
// A clash changes neither end.
const clash = await call("grid_save", "t1", people, rec(1), { [goes]: { from: null, to: [rec(11)] } });
assert.deepEqual(clash.conflicts, { [goes]: [rec(12)] });
assert.equal((await cells(schools, 11))[has], undefined);
await fails(put("t1", people, 1, goes, [rec(77)]), "unknown_record");
// A new record with links; sent twice, it's there once.
for (let i = 0; i < 2; i++) await call("grid_add", "t1", people, rec(3), { [pn]: "P3", [goes]: [rec(11)] });
assert.deepEqual((await cells(schools, 11))[has], [rec(3)]);
// Only for those who may see the other table.
await call("grid_access_set", "t1", people, [{ user: 2, level: 2 }, { user: 3, level: 2 }]);
await call("grid_access_set", "t1", schools, [{ user: 3, level: 1 }]);
await fails(put("t2", people, 1, goes, [rec(11)]), "link_not_allowed");
await fails(call("grid_add", "t2", people, rec(4), { [goes]: [rec(11)] }), "link_not_allowed");
await call("grid_save", "t2", people, rec(1), { [pn]: { from: "P1", to: "Pat" } });
await put("t3", people, 1, goes, [rec(11), rec(12)]);
assert.deepEqual((await cells(schools, 11))[has], [rec(3), rec(1)]);
// Airtable still in charge of the other table: it's left as it is.
await db.query("update private.grid_tables set source = 'airtable', airtable_id = 'tblS' where id = $1", [schools]);
const kept = await cells(schools, 12);
await put("t1", people, 1, goes, null);
assert.deepEqual(await cells(schools, 12), kept);
await db.query("update private.grid_tables set source = 'app' where id = $1", [schools]);

// ---- A table linked to itself, and its practice copy
const parent = await call("grid_field_save", "t1", schools, { name: "Part of", type: "links", table: schools });
const parts = await call("grid_field_save", "t1", schools, { name: "Has parts", type: "links", table: schools });
await db.query("update private.grid_fields set airtable_id = 'fldU', options = options || '{\"inverse\":\"fldD\"}' where id = $1", [parent]);
await db.query("update private.grid_fields set airtable_id = 'fldD', options = options || '{\"inverse\":\"fldU\"}' where id = $1", [parts]);
await put("t1", schools, 12, parent, [rec(11)]);
assert.deepEqual((await cells(schools, 11))[parts], [rec(12)]);
// Itself: the answer already has both ends.
const own = await put("t1", schools, 11, parent, [rec(11)]);
assert.deepEqual(own.row.cells[parts], [rec(12), rec(11)]);
await put("t1", schools, 11, parent, null);
const copy = await call("grid_practice_make", "t1", schools);
const inCopy = Object.fromEntries((await call("grid_read", "t1", copy)).fields.map((f) => [f.name, f]));
assert.deepEqual(inCopy["Part of"].options, { table: copy, inverse_field: inCopy["Has parts"].id });
assert.deepEqual(inCopy["Has parts"].options, { table: copy, inverse_field: inCopy["Part of"].id });
assert.deepEqual(inCopy.Students.options, { table: people });
const real = [await cells(schools, 11), await cells(schools, 12), await cells(people, 2)];
await put("t1", copy, 12, inCopy["Part of"].id, null);
assert.equal((await cells(copy, 11))[inCopy["Has parts"].id], undefined);
await put("t1", copy, 12, inCopy.Students.id, [rec(2)]);
assert.deepEqual([await cells(schools, 11), await cells(schools, 12), await cells(people, 2)], real,
  "nothing real changed");

// ---- Files
const docs = await call("grid_field_save", "t1", people, { name: "Documents", type: "files" });
const cards = await call("grid_field_save", "t1", people, { name: "Bank cards", type: "files", sensitive: true });
const add = (who, n, column, name, drive, linked = false) =>
  call("drive_grid_add", who, people, rec(n), column, name, "application/pdf", 1200, drive, linked);
assert.deepEqual(await call("drive_grid_may_add", "t2", people, rec(1), docs), { table: people, name: "People", folder: null });
await fails(call("drive_grid_may_add", "t4", people, rec(1), docs), "unknown_table");
await fails(call("drive_grid_may_add", "t2", people, rec(1), cards), "unknown_column");
await fails(call("drive_grid_may_add", "t2", people, rec(1), pn), "unknown_column");
await fails(call("drive_grid_may_add", "t2", people, rec(99), docs), "unknown_record");
await fails(add("t2", 1, docs, "run.exe", "drive000001"), "blocked_file_type");
await fails(add("t2", 1, docs, "a.pdf", "no"), "bad_file");
await add("t2", 1, docs, " Passport.pdf ", "drive000001");
let row = await add("t2", 1, docs, "Visa.pdf", "drive000002", true);
assert.deepEqual(row.cells[docs].map((f) => [f.name, f.size]), [["Passport.pdf", 1200], ["Visa.pdf", 1200]]);
assert.doesNotMatch(JSON.stringify(row), /drive0/, "where it is isn't sent");
row = await add("t2", 1, docs, "Visa.pdf", "drive000002", true);
assert.equal(row.cells[docs].length, 2, "the same one linked again is there once");
const [passport, visa] = row.cells[docs];
const open = (who, t, n, column, file) => call("drive_grid_file", who, t, rec(n), column, file);
assert.equal((await open("t3", people, 1, docs, passport.id)).drive_id, "drive000001");
row = await add("t1", 1, cards, "Card.jpg", "drive000003");
await fails(open("t2", people, 1, cards, row.cells[cards][0].id), "unknown_column");
await fails(open("t2", people, 1, docs, row.cells[cards][0].id), "unknown_file");
await fails(open("t2", people, 2, docs, passport.id), "unknown_file");
await fails(open("t4", people, 1, docs, passport.id), "unknown_table");
await fails(open(null, people, 1, docs, passport.id), "not_signed_in");

// Taken off, and put back; never one from elsewhere, or made up.
await put("t2", people, 1, docs, [visa]);
await fails(open("t2", people, 1, docs, passport.id), "unknown_file");
await put("t2", people, 1, docs, [{ id: passport.id, name: "Other name.exe" }, visa, visa]);
assert.deepEqual((await cells(people, 1))[docs], [passport, visa]);
await fails(put("t2", people, 1, docs, [row.cells[cards][0]]), "unknown_file");
await fails(put("t2", people, 2, docs, [passport]), "unknown_file");
await fails(put("t2", people, 1, docs, ["x"]), "unknown_file");
await fails(put("t2", people, 1, docs, "x"), "bad_value");
await fails(call("grid_add", "t2", people, rec(5), { [docs]: [passport] }), "read_only");
await put("t2", people, 1, docs, []);
assert.equal((await cells(people, 1))[docs], undefined);

// Folders: the first one made counts.
await db.query("insert into private.drive_account(id) values (true)");
assert.equal(await call("drive_grid_folder", null, "folderTop01"), "folderTop01");
assert.equal(await call("drive_grid_folder", null, "folderTop02"), "folderTop01");
assert.equal(await call("drive_grid_folder", null, "folderTop02", "folderTop01"), "folderTop02");
assert.equal(await call("drive_grid_folder", people, "folderPeop1"), "folderPeop1");
assert.equal((await call("drive_grid_may_add", "t2", people, rec(1), docs)).folder, "folderPeop1");

// ---- Copying Airtable's
const old = await call("grid_table_save", "t1", { name: "Old" });
const forms = await call("grid_field_save", "t1", old, { name: "Forms", type: "files" });
for (const n of [21, 22, 23]) await call("grid_add", "t1", old, rec(n), {});
const at = (id) => ({ id, name: id + ".pdf", size: 10, type: "application/pdf" });
const set = (n, ...ids) => db.query("update private.grid_rows set cells = $3 where table_id = $1 and rec = $2",
  [old, rec(n), JSON.stringify({ [forms]: ids.map(at) })]);
await set(21, "att000001", "att000002"); await set(22, "att000003");
await db.query("update private.grid_tables set source = 'airtable', airtable_id = 'tblO' where id = $1", [old]);
const fake = (n, ids, status = 200) => db.query(
  "insert into private.fake values ($1, $2, $3) on conflict (path) do update set status = $2, body = $3",
  [`appX/tblO/${rec(n)}?returnFieldsByFieldId=true`, status,
   JSON.stringify({ fields: { fldF: ids.map((id) => ({ id, url: "https://dl/" + id })), fldN: "x", fldL: ["recA"] } })]);
await fake(21, ["att000001", "att000002"]);
await fake(22, []); // Taken off there since.
// Opened before it's copied, in the table and in its practice copy.
const oldCopy = await call("grid_practice_make", "t1", old);
const oldForms = (await call("grid_read", "t1", oldCopy)).fields[1].id;
for (const [t, column] of [[old, forms], [oldCopy, oldForms]]) {
  assert.deepEqual(await open("t1", t, 21, column, "att000001"),
    { name: "att000001.pdf", type: "application/pdf", size: 10, drive_id: null, url: "https://dl/att000001" });
}
await fails(open("t1", old, 22, forms, "att000003"), "file_missing");
await fails(call("drive_grid_may_add", "t1", old, rec(21), forms), "table_read_only");
await fails(call("drive_grid_add", "t1", old, rec(21), forms, "a.pdf", "", 1, "drive000009", false), "table_read_only");

const dispatch = async () => {
  await db.query("delete from net.sent");
  await db.query("select private.grid_files_dispatch()");
  return scalar("select count(*)::int from net.sent");
};
assert.equal(await dispatch(), 0, "Drive isn't connected");
await db.query("update private.drive_account set secret_id = gen_random_uuid()");
assert.equal(await dispatch(), 1);
await db.query("update private.budget set used = 1000");
assert.deepEqual(await call("drive_grid_due"), [], "too many calls this month");
await db.query("update private.budget set used = 0");
const due = await call("drive_grid_due");
assert.deepEqual(due.map((f) => [f.id, f.url, f.table, f.table_name, f.folder]),
  ["att000001", "att000002"].map((id) => [id, "https://dl/" + id, old, "Old", null]));
assert.deepEqual(await call("drive_grid_due"), [], "taken already");
await call("drive_grid_copied", "att000001", "drive000021");
await call("drive_grid_copied", "att000002", null, "drive_unreachable");
let s = (await call("grid_import_status", "t1")).find((x) => x.table === old);
assert.deepEqual([s.drive, s.files, s.files_left, s.files_failed.map((f) => [f.name, f.error])],
  [true, 3, 2, [["att000002.pdf", "drive_unreachable"], ["att000003.pdf", "file_missing"]]]);
assert.equal((await open("t1", oldCopy, 21, oldForms, "att000001")).drive_id, "drive000021");
// Tried again after 10 minutes; after three times, once a day.
assert.equal(await dispatch(), 0);
const later = (t) => db.query(`update private.grid_files set tried_at = now() - interval '${t}'`);
await later("11 minutes");
assert.equal(await dispatch(), 1);
assert.deepEqual((await call("drive_grid_due")).map((f) => f.id), ["att000002"]);
await later("11 minutes"); await call("drive_grid_due");
await later("11 minutes");
assert.deepEqual(await call("drive_grid_due"), []);
await later("25 hours");
await call("drive_grid_due", 25);
await call("drive_grid_copied", "att000002", "drive000022");
// Airtable not answering counts as no try.
await set(23, "att000004"); await fake(23, [], 503);
assert.deepEqual(await call("drive_grid_due"), []);
assert.equal(await scalar("select count(*)::int from private.grid_files where id = 'att000004'"), 0);
s = (await call("grid_import_status", "t1")).find((x) => x.table === old);
assert.deepEqual([s.files, s.files_left], [4, 2]);
await fails(call("grid_import_status", "t2"), "not_allowed");

// ---- Who may call what
const may = (role, sig) => scalar("select has_function_privilege($1, $2, 'execute')", [role, sig]);
const drive = (await db.query(`select p.oid::regprocedure::text as sig from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and proname like 'drive\\_grid\\_%'`)).rows;
assert.equal(drive.length, 6);
for (const { sig } of drive) {
  assert.deepEqual([await may("anon", sig), await may("authenticated", sig), await may("service_role", sig)], [false, false, true], sig);
}
assert.equal(await may("anon", "public.grid_save(text, bigint, text, jsonb)"), true);
assert.equal(await may("anon", "private.grid_files_missing()"), false);
assert.equal(await scalar(`select count(*)::int from pg_proc p where (proname like 'grid%' or proname like 'drive_grid%')
  and not (prosecdef and coalesce(proconfig::text, '') like '%search_path=%')
  and proname not in ('grid_type_of', 'grid_options_of')`), 0);
console.log("links and files SQL test passed");
