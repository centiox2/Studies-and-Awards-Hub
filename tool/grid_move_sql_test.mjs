import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Moving a table from Airtable to the app: only when it's ready and with
// the tables it links to, a backup that can be put back, what changes here
// sent to Airtable (never deleted there, never added twice), the compare,
// and the way back. Airtable is a stand-in: private.air.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create schema vault; create schema net;
create type extensions.http_response as (status int, content_type text, content text);
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create function private.risky_file_name(n text) returns boolean language sql as $$ select false $$;
create function extensions.urlencode(p text) returns text language sql as $$ select p $$;
create table private.airtable_config(id int primary key, base_id text);
insert into private.airtable_config values (1, 'appX');
create table private.airtable_usage(month date primary key, calls int);
create function private.airtable_budget() returns jsonb language sql as
  $$ select '{"stop_changes": 100000, "slow": 90000, "students_manual": 100000}'::jsonb $$;
create table private.meta(body jsonb);
create table private.air(tbl text, id text, fields jsonb, made timestamptz default clock_timestamp(),
  n int generated always as identity, primary key (tbl, id));
create table private.said(n serial, method text, path text, body jsonb);
create table private.trouble(status int, method text);
create table vault.decrypted_secrets(name text, decrypted_secret text);
create table private.drive_account(id boolean primary key default true, secret_id uuid);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
  language sql as $$ select 1::bigint $$;
-- A trouble of 0: it's done, but no answer comes.
create function private.air_answer(p_method text, p_path text, p_body jsonb) returns jsonb language plpgsql as $$
declare
  v_tbl text := split_part(split_part(p_path, '?', 1), '/', 2);
  v_rec text := nullif(split_part(split_part(p_path, '?', 1), '/', 3), '');
  v_out jsonb;
  v_status int := (select status from private.trouble where method = p_method limit 1);
