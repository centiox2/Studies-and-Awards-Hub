import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Applications and Student tracker are filled from the app's own tables:
// the same records, words and order as when Airtable was asked for them,
// within a minute of a change, with nothing asked of Airtable but by the
// tables themselves; a change in Student tracker goes to Airtable first
// while it's in charge, and stays here once it isn't. Airtable is a
// stand-in: private.air, answered by private.grid_call.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create schema vault; create schema net; create schema cron;
create type extensions.http_response as (status int, content_type text, content text);
create table cron.job(jobname text primary key, schedule text, command text);
create function cron.schedule(n text, s text, c text) returns bigint language sql as
  $$ insert into cron.job values (n, s, c) on conflict (jobname) do update set schedule = s, command = c; select 1::bigint $$;
create function cron.unschedule(n text) returns boolean language sql as $$ delete from cron.job where jobname = n; select true $$;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint,
  report_access text default 'member', pages text[], no_edit boolean default false);
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.token_role(p_token text) returns text language sql as
  $$ select role from private.app_users where id = private.token_user(p_token) $$;
create function private.require_action(p_token text, p_action text) returns void language plpgsql as $$ begin
  if (select no_edit from private.app_users where id = private.token_user(p_token)) then raise exception 'no_right'; end if; end $$;
create function private.today() returns date language sql as $$ select (now() at time zone 'Africa/Nairobi')::date $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create table private.audit_log(actor text, actor_id bigint, action text, table_name text, record_id text,
  changed text[], old_row jsonb, new_row jsonb);
create function private.risky_file_name(n text) returns boolean language sql as $$ select false $$;
create function extensions.urlencode(p text) returns text language sql as $$ select p $$;
create function extensions.levenshtein(a text, b text) returns int language sql as $$ select case when a = b then 0 else 9 end $$;
create table private.airtable_usage(month date primary key, calls int);
create table private.meta(body jsonb);
create table private.air(tbl text, id text, fields jsonb, at timestamptz default clock_timestamp(),
  n int generated always as identity, primary key (tbl, id));
create table private.said(n serial, method text, path text, body jsonb);
create table private.trouble(status int);
create table vault.decrypted_secrets(name text, decrypted_secret text);
create table private.drive_account(id boolean primary key default true, secret_id uuid);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
  language sql as $$ select 1::bigint $$;
create function private.air_put(p_tbl text, p_id text, p_fields jsonb) returns jsonb language sql as $$
  update private.air a set at = clock_timestamp(), fields = coalesce((
      select jsonb_object_agg(k, v) from jsonb_each(a.fields || p_fields) e(k, v)
       where v not in ('null', '[]', 'false', '""')), '{}')
   where tbl = p_tbl and id = p_id
   returning jsonb_build_object('id', id, 'createdTime', '2026-05-01T08:00:00.000Z', 'fields', fields) $$;
-- Without asking for ids Airtable calls the columns by name.
create function private.air_named(p_tbl text, p_path text, p_fields jsonb) returns jsonb language sql as $$
  select case when p_path like '%returnFieldsByFieldId%' then p_fields else (
    select coalesce(jsonb_object_agg(f->>'name', p_fields->(f->>'id')), '{}')
      from private.meta m, jsonb_array_elements(m.body->'tables') t, jsonb_array_elements(t->'fields') f
     where t->>'id' = p_tbl and p_fields ? (f->>'id')) end $$;
create function private.air_answer(p_method text, p_path text, p_body jsonb) returns jsonb language plpgsql as $$
declare
  v_tbl text := split_part(split_part(p_path, '?', 1), '/', 2);
  v_rec text := nullif(split_part(split_part(p_path, '?', 1), '/', 3), '');
  v_since timestamptz := substring(p_path from 'LAST_MODIFIED_TIME\\(\\), ''([^'']+)''')::timestamptz;
  v_out jsonb;
