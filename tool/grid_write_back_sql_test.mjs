import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Changing a table Airtable is in charge of: it goes to Airtable first, a
// cell changed there meanwhile isn't written over, what Airtable works out
// stays its own, records are added but never deleted, what changed in
// Airtable is read while someone looks, and a copy being read never puts
// back what was just sent. Airtable is a stand-in: private.air, a table of
// records, answered by private.grid_call.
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
create function private.air_missing(p_tbl text, p_fields jsonb) returns table(fid text, n text) language sql as $$
  select f->>'id', v #>> '{}' from private.meta m, jsonb_array_elements(m.body->'tables') t, jsonb_array_elements(t->'fields') f,
    jsonb_array_elements(case jsonb_typeof(p_fields->(f->>'id')) when 'array' then p_fields->(f->>'id')
      when 'string' then jsonb_build_array(p_fields->(f->>'id')) else '[]' end) v
   where t->>'id' = p_tbl and f->>'type' in ('singleSelect', 'multipleSelects')
     and not exists (select 1 from jsonb_array_elements(f#>'{options,choices}') c where c->'name' = v) $$;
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
  if p_path like 'meta/%' then
    return jsonb_build_object('status', 200, 'body', (select body from private.meta));
  end if;
  -- An option that isn't there: refused, or made when that is asked.
  if p_body ? 'fields' and exists (select 1 from private.air_missing(v_tbl, p_body->'fields')) then
    if not coalesce((p_body->>'typecast')::boolean, false) then return '{"status": 422}'; end if;
    update private.meta set body = (
      select jsonb_build_object('tables', jsonb_agg(case when t->>'id' <> v_tbl then t else t || jsonb_build_object('fields', (
        select jsonb_agg(case when m.names is null then f else jsonb_set(f, '{options,choices}',
                 (f#>'{options,choices}') || m.names) end order by fn)
          from jsonb_array_elements(t->'fields') with ordinality y(f, fn)
          left join lateral (select jsonb_agg(jsonb_build_object('id', 'selAir' || replace(n, ' ', ''), 'name', n, 'color', 'redLight2')) names
            from private.air_missing(v_tbl, p_body->'fields') x(fid, n) where fid = f->>'id') m on true)) end order by tn))
        from jsonb_array_elements(body->'tables') with ordinality z(t, tn));
  end if;
  if p_method = 'POST' then
    v_rec := 'recAIRTABLE' || lpad((
      select greatest(count(*), max(substr(id, 12)::int + 1) filter (where id ~ '^recAIRTABLE[0-9]{6}$'))
        from private.air)::text, 6, '0');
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
  (1, 'Ada', 'admin'), (2, 'Eda', 'team'), (3, 'Tom', 'team'), (4, 'Dee', 'director');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back", "20270112100000_grid_write_back"]) await db.exec(sql(m));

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
const air = (t, n) => scalar("select fields from private.air where tbl = $1 and id = $2", [t, typeof n === "number" ? rec(n) : n]);
const airPut = (t, n, fields) => db.query(
  "update private.air set fields = fields || $3, at = clock_timestamp() where tbl = $1 and id = $2", [t, rec(n), JSON.stringify(fields)]);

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
const F = Object.fromEntries((await db.query("select airtable_id, id from private.grid_fields")).rows.map((r) => [r.airtable_id, String(r.id)]));
const cells = (t, n) => scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [t, typeof n === "number" ? rec(n) : n]);
const put = async (who, n, column, to, from) => call("grid_save", who, a, rec(n),
  { [F[column]]: { from: from === undefined ? (await cells(a, n))[F[column]] ?? null : from, to } });
await said();

// ---- Every kind of cell reaches Airtable as it takes it, and stays the same here
for (const [column, to, sent] of [
  ["fName", "Ann", "Ann"], ["fStatus", "selOnhold", "On hold"], ["fTags", ["selGreen", "selRed"], ["Green", "Red"]],
  ["fPaid", true, true], ["fDay", "2026-12-24", "2026-12-24"], ["fWhen", "2026-12-24T09:30:00Z", "2026-12-24T09:30:00Z"],
  ["fSum", 12.5, 12.5],
]) {
  const out = await put("t1", 1, column, to);
  assert.deepEqual(out.conflicts, {});
  assert.deepEqual(out.row.cells[F[column]], to, column);
  const log = await said();
  assert.deepEqual(log.map((x) => x.method), ["GET", "PATCH"]);
  assert.deepEqual(log[1].body, { fields: { [column]: sent }, returnFieldsByFieldId: true });
  assert.deepEqual((await air("tblA", 1))[column], sent);
}
// Emptied.
for (const [column, sent] of [["fStatus", null], ["fTags", []], ["fPaid", false], ["fDay", null], ["fName", null]]) {
  const out = await put("t1", 1, column, null);
  assert.equal(out.row.cells[F[column]], undefined);
  assert.deepEqual((await said())[1].body.fields, { [column]: sent });
  assert.equal((await air("tblA", 1))[column], undefined);
}
// History says who, and nothing is written when nothing changes.
const history = await call("grid_record_history", "t1", a, rec(1));
assert.equal(history.length, 12);
assert.ok(history.every((h) => h.who === "Ada"));
await put("t1", 1, "fName", null);
assert.deepEqual((await said()).map((x) => x.method), ["GET"]);
assert.equal((await call("grid_record_history", "t1", a, rec(1))).length, 12);

// ---- Links: both ends change, there and (without waiting for it) here
await put("t1", 1, "fSchool", [rec(11)]);
assert.deepEqual((await cells(b, 11))[F.fPeople], [rec(1)]);
assert.deepEqual((await air("tblA", 1)).fSchool, [rec(11)]);
await put("t1", 1, "fSchool", null);
assert.equal((await cells(b, 11))[F.fPeople], undefined);

// ---- Changed in Airtable meanwhile: shown, not written over; the rest is saved
await airPut("tblA", 2, { fName: "Theirs", fSum: 9 });
await said();
const clash = await call("grid_save", "t1", a, rec(2),
  { [F.fName]: { from: "N2", to: "Mine" }, [F.fPaid]: { from: null, to: true } });
assert.deepEqual(clash.conflicts, { [F.fName]: "Theirs" });
assert.equal(clash.row.cells[F.fName], "Theirs");
assert.equal(clash.row.cells[F.fPaid], true);
assert.equal(clash.row.cells[F.fSum], 9); // And what else changed there came along.
assert.deepEqual((await said())[1].body.fields, { fPaid: true });
const two = await call("grid_record_history", "t1", a, rec(2));
assert.deepEqual(two.map((h) => h.who).sort(), ["Ada", "Airtable"]);
assert.deepEqual(two.find((h) => h.who === "Ada").after, { [F.fPaid]: true });
// Only a clash: nothing is sent, and what's there now comes back.
await airPut("tblA", 2, { fName: "Again" });
assert.deepEqual((await put("t1", 2, "fName", "Mine", "Theirs")).conflicts, { [F.fName]: "Again" });
assert.equal((await said()).filter((x) => x.method === "PATCH").length, 0);
assert.equal((await cells(a, 2))[F.fName], "Again");

// ---- What stays Airtable's, and who may
for (const column of ["fAi", "fWho", "fFiles"]) await fails(put("t1", 2, column, "x"), "airtable_only");
await fails(put("t1", 2, "fStatus", "selNope"), "unknown_choice");
await fails(put("t2", 2, "fName", "x"), "unknown_table");
await call("grid_access_set", "t1", a, [{ user: 2, level: 2 }, { user: 3, level: 1 }, { user: 4, level: 2 }]);
await fails(put("t3", 2, "fName", "x"), "not_allowed");
await fails(put("t4", 2, "fName", "x"), "not_allowed");
await fails(call("grid_add", "t3", a, rec(90), {}), "not_allowed");
await fails(put("t2", 2, "fSecret", "1"), "unknown_column");
await fails(put("t2", 2, "fSchool", [rec(11)]), "link_not_allowed");
assert.deepEqual(await said(), []); // None of these asked Airtable.
const eda = await put("t2", 2, "fName", "Eda's", "Again");
assert.equal(eda.row.cells[F.fSecret], undefined);
// Nothing is deleted, and columns and options are changed in Airtable.
await said();
await fails(call("grid_delete", "t1", a, rec(2)), "table_read_only");
await fails(call("grid_field_save", "t1", a, { name: "More" }), "table_read_only");
assert.deepEqual(await said(), []);
assert.equal(await scalar("select count(*)::int from private.air where tbl = 'tblA'"), 3);

// ---- Refusals and trouble: said, and nothing changes here
const before = await cells(a, 2);
for (const [status, code] of [[429, "airtable_limit"], [500, "airtable_unreachable"], [401, "airtable_write_denied"], [403, "airtable_gone"]]) {
  await db.query("insert into private.trouble values ($1)", [status]);
  await fails(put("t1", 2, "fName", "No"), code);
  await db.exec("delete from private.trouble");
}
// A change that got no proper answer may have been made: that's said.
await db.exec("insert into private.trouble values (500, 'PATCH'), (500, 'POST')");
await fails(put("t1", 2, "fName", "No"), "airtable_unsure");
await fails(call("grid_add", "t1", a, rec(96), {}), "airtable_unsure");
await db.exec("delete from private.trouble");
assert.deepEqual(await cells(a, 2), before);
// Refused ones were asked too, and count: their lines were taken back.
const counted = await scalar("select private.airtable_calls_this_month()");
for (let i = 0; i < 3; i++) {
  await fails(db.query("select private.grid_call('PATCH', 'appX/tblA/x', '{}'), 1 / 0"), "division");
}
await put("t1", 2, "fPaid", true);
assert.ok(await scalar("select private.airtable_calls_this_month()") >= counted + 4);
await said();
// Columns read before the app knew which are Airtable's own: not yet.
await db.query("update private.grid_fields set options = options - 'locked' where airtable_id in ('fWho', 'fName')");
await fails(put("t1", 2, "fWho", null, "x"), "airtable_only");
await fails(put("t1", 2, "fName", "x"), "airtable_only");
await scalar("select private.grid_import_schema(array['tblA', 'tblB'])");
await fails(put("t1", 2, "fWho", null, "x"), "airtable_only");
// A link to a record that isn't here yet stays while another is added.
await airPut("tblA", 2, { fSchool: ["recNOTHEREYET0001"] });
await db.query("update private.grid_rows set cells = cells || $2 where table_id = $1 and rec = $3",
  [a, JSON.stringify({ [F.fSchool]: ["recNOTHEREYET0001"] }), rec(2)]);
await put("t1", 2, "fSchool", ["recNOTHEREYET0001", rec(11)]);
assert.deepEqual((await air("tblA", 2)).fSchool, ["recNOTHEREYET0001", rec(11)]);
await fails(put("t1", 2, "fSchool", ["recNOTHEREYET0001", "recNOTHEREYET0002"]), "unknown_record");
await put("t1", 2, "fSchool", null);
// A view's filter on a hidden column isn't told.
await db.query("insert into private.grid_views(table_id, name, config) values ($1, 'By account', $2)", [a, JSON.stringify(
  { filters: [{ field: +F.fSecret, op: "equals", value: "ACC-7" }, { field: +F.fName, op: "contains", value: "a" }] })]);
await db.query("update private.grid_fields set sensitive = true where airtable_id = 'fSecret'");
assert.ok(!JSON.stringify((await call("grid_read", "t2", a)).views).includes("ACC-7"));
assert.equal((await call("grid_read", "t2", a)).views[0].config.filters.length, 1);
assert.ok(JSON.stringify((await call("grid_read", "t1", a)).views).includes("ACC-7"));
await db.exec("delete from private.grid_views");
await db.exec(`update private.limits set b = b || '{"students_manual": 1}'`);
await fails(put("t1", 2, "fName", "No"), "airtable_budget");
await db.exec(`update private.limits set b = b || '{"students_manual": 1000}'`);
// An option added in Airtable that the app hasn't read yet isn't taken for an empty cell.
await airPut("tblA", 3, { fStatus: "Brand new" });
await fails(put("t1", 3, "fStatus", "selOnhold"), "airtable_columns");
await put("t1", 3, "fName", "N3b");
assert.equal((await cells(a, 3))[F.fStatus], "selNew"); // As it was, not emptied.

// ---- Adding: Airtable names it
await said();
const added = await call("grid_add", "t2", a, rec(91), { [F.fName]: "New one", [F.fStatus]: "selNew", [F.fPaid]: false });
assert.match(added.rec, /^recAIRTABLE/);
assert.deepEqual(added.cells, { [F.fName]: "New one", [F.fStatus]: "selNew" });
assert.deepEqual((await said()).map((x) => [x.method, x.body.fields]), [["POST", { fName: "New one", fStatus: "New" }]]);
const own = await call("grid_record_history", "t2", a, added.rec);
assert.deepEqual(own.map((h) => [h.action, h.who]), [["added", "Eda"]]);
assert.equal((await call("grid_add", "t1", a, rec(92), {})).rec.length, 17); // An empty one too.
await fails(call("grid_add", "t1", a, rec(93), { [F.fAi]: "x" }), "airtable_only");

// ---- What changed in Airtable, only while someone looks
const look = () => scalar("select private.grid_changes_next()");
const again = () => db.exec("update private.grid_imports set changes_tried_at = null");
await db.exec("update private.grid_imports set seen_at = null");
await said();
assert.equal(await look(), 0);
assert.deepEqual(await said(), []);
await call("grid_read", "t2", a);
await db.exec("update private.grid_import_state set schema_at = now()");
const v = await scalar("select version from private.grid_versions where table_id = $1", [a]);
await airPut("tblA", 1, { fName: "From Airtable" });
assert.ok(await look() > 0);
assert.equal((await cells(a, 1))[F.fName], "From Airtable");
assert.equal(await look(), 0); // Not again for 2 minutes.
const after = await scalar("select version from private.grid_versions where table_id = $1", [a]);
assert.ok(after > v);
await again();
await look();
assert.equal(await scalar("select version from private.grid_versions where table_id = $1", [a]), after); // Nothing new: nothing sent.
// A cell that can't be read yet is asked for again, not passed over.
await again();
const from = () => scalar("select changes_from from private.grid_imports where table_id = $1", [a]);
const was = await from();
await airPut("tblA", 3, { fStatus: "Brand new" });
await look();
assert.deepEqual(await from(), was);
// A new option comes with its column.
await db.query("update private.meta set body = $1", [meta("New", "On hold", "Brand new")]);
await db.exec("update private.grid_import_state set schema_at = now() - interval '1 hour'");
await again();
await airPut("tblA", 3, { fPaid: true });
await look();
assert.equal((await cells(a, 3))[F.fStatus], "selBrandnew");
assert.notDeepEqual(await from(), was);
// One only renamed: within the hour.
await db.query("update private.meta set body = $1", [meta("New", "Paused", "Brand new")]);
await db.exec("update private.grid_import_state set schema_at = now() - interval '2 hours'");
await again();
await look();
assert.match(JSON.stringify(await scalar("select options from private.grid_fields where airtable_id = 'fStatus'")), /Paused/);
// One that was archived while a copy was wanted holds nobody up.
await db.query("update private.grid_imports set wanted_at = now() where table_id = $1", [b]);
await db.query("update private.grid_tables set archived_at = now() where id = $1", [b]);
await again();
await airPut("tblA", 3, { fSum: 5 });
assert.ok(await look() > 0);
await db.query("update private.grid_tables set archived_at = null where id = $1", [b]);
await db.exec("update private.grid_imports set wanted_at = null");
// A copy that's wanted goes first; a busy Airtable is tried again later.
await db.query("update private.grid_imports set wanted_at = now() where table_id = $1", [a]);
await again();
await said();
assert.equal(await look(), 0);
assert.deepEqual(await said(), []);
await db.exec("update private.grid_imports set wanted_at = null");
await db.exec("insert into private.trouble values (429)");
assert.equal(await look(), 0);
await db.exec("delete from private.trouble");

// ---- A copy that was being read when a record was sent doesn't undo it
await db.exec("begin");
await db.query("insert into private.grid_staged(table_id, rec, raw, position) select $1, id, fields, n from private.air where tbl = 'tblA'", [a]);
await call("grid_save", "t1", a, rec(2), { [F.fName]: { from: "Eda's", to: "Sent" } });
const late = await call("grid_add", "t1", a, rec(94), { [F.fName]: "Late" });
const out = await scalar("select private.grid_apply_staged($1)", [a]);
await db.exec("commit");
assert.equal(out.differences, 0);
assert.equal(out.deleted, 0);
assert.equal((await cells(a, 2))[F.fName], "Sent");
assert.equal(await scalar("select deleted_at from private.grid_rows where rec = $1", [late.rec]), null);
// The next one agrees with Airtable.
assert.deepEqual(await scalar("select private.grid_import($1)", [a]).then((o) => [o.differences, o.deleted, o.changed]), [0, 0, 0]);
// Deleted in Airtable: the nightly copy finds it, and saving says so.
await db.query("delete from private.air where id = $1", [rec(1)]);
await fails(put("t1", 1, "fName", "x"), "unknown_record");
assert.equal((await scalar("select private.grid_import($1)", [a])).deleted, 1);

// ---- A practice copy never reaches Airtable
const practice = await call("grid_practice_make", "t1", a);
await said();
const p = await call("grid_read", "t1", practice);
const name = String(p.fields[0].id);
await call("grid_save", "t1", practice, rec(2), { [name]: { from: "Sent", to: "Play" } });
await call("grid_add", "t1", practice, rec(95), { [name]: "Play" });
assert.deepEqual(await said(), []);
assert.equal((await air("tblA", 2)).fName, "Sent");

// ---- A tag that isn't there yet is made as the cell is saved
const patches = sql("20261226090000_daily_reports_fixes");
const cut = patches.indexOf("create or replace function private.patch_function");
await db.exec(patches.slice(cut, patches.indexOf("end $$;", cut) + 7));
for (let i = 0; i < 2; i++) await db.exec(sql("20270125100000_grid_new_choices"));
const options = async (t, name) => (await scalar("select options->'choices' from private.grid_fields where table_id = $1 and name = $2", [t, name]));
await said();
// In Airtable: made there, and here under the id and colour it got.
let made = await put("t1", 2, "fStatus", "new:blueLight2:In  review");
assert.deepEqual(made.conflicts, {});
assert.equal(made.row.cells[F.fStatus], "selAirInreview");
let log = await said();
assert.deepEqual(log.map((x) => x.method), ["GET", "PATCH", "GET"]);
assert.deepEqual(log[1].body, { fields: { fStatus: "In review" }, returnFieldsByFieldId: true, typecast: true });
assert.deepEqual((await options(a, "Status")).at(-1), { id: "selAirInreview", name: "In review", color: "redLight2" });
// The same one again, by someone who hasn't seen it: not made twice, and
// what they thought was there may be asked for by name too.
made = await put("t1", 3, "fStatus", "new:redLight2:in REVIEW");
assert.equal(made.row.cells[F.fStatus], "selAirInreview");
log = await said();
assert.deepEqual(log.map((x) => x.method), ["GET", "PATCH"]);
assert.equal(log[1].body.typecast, undefined);
made = await put("t1", 3, "fStatus", null, "new:redLight2:In review");
assert.deepEqual([made.conflicts, made.row.cells[F.fStatus]], [{}, undefined]);
// Several, new and old together; and in a new record.
made = await put("t1", 2, "fTags", ["selRed", "new:grayLight2:Blue", "new::Late one"]);
assert.deepEqual(made.row.cells[F.fTags], ["selRed", "selAirBlue", "selAirLateone"]);
await said();
made = await call("grid_add", "t1", a, rec(96), { [F.fName]: "Neu", [F.fTags]: ["new::Fresh", "selAirBlue"] });
assert.deepEqual(made.cells[F.fTags], ["selAirFresh", "selAirBlue"]);
assert.deepEqual((await said()).map((x) => x.method), ["POST", "GET"]);
// Refused there, or not answered: nothing is kept here.
await db.exec("insert into private.trouble values (422, 'PATCH')");
await fails(put("t1", 2, "fStatus", "new::Nope"), "airtable_choice_refused");
await db.exec("delete from private.trouble");
assert.ok(!(await options(a, "Status")).some((o) => o.name === "Nope"));
await fails(put("t1", 2, "fStatus", "new:: "), "bad_choices");
await fails(put("t1", 2, "fStatus", "new::" + "x".repeat(201)), "bad_choices");
await fails(call("grid_save", "t3", a, rec(2), { [F.fStatus]: { from: null, to: "new::Sneaky" } }), "unknown_table|not_allowed");
// Text that looks like one is only text.
assert.equal((await put("t1", 2, "fName", "new::Text")).row.cells[F.fName], "new::Text");
await said();
// A table of the app's own: made here, once; one taken away comes back.
const ownStatus = String((await db.query("select id from private.grid_fields where table_id = $1 and name = 'Status'", [practice])).rows[0].id);
const mine = async (to, before) => call("grid_save", "t1", practice, rec(2), { [ownStatus]: { from: before, to } });
let first = (await mine("new:cyanLight2:Own one", (await cells(practice, 2))[ownStatus] ?? null)).row.cells[ownStatus];
assert.match(first, /^sel[0-9a-f]{14}$/);
assert.deepEqual((await options(practice, "Status")).at(-1), { id: first, name: "Own one", color: "cyanLight2" });
const size = (await options(practice, "Status")).length;
await db.query("update private.grid_fields set options = jsonb_set(options, '{choices,-1}', (options#>'{choices,-1}') || '{\"gone\": true}') where id = $1", [ownStatus]);
await mine(null, first);
assert.equal((await mine("new::own ONE", null)).row.cells[ownStatus], first);
assert.deepEqual((await options(practice, "Status")).slice(size - 1), [{ id: first, name: "Own one", color: "cyanLight2" }]);
const born = await call("grid_add", "t1", practice, rec(97), { [ownStatus]: "new::Born" });
assert.equal((await options(practice, "Status")).at(-1).id, born.cells[ownStatus]);
assert.deepEqual(await said(), []);

// ---- Only the app's own functions can be called from outside
assert.deepEqual((await db.query(`select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'private' and p.proname like 'grid%' and has_function_privilege('anon', p.oid, 'execute')`)).rows, []);
assert.equal(await scalar("select has_table_privilege('anon', 'private.airtable_calls', 'select')"), false);
for (const f of ["grid_save(text,bigint,text,jsonb)", "grid_add(text,bigint,text,jsonb)", "grid_read(text,bigint,bigint,text)"]) {
  assert.equal(await scalar(`select has_function_privilege('anon', 'public.${f}', 'execute')`), true);
}
console.log("grid_write_back: all passed");
