import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Adding a field to a table Airtable is in charge of: made there first, kept
// as Airtable answers, only for those who manage the table, and nothing is
// kept when Airtable refuses. Airtable is a stand-in, as in grid_write_back.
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
  if p_method = 'POST' and p_path like 'meta/%' then
    -- meta/bases/appX/tables/tblA/fields: at the end, with ids of its own.
    v_out := p_body || jsonb_build_object('id', 'fNew' || (select max(n) from private.said));
    if p_body#>'{options,choices}' is not null then
      v_out := jsonb_set(v_out, '{options,choices}', (
        select jsonb_agg(c || jsonb_build_object('id', 'selNew' || n) order by n)
          from jsonb_array_elements(p_body#>'{options,choices}') with ordinality x(c, n)));
    end if;
    if p_body->>'type' = 'multipleRecordLinks' then
      v_out := jsonb_set(v_out, '{options,inverseLinkFieldId}', '"fBack"');
      update private.meta set body = jsonb_set(body, '{tables}', (
        select jsonb_agg(case when t->>'id' = p_body#>>'{options,linkedTableId}'
            then jsonb_set(t, '{fields}', (t->'fields') || jsonb_build_object('id', 'fBack',
              'name', 'Back', 'type', 'multipleRecordLinks', 'options', jsonb_build_object(
                'linkedTableId', split_part(p_path, '/', 5), 'inverseLinkFieldId', v_out->>'id')))
            else t end order by n) from jsonb_array_elements(body->'tables') with ordinality x(t, n)));
    end if;
    update private.meta set body = jsonb_set(body, '{tables}', (
      select jsonb_agg(case when t->>'id' = split_part(p_path, '/', 5)
          then jsonb_set(t, '{fields}', (t->'fields') || v_out) else t end order by n)
        from jsonb_array_elements(body->'tables') with ordinality x(t, n)));
    return jsonb_build_object('status', 200, 'body', v_out);
  end if;
  if p_path like 'meta/%' then
    return jsonb_build_object('status', 200, 'body', (select body from private.meta));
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
  (1, 'Ada', 'admin'), (2, 'Eve', 'team'), (3, 'Tom', 'team'), (4, 'Dee', 'director');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back", "20270113090000_grid_field_add", "20270113090000_grid_field_add"]) await db.exec(sql(m));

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
  const { rows } = await db.query("select method, body from private.said order by n");
  await db.exec("delete from private.said");
  return rows;
};

// ---- Two tables that link to each other
const choices = (...names) => ({ choices: names.map((n) => ({ id: "sel" + n.replace(" ", ""), name: n, color: "blueLight2" })) });
const meta = (...statuses) => JSON.stringify({ tables: [
  { id: "tblA", name: "Clients", views: [{ id: "viwA", type: "grid" }], fields: [
    { id: "fName", name: "Name", type: "singleLineText" },
    { id: "fStatus", name: "Status", type: "singleSelect", options: choices(...statuses) },
    { id: "fTags", name: "Tags", type: "multipleSelects", options: choices("Red", "Green") },
    { id: "fPaid", name: "Paid", type: "checkbox" },
    { id: "fDay", name: "Day", type: "date" },
    { id: "fWhen", name: "When", type: "dateTime" },
    { id: "fSum", name: "Amount", type: "currency", options: { symbol: "$", precision: 2 } },
    { id: "fAi", name: "Summary", type: "aiText" },
    { id: "fWho", name: "Helper", type: "singleCollaborator" },
    { id: "fFiles", name: "Papers", type: "multipleAttachments" },
    { id: "fSchool", name: "School", type: "multipleRecordLinks", options: { linkedTableId: "tblB", inverseLinkFieldId: "fPeople" } },
    { id: "fSecret", name: "Account no", type: "singleLineText" },
  ] },
  { id: "tblB", name: "Schools", views: [{ id: "viwB", type: "grid" }], fields: [
    { id: "fTitle", name: "Title", type: "singleLineText" },
    { id: "fPeople", name: "Students", type: "multipleRecordLinks", options: { linkedTableId: "tblA", inverseLinkFieldId: "fSchool" } },
  ] },
] });
await db.query("insert into private.meta values ($1)", [meta("New", "On hold")]);
for (const n of [1, 2, 3]) {
  await db.query("insert into private.air(tbl, id, fields) values ('tblA', $1, $2)",
    [rec(n), JSON.stringify({ fName: "N" + n, fStatus: "New", fAi: { state: "generated", value: "Sum" }, fSecret: "77" })]);
}
await db.query("insert into private.air(tbl, id, fields) values ('tblB', $1, '{\"fTitle\":\"S1\"}')", [rec(11)]);
await scalar("select private.grid_import_schema(array['tblA', 'tblB'])");
const [a, b] = [await scalar("select id from private.grid_tables where airtable_id = 'tblA'"),
  await scalar("select id from private.grid_tables where airtable_id = 'tblB'")];
for (const t of [a, b]) assert.equal((await scalar("select private.grid_import($1)", [t])).differences, 0);
const own = await scalar("insert into private.grid_tables(name, source) values ('Own', 'app') returning id");
await db.query("insert into private.grid_fields(table_id, name, type) values ($1, 'Name', 'text')", [own]);
await db.query("insert into private.grid_access(table_id, user_id, level) values ($1, 2, 2), ($1, 3, 3)", [a]);
const count = () => scalar("select count(*)::int from private.grid_fields");
const field = (id) => db.query("select * from private.grid_fields where id = $1", [id]).then((r) => r.rows[0]);
await said();

// ---- Every kind is made in Airtable, and kept as it answered
const kinds = [
  [{ name: " Note ", type: "text" }, { name: "Note", type: "singleLineText" }],
  [{ name: "Long", type: "long_text" }, { type: "multilineText" }],
  [{ name: "Count", type: "number", precision: 1 }, { type: "number", options: { precision: 1 } }],
  [{ name: "Fee", type: "money", precision: 2, currency: "KSh" }, { type: "currency", options: { precision: 2, symbol: "KSh" } }],
  [{ name: "Due", type: "date" }, { type: "date", options: { dateFormat: { name: "friendly" } } }],
  [{ name: "At", type: "datetime" }, { type: "dateTime" }],
  [{ name: "Done", type: "checkbox" }, { type: "checkbox" }],
  [{ name: "Intake", type: "choice", choices: [{ id: null, name: " May ", color: "blueLight2" }, { name: "Sept", color: "" }] },
    { type: "singleSelect", options: { choices: [{ name: "May", color: "blueLight2" }, { name: "Sept" }] } }],
  [{ name: "Marks", type: "choices", choices: [{ name: "A", color: "redLight2" }] }, { type: "multipleSelects" }],
  [{ name: "Mail", type: "email" }, { type: "email" }],
  [{ name: "Tel", type: "phone" }, { type: "phoneNumber" }],
  [{ name: "Scans", type: "files" }, { type: "multipleAttachments" }],
];
for (const [p, want] of kinds) {
  const id = await call("grid_field_add", "t1", a, p);
  const log = await said();
  assert.deepEqual(log.map((x) => x.method), ["POST"]);
  for (const [k, v] of Object.entries(want)) assert.deepEqual(log[0].body[k], v, p.name);
  const f = await field(id);
  assert.equal(f.name, p.name.trim());
  assert.equal(f.type, p.type);
  assert.equal(f.sensitive, false);
  assert.match(f.airtable_id, /^fNew/);
  assert.equal(await scalar("select private.grid_locked(f) from private.grid_fields f where id = $1", [id]), p.type === "files");
}
// Last in the table, and the next reading of the columns changes nothing.
const seen = await call("grid_read", "t1", a);
assert.deepEqual(seen.fields.slice(-3).map((f) => f.name), ["Mail", "Tel", "Scans"]);
await scalar("select private.grid_import_schema()");
assert.equal((await call("grid_read", "t1", a)).stamp, seen.stamp);
// An option made with it can be used at once.
const intake = seen.fields.find((f) => f.name === "Intake");
await said();
const out = await call("grid_save", "t1", a, rec(1), { [intake.id]: { from: null, to: intake.options.choices[1].id } });
assert.equal(out.row.cells[intake.id], intake.options.choices[1].id);
assert.equal(Object.values((await said())[1].body.fields)[0], "Sept");

// ---- A link: the other table's end is there too
// Tom manages this table, and may only look at the other: it isn't his to change.
await db.query("insert into private.grid_access(table_id, user_id, level) values ($1, 3, 1)", [b]);
await fails(call("grid_field_add", "t3", a, { name: "College", type: "links", table: Number(b) }), "not_allowed");
const link = await field(await call("grid_field_add", "t1", a, { name: "College", type: "links", table: Number(b), sensitive: true }));
// The columns are read again by the next minute's job.
assert.equal(await scalar("select schema_at from private.grid_import_state where id = 1"), null);
await scalar("select private.grid_import_schema()");
assert.equal(link.options.table, Number(b));
assert.equal(link.options.inverse, "fBack");
assert.equal(link.sensitive, true);
const back = await scalar("select options from private.grid_fields where airtable_id = 'fBack'");
assert.equal(back.table, Number(a));

// ---- Who may, and what is refused before Airtable is asked
await said();
let n = await count();
for (const [who, p, code] of [
  ["t2", { name: "X", type: "text" }, "not_allowed"],
  ["t4", { name: "X", type: "text" }, "unknown_table|not_allowed"],
  ["t1", { name: "  ", type: "text" }, "bad_name"],
  ["t1", { name: "note", type: "text" }, "name_taken"],
  ["t1", { name: "X", type: "people" }, "bad_type"],
  ["t1", { name: "X" }, "bad_type"],
  ["t1", { name: "X", type: "choice" }, "no_choices"],
  ["t1", { name: "X", type: "choice", choices: [] }, "no_choices"],
  ["t1", { name: "X", type: "choice", choices: [{ name: " " }] }, "bad_choices"],
  ["t1", { name: "X", type: "number", precision: "a" }, "bad_value"],
  ["t1", { name: "X", type: "links", table: Number(own) }, "link_not_in_airtable"],
]) await fails(call("grid_field_add", who, a, p), code);
assert.deepEqual(await said(), []);
// Refused there: nothing is kept.
for (const [status, code] of [[403, "airtable_schema_denied"], [422, "airtable_field_refused"], [429, "airtable_limit"]]) {
  await db.query("insert into private.trouble values ($1, 'POST')", [status]);
  await fails(call("grid_field_add", "t1", a, { name: "X", type: "text" }), code);
  await db.exec("delete from private.trouble");
}
assert.equal(await count(), n);
// No answer: it may be there. One for managers only is that when it turns up.
await db.exec("insert into private.trouble values (500, 'POST')");
for (const [name, sensitive] of [["Salary", true], ["Open", false]]) {
  assert.equal(await call("grid_field_add", "t1", a, { name, type: "text", sensitive }), null);
}
await db.exec("delete from private.trouble");
assert.equal(await count(), n);
await db.exec(`update private.meta set body = jsonb_set(body, '{tables,0,fields}', (body#>'{tables,0,fields}')
  || '[{"id": "fSal", "name": "Salary", "type": "singleLineText"}, {"id": "fOpen", "name": "Open", "type": "singleLineText"}]')`);
await scalar("select private.grid_import_schema()");
assert.equal(await scalar("select sensitive from private.grid_fields where airtable_id = 'fSal'"), true);
assert.equal(await scalar("select sensitive from private.grid_fields where airtable_id = 'fOpen'"), false);
assert.equal(await scalar("select count(*)::int from private.grid_fields_expected"), 0);
await db.exec("update private.limits set b = b || '{\"students_manual\": 0}'");
await fails(call("grid_field_add", "t1", a, { name: "X", type: "text" }), "airtable_budget");
await db.exec("update private.limits set b = b || '{\"students_manual\": 1000}'");

// ---- A table of the app's own never reaches Airtable
await said();
const mine = await field(await call("grid_field_add", "t1", own, { name: "Plain", type: "text" }));
assert.equal(mine.airtable_id, null);
assert.deepEqual(await said(), []);

assert.equal(await scalar("select has_function_privilege('anon', 'public.grid_field_add(text,bigint,jsonb)', 'execute')"), true);
assert.equal(await scalar("select has_function_privilege('anon', 'private.grid_field_for_airtable(bigint,jsonb)', 'execute')"), false);
console.log("grid_field_add: all passed");