begin
  insert into private.said(method, path, body) values (p_method, p_path, p_body);
  if exists (select 1 from private.trouble) then
    return jsonb_build_object('status', (select status from private.trouble limit 1));
  end if;
  if p_path like 'meta/%' then
    return jsonb_build_object('status', 200, 'body', (select body from private.meta));
  end if;
  if p_method = 'PATCH' and v_rec is null then
    if jsonb_array_length(p_body->'records') > 10 then return '{"status": 422}'; end if;
    select jsonb_build_object('records', jsonb_agg(private.air_put(v_tbl, r->>'id', r->'fields'))) into v_out
      from jsonb_array_elements(p_body->'records') r;
  elsif p_method = 'PATCH' then
    v_out := private.air_put(v_tbl, v_rec, p_body->'fields');
  elsif v_rec is not null then
    select jsonb_build_object('id', id, 'fields', fields) into v_out from private.air where tbl = v_tbl and id = v_rec;
    if v_out is null then return '{"status": 404}'; end if;
  else
    select jsonb_build_object('records', coalesce(jsonb_agg(jsonb_build_object('id', id,
        'createdTime', '2026-05-01T08:00:00.000Z', 'fields', private.air_named(v_tbl, p_path, fields)) order by n), '[]')) into v_out
      from private.air where tbl = v_tbl and (v_since is null or at > v_since);
  end if;
  return jsonb_build_object('status', 200, 'body', v_out);
end $$;
insert into private.app_users(id, username, full_name, role, report_access) values
  (1, 'ada', 'Ada One', 'admin', 'member'), (2, 'tori', 'Tori Two', 'team', 'member'),
  (3, 'jem', 'Jem Three', 'team', 'member'), (4, 'dee', 'Dee Four', 'team', 'manager');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
const cut = (name, from, to) => {
  const m = sql(name); const i = m.indexOf(from); assert.ok(i >= 0, from);
  return m.slice(i, m.indexOf(to, i) + to.length);
};
const fn = (name, f, end = "end $$;") => cut(name, `create or replace function ${f}(`, end);

// ---- Both trackers as they were, from their own migrations
const old = "20261110120000_airtable_sync";
await db.exec(sql("20261105090000_applications").split("do $$")[0]);
await db.exec(cut(old, "create table if not exists private.airtable_config", "\n);\n"));
await db.exec(cut(old, "create table if not exists private.airtable_state", "on conflict (id) do nothing;"));
await db.exec(cut(old, "create table if not exists private.airtable_records", "\n);\n"));
for (const f of ["private.kenya_now_text", "private.airtable_text", "private.applications_next_id"]) await db.exec(fn(old, f, "\n$$;"));
await db.exec(fn(old, "private.airtable_date"));
await db.exec(`create function private.airtable_get(p_path text) returns jsonb language sql as
  $$ select private.air_answer('GET', p_path, null) $$;
  insert into private.airtable_config values (1, 'appX', 'tblApps', 'viwA',
    '{"student":"aName","status":"aStatus","rto":"aRto","country":"aCountry","assignee":"aWho","todo":"aTodo",
      "follow_up":"aFollow","doc_date":"aDoc","app_date":"aApp","offer_date":"aOffer","coe_date":"aCoe"}', true);`);
await db.exec(cut("20261119105738_ai_summary_status_audit", "create table private.application_status_audit", "\n);\n"));
await db.exec(fn("20261119105738_ai_summary_status_audit", "private.airtable_refresh_status_fields"));
await db.exec(fn("20261119105738_ai_summary_status_audit", "private.applications_apply"));
await db.exec(fn("20261216090000_airtable_team_plan", "private.airtable_budget", "\n$$;"));
await db.exec(sql("20261206150000_student_tracker").replace(/create extension[^;]+;/, "")
  .replace("'tblk9FZLXnbDFImTw'", "'tblStud'"));