begin
  if p_path like 'meta/%' then
    return jsonb_build_object('status', 200, 'body', (select body from private.meta));
  end if;
  insert into private.said(method, path, body) values (p_method, p_path, p_body);
  if v_status > 0 then return jsonb_build_object('status', v_status); end if;
  if p_method = 'POST' then
    v_rec := 'recAIRTABLE' || lpad((select count(*) from private.air)::text, 6, '0');
    insert into private.air(tbl, id, fields) values (v_tbl, v_rec, p_body->'fields');
  elsif p_method = 'PATCH' then
    if not exists (select 1 from private.air where tbl = v_tbl and id = v_rec) then return '{"status": 403}'; end if;
    update private.air a set fields = coalesce((
        select jsonb_object_agg(k, v) from jsonb_each(a.fields || (p_body->'fields')) e(k, v)
         where v not in ('null', '[]', 'false', '""')), '{}')
     where tbl = v_tbl and id = v_rec;
  end if;
  if v_status = 0 then return '{"status": 500}'; end if;
  if v_rec is null then
    select jsonb_build_object('records', coalesce(jsonb_agg(jsonb_build_object('id', id,
        'createdTime', to_char(made at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'), 'fields', fields) order by n), '[]')) into v_out
      from private.air where tbl = v_tbl;
  else
    select jsonb_build_object('id', id, 'fields', fields) into v_out from private.air where tbl = v_tbl and id = v_rec;
  end if;
  return jsonb_build_object('status', 200, 'body', v_out);
end $$;
create function private.airtable_get(p_path text) returns jsonb language sql as
  $$ select private.air_answer('GET', p_path, null) $$;
insert into private.app_users(id, full_name, role) values (1, 'Ada', 'admin'), (2, 'Eda', 'team');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back"]) await db.exec(sql(m));
await db.exec("alter table private.grid_tables add column airtable_gone boolean not null default false");
for (let i = 0; i < 2; i++) await db.exec(sql("20270201100000_grid_move"));
for (let i = 0; i < 2; i++) await db.exec(sql("20270209090000_grid_move_added_once"));
await db.exec(`create or replace function private.grid_call(p_method text, p_path text, p_body jsonb default null)
  returns jsonb language sql as $$ select private.air_answer(p_method, p_path, p_body) $$;
  create or replace function pg_catalog.pg_sleep(double precision) returns void language sql as $$ select $$;`).catch(() => {});

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" && !Array.isArray(a) ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const said = async () => {
  const { rows } = await db.query("select method, path, body from private.said order by n");
  await db.exec("delete from private.said");
  return rows;
};
const air = (t, id) => scalar("select fields from private.air where tbl = $1 and id = $2", [t, id]);
const count = (t) => scalar("select count(*)::int from private.air where tbl = $1", [t]);

// ---- Two tables that link to each other, and one by itself
await db.query("insert into private.meta values ($1)", [JSON.stringify({ tables: [
  { id: "tblA", name: "Clients", fields: [
    { id: "fName", name: "Name", type: "singleLineText" },
    { id: "fStatus", name: "Status", type: "singleSelect", options: { choices: [{ id: "selNew", name: "New" }, { id: "selOld", name: "Old" }] } },
    { id: "fPaid", name: "Paid", type: "checkbox" },
    { id: "fSchool", name: "School", type: "multipleRecordLinks", options: { linkedTableId: "tblB", inverseLinkFieldId: "fPeople" } },
  ] },
  { id: "tblB", name: "Schools", fields: [
    { id: "fTitle", name: "Title", type: "singleLineText" },
    { id: "fPeople", name: "People", type: "multipleRecordLinks", options: { linkedTableId: "tblA", inverseLinkFieldId: "fSchool" } },
  ] },
  { id: "tblC", name: "Alone", fields: [
    { id: "fWord", name: "Word", type: "singleLineText" },
    { id: "fSum", name: "Sum", type: "formula" },
    { id: "fPaper", name: "Paper", type: "multipleAttachments" },
  ] },
] })]);
for (const n of [1, 2, 3]) {
  await db.query("insert into private.air(tbl, id, fields) values ('tblA', $1, $2)",
    [rec(n), JSON.stringify({ fName: "N" + n, fStatus: "New", ...(n === 1 ? { fSchool: [rec(11)] } : {}) })]);
}
await db.query("insert into private.air(tbl, id, fields) values ('tblB', $1, $2)", [rec(11), JSON.stringify({ fTitle: "S1", fPeople: [rec(1)] })]);
await db.query("insert into private.air(tbl, id, fields) values ('tblC', $1, $2)", [rec(21), JSON.stringify({ fWord: "w", fPaper: [{ id: "attPaper01", filename: "a.pdf", size: 1, type: "application/pdf" }] })]);
await scalar("select private.grid_import_schema(array['tblA', 'tblB', 'tblC'])");
const T = Object.fromEntries((await db.query("select airtable_id, id from private.grid_tables")).rows.map((r) => [r.airtable_id, Number(r.id)]));
const F = Object.fromEntries((await db.query("select airtable_id, id from private.grid_fields")).rows.map((r) => [r.airtable_id, String(r.id)]));
const [a, b, c] = [T.tblA, T.tblB, T.tblC];
for (const t of [a, b, c]) assert.equal((await scalar("select private.grid_import($1)", [t])).differences, 0);
const cells = (t, r) => scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [t, r]);
const save = async (r, column, to, t = a) => call("grid_save", "t1", t, r, { [F[column]]: { from: (await cells(t, r))[F[column]] ?? null, to } });
const status = (t = a) => call("grid_move_status", "t1", t);
const codes = (s) => s.blocks.map((x) => x.code);

// ---- Not before it's ready, and only by an admin
await fails(call("grid_move_status", "t2", a), "not_allowed");
await fails(call("grid_move", "t2", a, [a, b]), "not_allowed");
await fails(call("grid_moves", "t2"), "not_allowed");
assert.deepEqual(await call("grid_moves", "t1"), []);
await fails(call("grid_move_back", "t2", a, [a, b]), "not_allowed");
await fails(call("grid_move_check", "t2", a), "not_allowed");
let s = await status();
assert.deepEqual(s.group.map((g) => g.name), ["Clients", "Schools"]);
assert.deepEqual(s.blocks.map((x) => [x.code, x.table, x.n]), [["days", "Clients", 6], ["days", "Schools", 6]]);
assert.equal(s.move, null);
await fails(call("grid_move", "t1", a, [a, b]), "not_ready");
await db.exec(`insert into private.grid_checks(table_id, day, records, cells, differences)
  select t.id, current_date - n, 1, 1, 0 from private.grid_tables t, generate_series(1, 7) n on conflict do nothing`);
assert.deepEqual((await status()).blocks, []);
// What only Airtable works out, and files that aren't in Drive.
s = await status(c);
assert.deepEqual(codes(s).sort(), ["columns", "drive", "files"]);
await fails(call("grid_move", "t1", c, [c]), "not_ready");
// A difference starts the nights again.
await db.query("update private.grid_checks set differences = 1 where table_id = $1 and day = current_date - 3", [b]);
assert.ok(codes(await status()).includes("days"));
await db.query("update private.grid_checks set differences = 0 where table_id = $1", [b]);
// Not without the table it's linked to.
await fails(call("grid_move", "t1", a, [a]), "group_changed");
// Copied a while ago: once more first.
await db.query("update private.grid_imports set last_ok_at = now() - interval '1 hour' where table_id = $1", [a]);
assert.deepEqual(await call("grid_move", "t1", a, [b, a]), { waiting: true });
assert.deepEqual(await call("grid_move", "t1", a, [b, a]), { waiting: true });
assert.equal((await status()).source, "airtable");
assert.ok(await scalar("select wanted_at is not null from private.grid_imports where table_id = $1", [a]));
await scalar("select private.grid_import($1)", [a]);

// ---- Moved: both, with a backup, and nothing asked of Airtable any more
await said();
assert.deepEqual(await call("grid_move", "t1", a, [b, a]), { done: true });
assert.deepEqual(await call("grid_move", "t1", a, [b, a]), { done: true });
assert.equal(await scalar("select count(*)::int from private.grid_backups"), 2);
assert.deepEqual((await db.query("select source from private.grid_tables where id in ($1, $2)", [a, b])).rows.map((r) => r.source), ["app", "app"]);
s = await status();
assert.deepEqual([s.source, s.move.waiting, s.move.backup, s.move.who], ["app", 0, 3, "Ada"]);
await save(rec(2), "fName", "Renamed");
await save(rec(2), "fStatus", "selOld");
await save(rec(2), "fPaid", true);
await save(rec(2), "fName", "Twice");
assert.deepEqual(await said(), []);
assert.equal((await status()).move.waiting, 1);

// ---- Sent: just what changed, once
const next = () => scalar("select private.grid_mirror_next()");
await db.exec("update private.grid_moves set check_at = now()"); // The compare is for later.
await next();
let log = await said();
assert.deepEqual(log.map((x) => [x.method, x.path, x.body.fields]),
  [["PATCH", `appX/tblA/${rec(2)}`, { fName: "Twice", fStatus: "Old", fPaid: true }]]);
await next();
assert.deepEqual(await said(), []);
assert.equal((await status()).move.waiting, 0);
// Emptied here: emptied there.
await save(rec(2), "fPaid", null);
await next();
assert.deepEqual((await said())[0].body.fields, { fPaid: false });

// ---- New ones: added there under Airtable's id, links after what they lead to
await call("grid_add", "t1", b, rec(12), { [F.fTitle]: "S2" });
await call("grid_add", "t1", a, rec(4), { [F.fName]: "N4", [F.fSchool]: [rec(12)] });
await next();
assert.deepEqual(await said(), []); // Still being filled in.
const older = () => db.exec("update private.grid_rows set created_at = now() - interval '5 minutes' where created_at > now() - interval '5 minutes'");
await older();
await next();
await next();
const idOf = (t, r) => scalar("select air_rec from private.grid_mirror where table_id = $1 and rec = $2", [t, r]);
const [there4, there12] = [await idOf(a, rec(4)), await idOf(b, rec(12))];
assert.match(there4, /^recAIRTABLE/);
assert.deepEqual(await air("tblA", there4), { fName: "N4", fSchool: [there12] });
assert.deepEqual(await air("tblB", there12), { fTitle: "S2", fPeople: [there4] });
assert.equal((await status()).move.waiting, 0);
log = await said();
assert.equal(log.filter((x) => x.method === "POST").length, 2);

// ---- Deleted here: nothing is asked of Airtable, and it stays there
await call("grid_delete", "t1", a, rec(3));
await next();
assert.ok((await said()).every((x) => x.method === "PATCH" || x.method === "POST"));
assert.ok(await air("tblA", rec(3)));

// ---- The compare: the same, though ids and one deletion differ
const compare = async (t = a) => {
  await call("grid_move_check", "t1", t);
  await db.query("update private.grid_moves set check_at = now() where table_id <> $1", [t]);
  await next();
  return (await status(t)).move;
};
let m = await compare();
assert.deepEqual([m.differences, m.check_error, m.sample], [0, null, []]);
assert.equal((await compare(b)).differences, 0);
// Someone still types in Airtable: shown, and not written over.
await db.query("update private.air set fields = fields || '{\"fName\": \"Theirs\"}' where id = $1", [rec(1)]);
await db.query("insert into private.air(tbl, id, fields) values ('tblA', $1, '{}')", [rec(77)]);
m = await compare();
assert.equal(m.differences, 2);
assert.deepEqual(await call("grid_moves", "t1"), [{ table: a, wrong: true }, { table: b, wrong: false }]);
assert.deepEqual(m.sample, [{ rec: rec(1), column: "Name" }, { rec: rec(77), column: "only in Airtable" }]);
await save(rec(1), "fStatus", "selOld");
await next();
assert.equal((await air("tblA", rec(1))).fName, "Theirs");
assert.equal((await cells(a, rec(1)))[F.fName], "N1");
assert.ok((await status()).blocks.some((x) => x.code === "differences"));
await fails(call("grid_move_back", "t1", a, [a, b]), "not_ready");
await db.query("delete from private.air where id = $1", [rec(77)]);
await save(rec(1), "fName", "Theirs");
await next();
assert.equal((await compare()).differences, 0);

// A link to one made and deleted here goes without it; one Airtable has and
// the app doesn't know stays, and so does one in a table that wasn't moved.
const value = (field, p) => scalar(
  "select private.grid_mirror_value(f, $2) from private.grid_fields f where airtable_id = $1", [field, JSON.stringify(p)]);
await call("grid_add", "t1", b, rec(13), { [F.fTitle]: "Gone" });
assert.equal(await value("fSchool", [rec(13)]), null);
await call("grid_delete", "t1", b, rec(13));
assert.deepEqual(await value("fSchool", [rec(13), rec(12), rec(88)]), [there12, rec(88)]);
await db.exec("begin");
await db.query("delete from private.grid_moves where table_id = $1", [b]);
assert.deepEqual(await value("fSchool", [rec(12)]), [rec(12)]);
await db.exec("rollback");

// ---- Trouble
await said();
// No answer to a new record: it's there, so it isn't added again.
await db.exec("insert into private.trouble values (0, 'POST')");
let before = await count("tblA");
await call("grid_add", "t1", a, rec(5), { [F.fName]: "N5" });
await older();
await next();
assert.equal((await said()).filter((x) => x.method === "POST").length, 1);
await db.exec("delete from private.trouble; update private.grid_moves set error = null");
await next();
await next();
assert.equal((await said()).filter((x) => x.method === "POST").length, 0);
assert.equal(await count("tblA"), before + 1);
assert.match(await idOf(a, rec(5)), /^recAIRTABLE/);
assert.equal((await status()).move.waiting, 0);
// No answer, and it isn't there: sent again.
await db.exec("insert into private.trouble values (500, 'POST')");
before = await count("tblA");
await call("grid_add", "t1", a, rec(6), { [F.fName]: "N6" });
await older();
await next();
await db.exec("delete from private.trouble; update private.grid_moves set error = null");
for (let i = 0; i < 3; i++) await next();
assert.equal(await count("tblA"), before + 1);
assert.equal((await status()).move.waiting, 0);
// A run that is stopped forgets what it did, but Airtable has it: it isn't
// added again, not even when it was changed here meanwhile.
const stopped = async () => {
  await db.exec("begin");
  await next();
  // (The stand-in is in the same database: it keeps what it was given.)
  const { rows } = await db.query("select tbl, id, fields, made from private.air");
  await db.exec("rollback");
  for (const x of rows) {
    await db.query("insert into private.air(tbl, id, fields, made) values ($1, $2, $3, $4) on conflict do nothing",
      [x.tbl, x.id, JSON.stringify(x.fields), x.made]);
  }
};
before = await count("tblA");
for (const n of [7, 8, 9]) await call("grid_add", "t1", a, rec(n), { [F.fName]: "N" + n, [F.fStatus]: "selNew" });
await older();
await said();
await stopped();
assert.equal(await count("tblA"), before + 3);
await save(rec(8), "fStatus", "selOld");
await save(rec(9), "fStatus", null);
for (let i = 0; i < 4; i++) await next();
assert.equal((await said()).filter((x) => x.method === "POST").length, 0);
assert.equal(await count("tblA"), before + 3);
for (const [n, st] of [[7, "New"], [8, "Old"], [9, undefined]]) {
  const f = await air("tblA", await idOf(a, rec(n)));
  assert.deepEqual([f.fName, f.fStatus], ["N" + n, st]);
}
assert.equal((await status()).move.waiting, 0);
assert.equal((await compare()).differences, 0);
// Stopped before anything got there: sent when the compare has looked.
await call("grid_add", "t1", a, rec(10), { [F.fName]: "N10" });
await older();
await db.exec("begin");
await next();
await db.exec("rollback");
for (let i = 0; i < 4; i++) await next();
assert.equal(await count("tblA"), before + 4);
assert.equal((await status()).move.waiting, 0);
// One only Airtable has could be it: nothing is added until that's clear.
await db.exec("insert into private.trouble values (500, 'POST')");
await call("grid_add", "t1", a, rec(15), { [F.fName]: "N15" });
await older();
await next();
await db.exec("delete from private.trouble; update private.grid_moves set error = null");
await db.query("insert into private.air(tbl, id, fields) values ('tblA', $1, '{\"fName\": \"Perhaps\"}')", [rec(78)]);
for (let i = 0; i < 3; i++) await next();
assert.equal(await count("tblA"), before + 5);
assert.deepEqual((await status()).move.sample, [{ rec: rec(78), column: "only in Airtable" }]);
await db.query("delete from private.air where id = $1", [rec(78)]);
assert.equal((await compare()).waiting, 1);
await next();
assert.equal(await count("tblA"), before + 5);
assert.equal((await compare()).waiting, 0);
// Busy: it waits, and nothing is lost. Refused: noted with the record.
await said();
await db.exec("insert into private.trouble values (429, 'PATCH')");
await save(rec(1), "fName", "Busy");
await next();
assert.equal((await status()).move.error, "airtable_limit");
await next();
assert.equal((await said()).length, 1);
await db.exec("update private.trouble set status = 422; update private.grid_moves set error = null");
await next();
s = await status();
assert.deepEqual([s.move.error, s.move.waiting, s.move.refused], [null, 1, 1]);
await said();
await next();
assert.deepEqual(await said(), []); // Not every minute.
await db.exec("delete from private.trouble");
await save(rec(1), "fName", "Fine");
await next();
assert.equal((await air("tblA", rec(1))).fName, "Fine");
assert.equal((await status()).move.refused, 0);
// Not after the month.
await db.exec("update private.grid_moves set until = now() - interval '1 minute'");
await save(rec(1), "fName", "Later");
await said();
await next();
assert.deepEqual(await said(), []);
assert.ok(codes(await status()).includes("late"));
await db.exec("update private.grid_moves set until = now() + interval '1 day'");
await next();
assert.ok((await said()).every((x) => ["GET", "PATCH", "POST"].includes(x.method)));

// ---- The backup puts everything back that was there
const kept = await scalar("select id from private.grid_backups where table_id = $1", [a]);
const now = JSON.stringify((await db.query("select rec, cells, deleted_at from private.grid_rows where table_id = $1 order by rec", [a])).rows);
await db.exec("begin");
assert.ok(await scalar("select private.grid_backup_put_back($1)", [kept]) >= 3);
for (const x of (await scalar("select body from private.grid_backups where id = $1", [kept])).rows) assert.deepEqual(await cells(a, x.rec), x.cells);
assert.equal(await scalar("select count(*)::int from private.grid_rows where table_id = $1 and deleted_at is null", [a]), 11);
await db.exec("rollback");
assert.equal(JSON.stringify((await db.query("select rec, cells, deleted_at from private.grid_rows where table_id = $1 order by rec", [a])).rows), now);

// ---- And back: compared first, and what was made here takes Airtable's id
await db.query("insert into private.grid_fields(table_id, name, type) values ($1, 'Ours', 'text')", [a]);
assert.ok(codes(await status()).includes("new_columns"));
await fails(call("grid_move_back", "t1", a, [a, b]), "not_ready");
await db.exec("update private.grid_fields set deleted_at = now() where name = 'Ours'");
assert.deepEqual((await status()).blocks, []);
await fails(call("grid_move_back", "t1", a, [a]), "group_changed");
assert.deepEqual(await call("grid_move_back", "t1", a, [a, b]), { waiting: true });
for (let i = 0; i < 2; i++) await next();
assert.deepEqual(await call("grid_move_back", "t1", a, [a, b]), { done: true });
assert.equal(await cells(a, rec(4)), null);
assert.deepEqual((await cells(a, there4))[F.fSchool], [there12]);
assert.deepEqual((await cells(b, there12))[F.fPeople], [there4]);
assert.ok(await scalar("select count(*) > 0 from private.grid_history where rec = $1", [there4]));
for (const t of [a, b]) {
  const o = await scalar("select private.grid_import($1)", [t]);
  assert.deepEqual([o.differences, o.added, o.deleted, o.changed], [0, 0, 0, 0]);
}
// (Deleted here, and still in Airtable: it's back.)
assert.equal(await scalar("select deleted_at from private.grid_rows where rec = $1", [rec(3)]), null);
assert.equal(await scalar("select count(*)::int from private.grid_moves"), 0);
assert.equal(await scalar("select count(*)::int from private.grid_backups"), 4);
await fails(db.query("set role anon; select * from private.grid_backups"), "multiple|denied");
console.log("grid move: ok");
