import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Making a table in the app: in Airtable first, or only in the app; who may;
// names; copying another table's fields; never a second one when Airtable
// didn't answer; renaming, deleting and sharing it; adding many records.
// Airtable is a stand-in, as in grid_write_back: nothing is asked for real.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create schema vault; create schema net;
create type extensions.http_response as (status int, content_type text, content text);
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text, active boolean default true);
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
create table private.limits(b jsonb);
insert into private.limits values ('{"stop_changes": 1000, "slow": 900, "students_manual": 1000}');
create function private.airtable_budget() returns jsonb language sql as $$ select b from private.limits $$;
create table private.meta(body jsonb);
create table private.air(tbl text, id text, fields jsonb, at timestamptz default clock_timestamp(),
  n int generated always as identity, primary key (tbl, id));
create table private.said(n serial, method text, path text, body jsonb);
create table private.trouble(status int, method text);
create table vault.decrypted_secrets(name text, decrypted_secret text);
create table private.drive_account(id boolean primary key default true, secret_id uuid);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
  language sql as $$ select 1::bigint $$;
create function private.air_answer(p_method text, p_path text, p_body jsonb) returns jsonb language plpgsql as $$
declare
  v_tbl text := split_part(split_part(p_path, '?', 1), '/', 2);
  v_rec text := nullif(split_part(split_part(p_path, '?', 1), '/', 3), '');
  v_since timestamptz := substring(p_path from 'LAST_MODIFIED_TIME\\(\\), ''([^'']+)''')::timestamptz;
  v_out jsonb;