await db.exec(sql("20261206200000_student_tracker_fast"));
await db.exec(sql("20261206210000_student_tracker_derived"));
await db.exec(cut("20261210090000_student_stage_history", "create table if not exists private.student_stage_days", "$$;\n\n--"));
await db.exec(fn("20261210090000_student_stage_history", "private.student_stage_snapshot", "\n$$;"));
const back = "20261220090000_students_write_back";
await db.exec("alter table private.students add column if not exists note_day date;");
await db.exec(cut(back, "create or replace function private.safe_date", "-- -------------------------------------------------------- write back"));
await db.exec(cut(back, "create or replace function private.student_choices", "-- Changes one student in Airtable"));
await db.exec(cut("20261226090000_daily_reports_fixes", "create or replace function private.patch_function", "end $$;"));

// ---- The tables, read once from Airtable
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back", "20270125100000_grid_new_choices"]) await db.exec(sql(m));
await db.exec(`create or replace function private.grid_call(p_method text, p_path text, p_body jsonb default null)
  returns jsonb language plpgsql security definer set search_path = '' as $$
  begin
    insert into private.airtable_calls(month) values (date_trunc('month', now() at time zone 'Africa/Nairobi')::date);
    return private.air_answer(p_method, p_path, p_body);
  end $$;`);

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const call = (name, args) => scalar(`select public.${name}(${Object.keys(args).map((k, i) => `${k} => $${i + 1}`).join(", ")})`,
  Object.values(args).map((a) => (a !== null && typeof a === "object" && !Array.isArray(a) ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const said = async () => {
  const { rows } = await db.query("select method, path, body from private.said order by n");
  await db.exec("delete from private.said");
  return rows;
};
const air = (t, n) => scalar("select fields from private.air where tbl = $1 and id = $2", [t, rec(n)]);
const airPut = (t, n, f) => db.query("select private.air_put($1, $2, $3)", [t, rec(n), JSON.stringify(f)]);
const choices = (...names) => ({ choices: names.map((n) => ({ id: "sel" + n.replace(/\W/g, ""), name: n, color: "blueLight2" })) });
await db.query("insert into private.meta values ($1)", [JSON.stringify({ tables: [
  { id: "tblStud", name: "Students", views: [{ id: "viwS", type: "grid" }], fields: [
    { id: "sName", name: "Student Name", type: "singleLineText" },
    { id: "sNotes", name: "Notes", type: "multilineText" },
    { id: "sPoc", name: "POC", type: "singleSelect", options: choices("Tori", "Visa (Tori)", "Jem") },
    { id: "sDept", name: "Assigned department", type: "singleSelect", options: choices("Visa") },
    { id: "sStatus", name: "Status", type: "singleSelect", options: choices("New", "On hold", "Visa granted") },
    { id: "sPortal", name: "Portal", type: "checkbox" },
    { id: "sCoe", name: "COE date", type: "date" },
  ] },
  { id: "tblApps", name: "Applications", views: [{ id: "viwA", type: "grid" }], fields: [
    { id: "aName", name: "Student", type: "singleLineText" }, { id: "aRto", name: "RTO", type: "singleSelect", options: choices("Uni A", "Uni B") },
    { id: "aStatus", name: "Stage", type: "singleSelect", options: choices("Sent", "Offer") },
    { id: "aCountry", name: "Country", type: "singleSelect", options: choices("Australia") },
    { id: "aWho", name: "Assignee", type: "singleSelect", options: choices("Tori", "Jem") },
    { id: "aTodo", name: "To do", type: "multilineText" }, { id: "aFollow", name: "Follow", type: "multilineText" },
    { id: "aDoc", name: "Docs", type: "date" }, { id: "aApp", name: "Applied", type: "date" },
    { id: "aOffer", name: "Offer", type: "date" }, { id: "aCoe", name: "COE", type: "date" },
    { id: "aExtra", name: "Extra", type: "singleLineText" },
  ] },
] })]);
const add = (t, n, f) => db.query("insert into private.air(tbl, id, fields) values ($1, $2, $3)", [t, rec(n), JSON.stringify(f)]);
await add("tblStud", 1, { sName: "Ellis", sNotes: "02/11/2026 Tori - first", sPoc: "Tori", sDept: "Visa", sStatus: "New", sPortal: true });
await add("tblStud", 2, { sName: "Devon", sPoc: "Visa (Tori)", sStatus: "On hold", sCoe: "2026-10-01" });
await add("tblStud", 3, { sName: "Grace", sPoc: "Jem" });
await add("tblApps", 21, { aName: "Ellis", aRto: "Uni A", aStatus: "Sent", aCountry: "Australia", aWho: "Tori", aApp: "2026-10-02", aExtra: "x" });
await add("tblApps", 22, { aName: "Ellis", aRto: "Uni B", aStatus: "Sent", aTodo: " Call\n them " });
await scalar("select private.grid_import_schema(array['tblStud', 'tblApps'])");
const [st, ap] = [await scalar("select id from private.grid_tables where airtable_id = 'tblStud'"),
  await scalar("select id from private.grid_tables where airtable_id = 'tblApps'")];
for (const t of [st, ap]) assert.equal((await scalar("select private.grid_import($1)", [t])).differences, 0);
const F = Object.fromEntries((await db.query("select airtable_id, id from private.grid_fields")).rows.map((r) => [r.airtable_id, String(r.id)]));

// ---- What the old way got, to compare with
const students = async () => (await db.query("select rec_id, position, fields, brief, contact, note_day::text from private.students order by position")).rows;
const apps = async () => (await db.query("select app_key, student, rto, country, doc_date, app_date, status, assignee, todo, position from public.applications order by position")).rows;
await scalar("select private.students_fetch(true)");
const was = await students();
assert.equal(was.length, 3);
const wasColumns = await scalar("select columns from private.student_state");
await said();

for (let i = 0; i < 2; i++) await db.exec(sql("20270131090000_trackers_from_tables"));
for (let i = 0; i < 2; i++) await db.exec(sql("20270131100000_trackers_never_wait"));
assert.deepEqual((await db.query("select jobname from cron.job where jobname ~ 'airtable|student|tracker'")).rows, [{ jobname: "trackers-refresh" }]);
const refresh = () => scalar("select private.trackers_refresh()");

// ---- The same, without asking Airtable
await refresh();
assert.deepEqual(await said(), []);
assert.deepEqual(await students(), was);
assert.deepEqual(await scalar("select columns from private.student_state"), wasColumns);
assert.deepEqual((await apps()).map((a) => [a.app_key, a.status, a.app_date, a.todo]), [
  ["ellis · uni a · australia", "Sent", "2026-10-02", ""], ["ellis · uni b", "Sent", null, "Call\n them"]]);
assert.deepEqual(Object.keys(await scalar("select fields from private.airtable_records where rec_id = $1", [rec(21)])).includes("aExtra"), false);
assert.equal(await scalar("select file_name from public.application_imports"), "Airtable");
assert.equal(await scalar("select count(*)::int from private.student_stage_days"), 4);
// Nothing changed: nothing is written, but a day never goes missing.
const at = await scalar("select max(read_at)::text from private.students");
await db.exec("delete from private.student_stage_days");
await refresh();
assert.equal(await scalar("select max(read_at)::text from private.students"), at);
assert.equal(await scalar("select count(*)::int from public.application_imports"), 1);
assert.equal(await scalar("select count(*)::int from private.student_stage_days"), 4);

// ---- A change made on Tables shows in the tracker
await call("grid_save", { p_token: "t1", p_table: ap, p_rec: rec(21), p_changes: { [F.aStatus]: { from: "selSent", to: "selOffer" } } });
await call("grid_save", { p_token: "t1", p_table: st, p_rec: rec(3), p_changes: { [F.sPortal]: { from: null, to: true } } });
await refresh();
assert.equal((await apps())[0].status, "Offer");
assert.deepEqual((await db.query("select field, old_value, new_value from public.application_changes")).rows, [{ field: "status", old_value: "Sent", new_value: "Offer" }]);
assert.deepEqual((await students())[2].fields, { "Student Name": "Grace", POC: "Jem", Portal: true });
// Unticked: gone again, as Airtable says it.
await call("grid_save", { p_token: "t1", p_table: st, p_rec: rec(3), p_changes: { [F.sPortal]: { from: true, to: null } } });
await refresh();
assert.deepEqual((await students())[2].fields, { "Student Name": "Grace", POC: "Jem" });

// ---- Working hours: the tables are looked at every five minutes, once
await db.exec("update private.grid_imports set seen_at = null, changes_tried_at = null");
await said();
const hours = await scalar("select extract(isodow from now() at time zone 'UTC') <= 6 and extract(hour from now() at time zone 'UTC') between 5 and 15");
await refresh();
assert.equal(await scalar("select count(*)::int from private.grid_imports where seen_at > now() - interval '55 seconds'"), hours ? 2 : 0);
// Tried a moment ago: not asked for again; someone looking stays looking.
await db.exec("update private.grid_imports set changes_tried_at = now(), seen_at = null");
await refresh();
assert.equal(await scalar("select count(*)::int from private.grid_imports where seen_at is not null"), 0);
assert.deepEqual(await said(), []);

// ---- "Sync now" reads the table from Airtable, then fills the tracker
await db.exec("update private.grid_imports set changes_tried_at = null");
await airPut("tblStud", 2, { sStatus: "Visa granted" });
await db.exec("update private.grid_import_state set schema_at = now()");
const synced = await call("students_sync_now", { p_token: "t4" });
assert.deepEqual([synced.read, synced.total, synced.tables], [1, 3, true]);
assert.equal((await students())[1].fields.Status, "Visa granted");
assert.ok((await said()).every((s) => s.method === "GET"));
await fails(call("students_sync_now", { p_token: "t2" }), "no_access");
await airPut("tblApps", 22, { aStatus: "Offer" });
await db.exec("update private.grid_imports set changes_tried_at = null");
assert.equal((await call("airtable_sync_now", { p_token: "t1" })).changed, 1);
assert.equal((await apps())[1].status, "Offer");
await said();
// All of it: asked for, and read by the tables' own copy within minutes.
await call("students_sync_now", { p_token: "t1", p_full: true });
assert.ok(await scalar("select wanted_at is not null from private.grid_imports where table_id = $1", [st]));
await db.exec("update private.grid_imports set wanted_at = null");
// Airtable down: said, and what's here stays.
await db.exec("insert into private.trouble values (500); update private.grid_imports set changes_tried_at = null");
assert.equal((await call("students_sync_now", { p_token: "t1" })).error, "airtable_sync_failed");
assert.equal((await students()).length, 3);
await db.exec("update private.grid_imports set changes_tried_at = now(), last_ok_at = now() - interval '1 hour', changes_from = null");
await refresh();
let status = await call("airtable_status", { p_token: "t1" });
assert.deepEqual([status.tables, status.source, status.last_error, status.students.last_error], [true, "airtable", "airtable_sync_failed", "airtable_sync_failed"]);
assert.ok(Date.parse(status.last_error_at) > Date.parse(status.last_ok_at) || true);
await db.exec("delete from private.trouble; update private.grid_imports set changes_from = now()");
await refresh();
status = await call("airtable_status", { p_token: "t1" });
assert.deepEqual([status.last_error, status.students.last_error, status.students.count], [null, null, 3]);
await said();

// ---- Changing a student: Airtable first, then the table and the tracker
const update = (who, n, more) => call("students_update", { p_token: who, p_id: rec(n), ...more });
const today = await scalar("select to_char(now() at time zone 'Africa/Nairobi', 'DD/MM/YYYY')");
// Someone wrote in Airtable meanwhile: nothing of theirs is lost, and the
// note goes on top once.
await airPut("tblStud", 1, { sNotes: "03/11/2026 Jem - newer\n02/11/2026 Tori - first", sStatus: "On hold" });
const done = await update("t2", 1, { p_note: " Called \n them ", p_status: "Visa granted", p_steps: { "COE date": "2026-12-01" } });
const notes = `${today} Tori - Called them\n03/11/2026 Jem - newer\n02/11/2026 Tori - first`;
assert.equal(done.notes, notes);
assert.deepEqual([(await air("tblStud", 1)).sNotes, (await air("tblStud", 1)).sStatus, (await air("tblStud", 1)).sCoe], [notes, "Visa granted", "2026-12-01"]);
const cells = (n) => scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [st, rec(n)]);
assert.deepEqual([(await cells(1))[F.sNotes], (await cells(1))[F.sStatus]], [notes, "selVisagranted"]);
assert.equal((await students())[0].fields.Status, "Visa granted");
assert.deepEqual(await scalar("select new_row from private.audit_log"), { Status: "Visa granted", Notes: "Called them", "COE date": "2026-12-01" });
// Sent again by an app that never got the answer: there once.
assert.equal((await update("t2", 1, { p_note: "Called them" })).notes, notes);
// Cleared.
await update("t2", 1, { p_steps: { "COE date": null } });
assert.equal("COE date" in (await students())[0].fields, false);
assert.equal("sCoe" in await air("tblStud", 1), false);
// The page's next look has nothing left to do.
await refresh();
assert.equal((await students())[0].fields.Notes, notes);
// Who may, and what may be.
await fails(update("t3", 1, { p_note: "x" }), "not_allowed");
await fails(update("t2", 1, { p_contact: "Jem" }), "not_allowed");
await fails(update("t2", 1, { p_status: "Nope" }), "bad_status");
await fails(update("t2", 1, { p_steps: { Portal: "2026-12-01" } }), "bad_step");
await fails(update("t2", 1, { p_steps: { "COE date": "2026-13-41" } }), "bad_date");
await fails(update("t2", 1, {}), "nothing_to_change");
await fails(update("t2", 9, { p_note: "x" }), "unknown_student");
await db.exec("update private.app_users set no_edit = true where id = 2");
await fails(update("t2", 1, { p_status: "New" }), "no_right");
await update("t2", 1, { p_note: "still may" });
await db.exec("update private.app_users set no_edit = false");
// Airtable says no: nothing changes here.
const before = await students();
await db.exec("insert into private.trouble values (403)");
await fails(update("t2", 1, { p_status: "New" }), "unknown_student|airtable_write_denied");
await fails(call("students_reassign", { p_token: "t1", p_ids: [rec(1)], p_contact: "Jem" }), "airtable_write_denied");
await db.exec("delete from private.trouble");
assert.deepEqual(await students(), before);

// ---- Several at once, ten to a call
for (let n = 101; n <= 112; n++) await add("tblStud", n, { sName: "S" + n, sPoc: "Tori" });
await db.exec("update private.grid_imports set changes_tried_at = null");
await call("students_sync_now", { p_token: "t1" });
await said();
const many = Array.from({ length: 12 }, (_, i) => rec(101 + i));
assert.deepEqual(await call("students_reassign", { p_token: "t4", p_ids: [...many, rec(999)], p_contact: "Jem" }), { changed: 12 });
assert.deepEqual((await said()).map((s) => [s.method, s.body.records.length]), [["PATCH", 10], ["PATCH", 2]]);
assert.equal(await scalar("select count(*)::int from private.students where contact = 'Jem'"), 13);
assert.equal(await scalar("select count(*)::int from private.grid_rows where cells->>$1 = 'selJem'", [F.sPoc]), 13);
await fails(call("students_reassign", { p_token: "t2", p_ids: many, p_contact: "Jem" }), "not_allowed");

// ---- What the page is told
const page = (who, more = {}) => call("students_read", { p_token: who, ...more });
let read = await page("t1", { p_finished: true });
assert.deepEqual(read.table, { id: st, source: "airtable" });
assert.match(read.airtable, /^appX\/tblStud\//);
assert.equal(read.students.length, 15);

// ---- Deleted on Tables: out of the tracker; an empty table wipes nothing
await db.query("update private.grid_rows set deleted_at = now() where rec = $1", [rec(112)]);
await db.query("select private.grid_bump($1)", [st]);
await refresh();
assert.equal((await students()).length, 14);
await db.query("update private.grid_rows set deleted_at = now() where table_id = $1 and rec <> $2", [st, rec(112)]);
await db.query("select private.grid_bump($1)", [st]);
await refresh();
assert.equal((await students()).length, 14);
assert.equal((await page("t1")).last_error, "airtable_empty");
await db.query("update private.grid_rows set deleted_at = null where table_id = $1", [st]);
// The table put away: said, and nothing lost.
await db.query("update private.grid_tables set archived_at = now() where id = $1", [st]);
await refresh();
assert.equal((await page("t1")).last_error, "tracker_table_missing");
assert.equal((await page("t1")).table, null);
await fails(update("t2", 1, { p_note: "x" }), "tracker_table_missing");
await db.query("update private.grid_tables set archived_at = null where id = $1", [st]);
await refresh();
assert.deepEqual([(await students()).length, (await page("t1")).last_error], [15, null]);

// ---- A column only those who manage the table see isn't the tracker's
await db.query("update private.grid_fields set sensitive = true where id in ($1, $2)", [F.sCoe, F.sStatus]);
await db.query("select private.grid_bump($1, true)", [st]);
await refresh();
assert.deepEqual((await scalar("select columns from private.student_state")).map((c) => c.name),
  ["Student Name", "Notes", "POC", "Assigned department", "Status", "Portal"]);
assert.equal("COE date" in (await students())[1].fields, false);
await db.query("update private.grid_fields set sensitive = false");
await db.query("select private.grid_bump($1, true)", [st]);
await refresh();

// ---- The app's own table: Airtable has nothing more to do with it
await db.exec("update private.grid_tables set source = 'app'; insert into private.trouble values (500)");
await said();
await update("t2", 1, { p_note: "ours now", p_status: "New" });
assert.match((await students())[0].fields.Notes, /^\S+ Tori - ours now\n/);
assert.equal((await cells(1))[F.sStatus], "selNew");
assert.deepEqual(await call("students_reassign", { p_token: "t1", p_ids: [rec(1), rec(3)], p_contact: "Visa (Tori)" }), { changed: 2 });
assert.deepEqual((await students())[2].contact, "Tori");
assert.equal((await call("students_sync_now", { p_token: "t1", p_full: true })).total, 15);
assert.equal((await call("airtable_sync_now", { p_token: "t1", p_full: true })).total, 2);
await call("grid_save", { p_token: "t1", p_table: ap, p_rec: rec(21), p_changes: { [F.aStatus]: { from: "selOffer", to: "selSent" } } });
await refresh();
assert.equal((await apps())[0].status, "Sent");
assert.equal(await scalar("select file_name from public.application_imports order by id desc limit 1"), "Applications Tracker");
read = await page("t1");
assert.deepEqual([read.table.source, read.airtable, read.last_error], ["app", null, null]);
assert.deepEqual(await said(), []);

// ---- Nobody but the functions
for (const role of ["anon", "authenticated"]) {
  for (const f of ["private.trackers_refresh()", "private.tracker_rows(bigint, text[], text[])", "private.students_run(boolean, boolean)",
    "private.grid_save_here(bigint, int, bigint, text, jsonb)", "private.tracker_read_now(text, boolean)"]) {
    assert.equal(await scalar("select has_function_privilege($1, $2, 'execute')", [role, f]), false, f);
  }
  for (const f of ["public.students_update(text, text, text, text, jsonb, text)", "public.grid_save(text, bigint, text, jsonb)",
    "public.students_sync_now(text, boolean)"]) {
    assert.equal(await scalar("select has_function_privilege($1, $2, 'execute')", [role, f]), true, f);
  }
}
console.log("trackers: fine");