begin
  insert into private.said(method, path, body) values (p_method, p_path, p_body);
  if exists (select 1 from private.trouble where coalesce(method, p_method) = p_method) then
    return jsonb_build_object('status', (select status from private.trouble limit 1));
  end if;
  if p_method = 'POST' and p_path = 'meta/bases/appX/tables' then
    if exists (select 1 from private.meta, jsonb_array_elements(body->'tables') t
                where lower(t->>'name') = lower(p_body->>'name')) then
      return '{"status": 422, "body": {"error": {"type": "DUPLICATE_TABLE_NAME"}}}';
    end if;
    v_out := p_body || jsonb_build_object('id', 'tblNew' || (select max(n) from private.said),
      'views', '[{"id": "viwNew", "name": "Grid view", "type": "grid"}]'::jsonb,
      'fields', (select jsonb_agg(f || jsonb_build_object('id', 'f' || (select max(s.n) from private.said s) || '_' || n)
          || case when f#>'{options,choices}' is null then '{}'::jsonb else jsonb_build_object('options',
               jsonb_build_object('choices', (select jsonb_agg(c || jsonb_build_object('id', 'selNew' || n || '_' || m) order by m)
                 from jsonb_array_elements(f#>'{options,choices}') with ordinality y(c, m)))) end order by n)
        from jsonb_array_elements(p_body->'fields') with ordinality x(f, n)));
    update private.meta set body = jsonb_set(body, '{tables}', (body->'tables') || jsonb_build_array(v_out));
    -- Made, and the answer lost.
    if exists (select 1 from private.trouble where method = 'lost') then return '{"status": 500}'; end if;
    return jsonb_build_object('status', 200, 'body', v_out);
  end if;
  if p_path like 'meta/%' then
    return jsonb_build_object('status', 200, 'body', (select body from private.meta));
  end if;
  if p_method = 'POST' and p_body ? 'records' then
    with put as (
      insert into private.air(tbl, id, fields)
        select v_tbl, 'recMANY' || lpad(((select count(*) from private.air) + n)::text, 10, '0'), r->'fields'
          from jsonb_array_elements(p_body->'records') with ordinality x(r, n) returning id, fields, n)
    select jsonb_build_object('records', jsonb_agg(jsonb_build_object('id', id,
        'createdTime', '2026-05-01T08:00:00.000Z', 'fields', fields) order by n)) into v_out from put;
    return jsonb_build_object('status', 200, 'body', v_out);
  end if;
  if p_method = 'POST' then
    v_rec := 'recAIRTABLE' || lpad((select count(*) from private.air)::text, 6, '0');
    insert into private.air(tbl, id, fields) values (v_tbl, v_rec, p_body->'fields');
  elsif p_method = 'PATCH' then
    update private.air a set at = clock_timestamp(), fields = coalesce((
        select jsonb_object_agg(k, v) from jsonb_each(a.fields || (p_body->'fields')) e(k, v)
         where v not in ('null', '[]', 'false', '""')), '{}')
     where tbl = v_tbl and id = v_rec;
  end if;
  if v_rec is null then
    select jsonb_build_object('records', coalesce(jsonb_agg(jsonb_build_object('id', id,
        'createdTime', '2026-05-01T08:00:00.000Z', 'fields', fields) order by n), '[]')) into v_out
      from private.air where tbl = v_tbl and (v_since is null or at > v_since);
  else
    select jsonb_build_object('id', id, 'createdTime', '2026-05-01T08:00:00.000Z', 'fields', fields)
      into v_out from private.air where tbl = v_tbl and id = v_rec;
    if v_out is null then return '{"status": 404}'; end if;
  end if;
  return jsonb_build_object('status', 200, 'body', v_out);
end $$;
create function private.airtable_get(p_path text) returns jsonb language sql as
  $$ select private.air_answer('GET', p_path, null) $$;
insert into private.app_users(id, full_name, role) values
  (1, 'Ada', 'admin'), (2, 'Eda', 'team'), (3, 'Tom', 'team'), (4, 'Dee', 'director'),
  (5, 'Ned', 'team'), (6, 'Kit', 'admin_team');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back", "20270113090000_grid_field_add",
  "20270117090000_grid_table_make", "20270117090000_grid_table_make",
  "20270121090000_grid_table_tabs", "20270121090000_grid_table_tabs"]) await db.exec(sql(m));

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
// The real one can't ask for anything else, a delete above all.
for (const m of ["DELETE", "PUT", null]) {
  await assert.rejects(db.query("select private.grid_call($1, 'appX/tblA/rec1')", [m]), /bad_method/);
}
await assert.rejects(db.query("select private.grid_call('GET', 'x')"), /no_airtable_token/);
await db.exec(`create or replace function private.grid_call(p_method text, p_path text, p_body jsonb default null)
  returns jsonb language plpgsql security definer set search_path = '' as $$
  begin
    insert into private.airtable_calls(month) values (date_trunc('month', now() at time zone 'Africa/Nairobi')::date);
    return private.air_answer(p_method, p_path, p_body);
  end $$;`);

const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const said = async () => {
  const { rows } = await db.query("select method, path, body from private.said order by n");
  await db.exec("delete from private.said");
  return rows;
};

// ---- What is there: Clients (Tom manages it, Eda edits), a table that isn't
// copied, and one nobody but admins sees
await db.query("insert into private.meta values ($1)", [JSON.stringify({ tables: [
  { id: "tblA", name: "Clients", views: [{ id: "viwA", type: "grid" }], fields: [
    { id: "fName", name: "Name", type: "singleLineText" },
    { id: "fStatus", name: "Status", type: "singleSelect", options: { choices: [
      { id: "selN", name: "New", color: "blueLight2" }, { id: "selD", name: "Done", color: "greenLight2" }] } },
    { id: "fNone", name: "Unused", type: "singleSelect", options: { choices: [] } },
    { id: "fSum", name: "Amount", type: "currency", options: { symbol: "$", precision: 2 } },
    { id: "fAi", name: "Summary", type: "aiText" },
    { id: "fPeer", name: "Peer", type: "multipleRecordLinks", options: { linkedTableId: "tblA", inverseLinkFieldId: "fPeer" } },
    { id: "fSecret", name: "Account no", type: "singleLineText" },
  ] },
  { id: "tblS", name: "Quiet list", views: [], fields: [{ id: "fQ", name: "Name", type: "singleLineText" }] },
  { id: "tblP", name: "PASSWORD things", views: [], fields: [{ id: "fP", name: "Name", type: "singleLineText" }] },
] })]);
await db.query("insert into private.air(tbl, id, fields) values ('tblA', $1, '{\"fName\":\"Ellis\",\"fSecret\":\"77\"}')", [rec(1)]);
await scalar("select private.grid_import_schema(array['tblA'])");
const a = await scalar("select id from private.grid_tables where airtable_id = 'tblA'");
assert.equal((await scalar("select private.grid_import($1)", [a])).differences, 0);
await db.query("insert into private.grid_access(table_id, user_id, level) values ($1, 2, 2), ($1, 3, 3), ($1, 4, 3)", [a]);
await said();
let refs = 0;
const ref = () => "ref" + String(++refs).padStart(13, "0");
const blank = [{ name: "Name", type: "text" }, { name: "Status", type: "choice", choices: [{ name: "To do", color: "blueLight2" }, { name: "Done", color: "" }] },
  { name: "Due", type: "date" }, { name: "Fee", type: "money", precision: 0, currency: "KSh" }];
const make = (who, p) => call("grid_table_make", who, { ref: ref(), fields: blank, ...p });
const tables = () => scalar("select count(*)::int from private.grid_tables");
const table = (id) => db.query("select * from private.grid_tables where id = $1", [id]).then((r) => r.rows[0]);
const mine = async (who) => await call("grid_tables_mine", who);
const old = (who) => db.query("update private.grid_tables set created_at = now() - interval '2 days' where created_by = $1", [who]);

// ---- Who may
assert.equal((await mine("t1")).make, true);
assert.equal((await mine("t2")).make, true);
assert.equal((await mine("t4")).make, false); // A director views.
assert.equal((await mine("t5")).make, false); // No Tables page.
for (const who of ["t4", "t5"]) await fails(make(who, { name: "Mine" }), "not_allowed");
await db.exec("update private.app_users set active = false where id = 2");
await fails(make("t2", { name: "Mine" }), "not_allowed");
await db.exec("update private.app_users set active = true where id = 2");

// ---- Names, and what is refused before Airtable is asked
for (const [name, code] of [["  ", "bad_name"], ["x".repeat(81), "bad_name"], ["a\u0007b", "bad_name"], [" clients ", "table_name_taken"],
  ["Password list", "name_not_allowed"]]) {
  await fails(make("t2", { name }), code);
}
for (const [p, code] of [
  [{ fields: [] }, "bad_value"], [{ fields: null }, "bad_value"], [{ ref: "short" }, "bad_value"],
  [{ fields: [{ name: "N", type: "date" }] }, "first_column"],
  [{ fields: [{ name: "N", type: "text", sensitive: true }] }, "first_column"],
  [{ fields: [{ name: "N", type: "text" }, { name: " ", type: "text" }] }, "bad_field_name"],
  [{ fields: [{ name: "N", type: "text" }, { name: "n ", type: "date" }] }, "name_taken"],
  [{ fields: [{ name: "N", type: "text" }, { name: "L", type: "links", table: Number(a) }] }, "bad_type"],
  [{ fields: [{ name: "N", type: "text" }, { name: "C", type: "choice", choices: [] }] }, "no_choices"],
  [{ fields: [{ name: "N", type: "text" }, { name: "C", type: "choice", choices: [{ name: "A" }, { name: "a " }] }] }, "bad_choices"],
  [{ fields: [{ name: "N", type: "text" }, { name: "C", type: "magic" }] }, "bad_type"],
  [{ copy_of: 999, fields: undefined }, "unknown_table"],
]) await fails(make("t2", { name: "Fresh", ...p }), code);
assert.deepEqual(await said(), []);
// One that's only in Airtable, or that they don't see: nothing is said about it.
await fails(make("t2", { name: "quiet  LIST" }), "name_not_allowed");
const hidden = await call("grid_table_save", "t1", { name: "Admins only" });
await fails(make("t2", { name: "admins only" }), "name_not_allowed");
await fails(make("t1", { name: "admins only" }), "table_name_taken");
let n = await tables();

// ---- Made in Airtable, and kept as it answered
const first = ref();
const got = await make("t2", { name: "  Site   visits ", ref: first });
assert.equal(got.source, "airtable");
let log = await said();
assert.deepEqual(log.map((x) => [x.method, x.path]), [["GET", "meta/bases/appX/tables"], ["POST", "meta/bases/appX/tables"]]);
assert.equal(log[1].body.name, "Site visits");
assert.match(log[1].body.description, new RegExp(first));
assert.deepEqual(log[1].body.fields.map((f) => f.type), ["singleLineText", "singleSelect", "date", "currency"]);
const v = await table(got.table);
assert.equal(v.airtable_view, "viwNew");
assert.equal(Number(v.created_by), 2);
let seen = await call("grid_read", "t2", got.table);
assert.deepEqual([seen.level, seen.source, seen.fields.map((f) => f.name)], [3, "airtable", ["Name", "Status", "Due", "Fee"]]);
const status = seen.fields[1].options.choices;
assert.deepEqual(status.map((c) => c.name), ["To do", "Done"]);
// Only for its maker and admins.
assert.equal((await call("grid_list", "t3")).some((t) => t.id === got.table), false);
await fails(call("grid_read", "t3", got.table), "unknown_table");
assert.equal((await call("grid_list", "t1")).some((t) => t.id === got.table), true);
// Sent twice: the same one, and Airtable isn't asked. Not with someone else's.
assert.equal((await make("t2", { name: "Site visits", ref: first })).table, got.table);
await fails(make("t3", { name: "Other", ref: first }), "bad_value");
assert.deepEqual(await said(), []);
assert.equal(await tables(), n + 1);
// The nightly copy finds nothing new in it, and leaves it.
await scalar("select private.grid_import_schema()");
assert.equal((await call("grid_read", "t2", got.table)).stamp, seen.stamp);
assert.equal((await scalar("select private.grid_import($1)", [got.table])).differences, 0);
assert.equal(await tables(), n + 1);

// ---- Several records at once
await said();
const cells = (name, s) => ({ rec: rec(500 + ++refs), cells: { [seen.fields[0].id]: name, [seen.fields[1].id]: s ?? null } });
assert.equal(await call("grid_rows_add", "t2", got.table, [cells("Devon", status[0].id), cells("Tori"), cells("Jem", status[1].id)]), 3);
log = await said();
assert.equal(log.length, 1);
assert.equal(log[0].body.records.length, 3);
seen = await call("grid_read", "t2", got.table);
assert.deepEqual(seen.rows.map((r) => r.cells[seen.fields[0].id]), ["Devon", "Tori", "Jem"]);
assert.equal(seen.rows[2].cells[seen.fields[1].id], status[1].id);
await fails(call("grid_rows_add", "t2", got.table, Array.from({ length: 11 }, () => cells("X"))), "bad_value");
await fails(call("grid_rows_add", "t2", got.table, [cells("X", "selNope")]), "unknown_choice");
await fails(call("grid_rows_add", "t2", got.table, [{ rec: rec(1) }]), "bad_value");
await fails(call("grid_rows_add", "t3", got.table, [cells("X")]), "unknown_table");
assert.deepEqual(await said(), []);

// ---- Airtable refuses: nothing is kept, and only in the app still works
n = await tables();
for (const [status, code] of [[403, "airtable_table_denied"], [404, "airtable_table_denied"], [422, "airtable_table_refused"], [429, "airtable_limit"]]) {
  await db.query("insert into private.trouble values ($1, 'POST')", [status]);
  await fails(make("t2", { name: "Errands" }), code);
  await db.exec("delete from private.trouble");
}
await db.exec("insert into private.trouble values (401, 'GET')");
await fails(make("t2", { name: "Errands" }), "airtable_table_denied");
await db.exec("delete from private.trouble; update private.limits set b = b || '{\"students_manual\": 0}'");
await fails(make("t2", { name: "Errands" }), "airtable_budget");
assert.equal(await tables(), n);
await said();
const app = await make("t2", { name: "Errands", where: "app" });
await db.exec("update private.limits set b = b || '{\"students_manual\": 1000}'");
assert.equal(app.source, "app");
let own = await call("grid_read", "t2", app.table);
assert.deepEqual([own.level, own.source], [3, "app"]);
assert.deepEqual(own.fields.map((f) => [f.name, f.type]), [["Name", "text"], ["Status", "choice"], ["Due", "date"], ["Fee", "money"]]);
assert.deepEqual(own.fields[3].options, { currency: "KSh", precision: 0 });
assert.match(own.fields[1].options.choices[0].id, /^sel[0-9a-f]{14}$/);
const done = own.fields[1].options.choices[1].id;
const row = { rec: rec(900), cells: { [own.fields[0].id]: "Post office", [own.fields[1].id]: done } };
assert.equal(await call("grid_rows_add", "t2", app.table, [row]), 1);
assert.equal(await call("grid_rows_add", "t2", app.table, [row]), 1); // Sent twice.
await call("grid_save", "t2", app.table, rec(900), { [own.fields[0].id]: { from: "Post office", to: "Bank" } });
await call("grid_field_add", "t2", app.table, { name: "Note", type: "text" });
assert.deepEqual(await said(), []);
// The nightly job doesn't touch it.
await scalar("select private.grid_import_schema()");
await scalar("select private.grid_import_next()");
assert.equal((await scalar("select private.grid_import($1)", [app.table])).error, "table_not_airtable");
own = await call("grid_read", "t2", app.table);
assert.deepEqual([own.source, own.rows.length, own.fields.length], ["app", 1, 5]);
assert.equal((await call("grid_import_status", "t1")).some((s) => s.table === app.table), false);

// ---- Another table's fields, as far as they are seen
const copy = async (who, name, where) => {
  const out = await make(who, { name, where, copy_of: Number(a), fields: undefined });
  return [out, (await call("grid_read", "t1", out.table))];
};
await old(2);
const [out2, copy2] = await copy("t2", "Clients two", "app");
assert.deepEqual(copy2.fields.map((f) => f.name), ["Name", "Status", "Amount", "Summary"]);
assert.deepEqual(copy2.rows, []);
// Links and an empty select aren't copied; what was kept from Eda isn't mentioned.
assert.deepEqual(out2.left_out, ["Unused", "Peer"]);
const [, copy3] = await copy("t3", "Clients three", "airtable");
assert.deepEqual(copy3.fields.map((f) => [f.name, f.sensitive]).slice(-2), [["Summary", false], ["Account no", true]]);
assert.equal(copy3.fields[3].type, "long_text");
await fails(make("t2", { name: "Sneaky", copy_of: Number(hidden), fields: undefined }), "unknown_table");

// ---- Airtable didn't answer. It isn't there: asked again, it is made once
await said();
await db.exec("insert into private.trouble values (500, 'POST')");
const lost = ref();
assert.deepEqual(await make("t2", { name: "Lost one", ref: lost }), { unsure: true });
await db.exec("delete from private.trouble");
// Nobody else can take the name meanwhile, and it isn't sent at once again.
await fails(make("t3", { name: "lost ONE" }), "name_not_allowed");
await said();
assert.deepEqual(await make("t2", { name: "Lost one", ref: lost }), { unsure: true });
assert.deepEqual((await said()).map((x) => x.method), ["GET"]);
const later = () => db.exec("update private.grid_tables_expected set at = at - interval '1 minute'");
await later();
const back = await make("t2", { name: "Lost one", ref: lost });
assert.equal(back.source, "airtable");
assert.deepEqual((await said()).map((x) => x.method), ["GET", "POST"]);
// It is there: found, never made twice. In another window too, or when only
// the app was asked for.
await old(2);
await db.exec("insert into private.trouble values (500, 'lost')");
for (const [name, again] of [["Lost two", {}], ["Lost three", { ref: ref() }], ["Lost four", { where: "app" }]]) {
  const r = ref();
  assert.deepEqual(await make("t2", { name, ref: r, fields: [...blank, { name: "Pay", type: "text", sensitive: true }] }), { unsure: true });
  n = await tables();
  await said();
  const found = await make("t2", { name, ref: r, ...again });
  assert.equal(found.source, "airtable");
  assert.deepEqual((await said()).map((x) => x.method), ["GET"]);
  assert.equal(await tables(), n + 1);
  assert.equal((await call("grid_read", "t2", found.table)).fields[4].sensitive, true);
  assert.equal((await make("t2", { name, ref: r })).table, found.table);
}
// The database gave up waiting, so not even that was noted.
await old(2);
const gone = ref();
await make("t2", { name: "Lost five", ref: gone });
await db.exec("delete from private.grid_tables_expected");
assert.equal((await make("t2", { name: "Lost five", ref: gone })).source, "airtable");
// Nobody asked again: the next reading takes it in, once, and for its maker.
await make("t2", { name: "Lost six" });
await db.exec("delete from private.trouble");
n = await tables();
// Someone may have added a field there meanwhile.
await db.exec(`update private.meta set body = jsonb_set(body, '{tables}', (select jsonb_agg(case when t->>'name' = 'Lost six'
  then jsonb_set(t, '{fields}', (t->'fields') || '[{"id": "fMore", "name": "More", "type": "number", "options": {"precision": 1}}]') else t end)
  from jsonb_array_elements(body->'tables') t))`);
await scalar("select private.grid_import_schema()");
await scalar("select private.grid_import_schema()");
assert.equal(await tables(), n + 1);
const six = (await call("grid_list", "t2")).find((t) => t.name === "Lost six");
assert.equal(six.level, 3);
assert.equal(await scalar("select wanted_at is not null from private.grid_imports where table_id = $1", [six.id]), true);
assert.equal(await scalar("select count(*)::int from private.grid_tables_expected"), 0);
// One that never came is forgotten in time.
await old(2);
await db.exec("insert into private.trouble values (500, 'POST')");
await make("t2", { name: "Never" });
await db.exec("delete from private.trouble; update private.grid_tables_expected set at = now() - interval '8 days'");
await scalar("select private.grid_import_schema()");
assert.equal(await scalar("select count(*)::int from private.grid_tables_expected"), 0);

// ---- Not without end
await db.exec("delete from private.grid_tables where created_by = 3");
await db.query("update private.meta set body = jsonb_set(body, '{tables}', (select jsonb_agg(t) from jsonb_array_elements(body->'tables') t where t->>'name' <> 'Clients three'))");
for (let i = 1; i <= 5; i++) await make("t3", { name: "T" + i, where: "app" });
await fails(make("t3", { name: "T6", where: "app" }), "too_many_tables");
await fails(make("t3", { name: "T6" }), "too_many_tables");

// ---- Renaming and deleting: what is only in the app, by who manages it
const t1 = (await call("grid_list", "t3")).find((t) => t.name === "T1").id;
await call("grid_access_set", "t3", t1, [{ user: 3, level: 3 }, { user: 2, level: 2 }]);
await call("grid_table_save", "t3", { id: t1, name: " Post " });
assert.equal((await table(t1)).name, "Post");
for (const [name, code] of [["t2", "table_name_taken"], ["Admins only", "name_not_allowed"], ["Passwords", "name_not_allowed"], ["", "bad_name"]]) {
  await fails(call("grid_table_save", "t3", { id: t1, name }), code);
}
await fails(call("grid_table_save", "t2", { id: t1, name: "X" }), "not_allowed");
await fails(call("grid_table_save", "t2", { id: t1, archived: true }), "not_allowed");
for (const p of [{ name: "X" }, { archived: true }]) {
  for (const who of ["t1", "t3"]) await fails(call("grid_table_save", who, { id: a, ...p }), "table_read_only");
}
const about = (m, id) => m.tables.find((t) => t.id === id);
assert.deepEqual([about(await mine("t3"), t1).change, about(await mine("t3"), a).change], [true, false]);
await call("grid_table_save", "t3", { id: t1, archived: true });
assert.equal((await call("grid_list", "t2")).some((t) => t.id === t1), false);
await fails(call("grid_read", "t2", t1), "unknown_table");
await fails(call("grid_table_save", "t3", { id: t1, archived: false }), "not_allowed");
assert.ok(about(await mine("t1"), t1).deleted_at);
// Its name was given to another meanwhile.
await call("grid_table_save", "t1", { name: "Post" });
await fails(call("grid_table_save", "t1", { id: t1, archived: false }), "table_name_taken");
await call("grid_table_save", "t1", { id: t1, name: "Post two", archived: false });
assert.equal((await call("grid_list", "t2")).some((t) => t.id === t1), true);

// ---- Sharing: whoever made it, to view and edit
assert.deepEqual([about(await mine("t3"), t1).share, about(await mine("t3"), a).share], [true, false]);
await fails(call("grid_access_read", "t3", a), "not_allowed");
await fails(call("grid_access_set", "t3", a, []), "not_allowed");
await fails(call("grid_access_read", "t2", t1), "not_allowed");
assert.equal((await call("grid_access_read", "t3", t1)).rules.length, 2);
await fails(call("grid_access_set", "t3", t1, [{ user: 3, level: 3 }, { user: 2, level: 3 }]), "manage_by_admin");
await fails(call("grid_access_set", "t3", t1, [{ user: 2, level: 2 }]), "manage_by_admin");
await call("grid_access_set", "t3", t1, [{ user: 3, level: 3 }, { everyone: true, level: 1 }]);
assert.equal((await call("grid_read", "t5", t1)).level, 1);
// An admin may, and what they set stays.
await call("grid_access_set", "t1", t1, [{ user: 3, level: 2 }, { user: 2, level: 3 }]);
await fails(call("grid_access_set", "t3", t1, [{ user: 2, level: 3 }]), "not_allowed");
assert.equal((await mine("t3")).tables.some((t) => t.id === t1), false);
await fails(call("grid_access_set", "t2", t1, [{ user: 2, level: 3 }]), "not_allowed"); // Managing isn't making.

// ---- Renamed or deleted in Airtable
const inAir = (expr) => db.exec(`update private.meta set body = jsonb_set(body, '{tables}', ${expr})`);
const named = (name) => inAir(`(select jsonb_agg(case when t->>'id' = 'tblA' then t || '{"name": "${name}"}' else t end) from jsonb_array_elements(body->'tables') t)`);
await named("My passwords");
await scalar("select private.grid_import_schema()");
assert.equal((await table(a)).name, "Clients");
await named("post TWO"); // One here is called that.
await scalar("select private.grid_import_schema()");
assert.equal((await table(a)).name, "Clients");
await named("Clients 2027");
await scalar("select private.grid_import_schema()");
assert.equal((await table(a)).name, "Clients 2027");
await named("Clients");
await scalar("select private.grid_import_schema()");
const all = await scalar("select body->'tables' from private.meta");
await db.query("update private.meta set body = jsonb_set(body, '{tables}', '[]')");
await scalar("select private.grid_import_schema()"); // An empty answer says nothing.
assert.equal((await table(a)).airtable_gone, false);
await db.query("update private.meta set body = jsonb_set(body, '{tables}', $1)", [JSON.stringify(all.filter((t) => t.id !== "tblA"))]);
await scalar("select private.grid_import_schema()");
assert.equal((await table(a)).airtable_gone, true);
assert.equal(about(await mine("t1"), a).change, true);
await call("grid_table_save", "t1", { id: a, archived: true });
assert.ok((await table(a)).archived_at);
await call("grid_table_save", "t1", { id: a, archived: false });
await db.query("update private.meta set body = jsonb_set(body, '{tables}', $1)", [JSON.stringify(all)]);
await scalar("select private.grid_import_schema()");
assert.equal((await table(a)).airtable_gone, false);
await fails(call("grid_table_save", "t1", { id: a, name: "X" }), "table_read_only");

// ---- The tabs: what a table is for, hiding it, and their order
{
const listed = async (w, id) => (await call("grid_list", w)).find((t) => t.id === id);
const describe = async (text) => {
  await db.query("update private.meta set body = jsonb_set(body, '{tables}', (select jsonb_agg(case when t->>'id' = 'tblA' then t || jsonb_build_object('description', $1::text) else t end) from jsonb_array_elements(body->'tables') t))", [text]);
  await scalar("select private.grid_import_schema()");
  return (await listed("t1", a)).description;
};
assert.equal((await listed("t1", a)).description, "");
assert.equal(await describe(" Everyone we work for "), "Everyone we work for");
assert.equal(await describe("Made in the S&A Hub app (ref abcDEF0123456789)."), "", "the reference isn't shown");
assert.equal(await describe("x".repeat(3000)), "x".repeat(1000));
assert.equal(await describe(null), "");
await fails(call("grid_table_save", "t1", { id: a, description: "Mine" }), "table_read_only");
const own = await call("grid_table_save", "t1", { name: "Own list" });
await call("grid_access_set", "t1", own, [{ user: 3, level: 3 }, { user: 2, level: 2 }]);
await call("grid_table_save", "t3", { id: own, description: " What to buy " });
assert.equal((await listed("t2", own)).description, "What to buy");
await fails(call("grid_table_save", "t2", { id: own, description: "No" }), "not_allowed");
assert.equal((await listed("t1", own)).name, "Own list", "the name stays");
// Hidden for everyone, by an admin only, Airtable's too; it still opens.
for (const w of ["t2", "t3", "t6"]) await fails(call("grid_table_save", w, { id: own, hidden: true }), "not_allowed|unknown_table");
assert.equal((await listed("t2", own)).hidden, false);
for (const id of [own, a]) {
  await call("grid_table_save", "t1", { id, hidden: true });
  assert.equal((await listed("t1", id)).hidden, true);
}
assert.equal((await listed("t2", own)).hidden, true);
assert.equal((await call("grid_read", "t2", own)).level, 2);
await call("grid_table_save", "t3", { id: own, description: "" });
assert.equal((await listed("t2", own)).hidden, true, "stays as it was");
await scalar("select private.grid_import_schema()");
assert.equal((await listed("t1", a)).hidden, true, "the copy leaves it");
await call("grid_table_save", "t1", { id: a, hidden: false });
// The order, for everyone; those not named come after, as they were.
const order = async (w = "t1") => (await call("grid_list", w)).map((t) => t.id);
const before = await order();
await call("grid_tables_order", "t1", [own, a, 999999, "x", own]);
assert.deepEqual(await order(), [own, a, ...before.filter((id) => id !== own && id !== a)]);
for (const w of ["t3", "t6"]) await fails(call("grid_tables_order", w, [a]), "not_allowed");
await fails(call("grid_tables_order", "t1", { a: 1 }), "bad_value");
await call("grid_tables_order", "t1", before);
assert.deepEqual(await order(), before);
assert.equal(await scalar("select has_function_privilege('anon', 'public.grid_tables_order(text,jsonb)', 'execute')"), true);
const last = await call("grid_table_save", "t1", { name: "Newest" });
assert.equal((await order()).at(-1), last);
}

// ---- One taken in is copied with the next minute, not the same
await db.query("update private.meta set body = jsonb_set(body, '{tables}', (body->'tables') || $1::jsonb)", [JSON.stringify([
  { id: "tblNew", name: "Lost seven", description: "seven", views: [], fields: [{ id: "fN", name: "Name", type: "singleLineText" }] }])]);
await db.query("insert into private.grid_tables_expected(ref, user_id, name, fields) values ('seven', 2, 'Lost seven', $1)", [JSON.stringify([{ name: "Name", type: "text" }])]);
await db.exec("update private.grid_import_state set schema_at = null; update private.grid_imports set wanted_at = now()");
assert.deepEqual(await scalar("select private.grid_import_next()"), { added: 1 });
assert.ok((await scalar("select private.grid_import_next()")).table);

// ---- What's in Airtable was only ever read, or added to
assert.equal(await scalar("select count(*)::int from private.meta, jsonb_array_elements(body->'tables') t where t->>'id' in ('tblA', 'tblS', 'tblP')"), 3);
for (const f of ["grid_table_make(text,jsonb)", "grid_tables_mine(text)", "grid_rows_add(text,bigint,jsonb)", "grid_table_save(text,jsonb)"]) {
  assert.equal(await scalar(`select has_function_privilege('anon', 'public.${f}', 'execute')`), true);
}
for (const role of ["anon", "authenticated"]) {
  assert.equal(await scalar(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'private' and p.proname like 'grid%' and has_function_privilege('${role}', p.oid, 'execute')`), 0);
  assert.equal(await scalar(`select has_table_privilege('${role}', 'private.grid_tables_expected', 'select')`), false);
}
assert.equal(await scalar("select count(*)::int from pg_proc p where (proname like 'grid_table%' or proname like 'grid_access%' or proname like 'grid_may_%' or proname in ('grid_rows_add', 'grid_new_fields', 'grid_app_only', 'grid_import_schema', 'grid_import_next')) and not (prosecdef and coalesce(proconfig::text, '') like '%search_path=%')"), 0);
console.log("grid_table_make: all passed");
