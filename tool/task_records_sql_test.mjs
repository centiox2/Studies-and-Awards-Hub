import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { existsSync, readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Records of the Tables page linked to tasks (20270123090000_task_records.sql):
// who may link and see them, that a table or column that isn't open to a
// person is never given away, which fields a task shows, a new task's own
// records, and what deleting either side leaves.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create schema vault; create schema net;
create type extensions.http_response as (status int, content_type text, content text);
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint,
  pages text[], quiet_from int, quiet_to int, quiet_weekends boolean, digest_minute int,
  notify_off text[] not null default '{}', notify_push_off text[] not null default '{}');
create function private.token_user(p_token text) returns bigint language sql as
  $$ select substr(p_token, 2)::bigint $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create function private.risky_file_name(n text) returns boolean language sql as $$ select false $$;
create table private.airtable_config(id int primary key, base_id text);
create table private.airtable_usage(month date primary key, calls int);
create function private.airtable_budget() returns jsonb language sql as $$ select '{}'::jsonb $$;
create function private.airtable_get(p_path text) returns jsonb language sql as $$ select null::jsonb $$;
create table vault.decrypted_secrets(name text, decrypted_secret text);
insert into vault.decrypted_secrets values ('push_job_token', 'job');
create table private.drive_account(id boolean primary key default true, secret_id uuid);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
  language sql as $$ select 1::bigint $$;
create table private.push_devices(user_id bigint, token_hash text, fcm_token text, platform text, updated_at timestamptz);
create table private.push_config(ready boolean);
create table private.admin_tokens(token_hash text, expires_at timestamptz);
create function private.in_quiet_hours(p bigint) returns boolean language sql as $$ select false $$;
create function private.require_page(p text, q text) returns void language plpgsql as $$
begin
  if exists (select 1 from private.app_users where id = private.token_user(p) and pages is not null and not (q = any(pages))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;
create table public.activity_reports(id bigint primary key, description text, urgency text, user_id bigint,
  review text, status text, due_date date, reviewer_id bigint, report_date date);
create table private.sees(user_id bigint, report_id bigint);
create function private.can_see_task(u bigint, r public.activity_reports) returns boolean language sql stable as $$
  select coalesce(r.user_id = u or exists (select 1 from private.sees where user_id = u and report_id = r.id), false) $$;
create function private.report_json(r public.activity_reports) returns jsonb language sql as $$ select '{}'::jsonb $$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users(id) on delete cascade, kind text not null,
  report_id bigint, actor_id bigint references private.app_users(id) on delete set null,
  body text not null default '', dedupe text unique, student_id text, pushed_at timestamptz,
  created_at timestamptz not null default now(), read_at timestamptz,
  constraint report_notifications_kind_check check (kind = any (array['mention', 'follow_up', 'leave_decision'])));
insert into private.app_users(id, username, full_name, role) values
  (1, 'ada', 'Ada Admin', 'admin'), (2, 'ellis', 'Ellis Ndege', 'team'), (3, 'devon', 'Devon Moss', 'team'),
  (4, 'tori.w', 'Tori Wells', 'director'), (5, 'jem', 'Jem Fox', 'team'), (6, 'gone', 'Gil Gone', 'team');
update private.app_users set active = false where id = 6;
insert into private.push_devices select id, 'h', 'phone' || id from private.app_users;
insert into private.admin_tokens values ('h', now() + interval '1 day');
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
// The notifications' own list and private.notify_open: the real migration, or
// as much of it as is needed here.
await db.exec(`create function extensions.digest(p text, a text) returns bytea language sql as $$ select ''::bytea $$;
  create function private.can_review(u bigint, r public.activity_reports) returns boolean language sql as $$ select false $$;
  create function private.today() returns date language sql as $$ select current_date $$;`);
const real = "20270114090000_notifications";
const kinds0 = `create table private.notification_kinds (kind text primary key, label text not null,
  hint text not null default '', pops_up boolean not null default true, page text, sort int not null default 100);
alter table public.report_notifications drop constraint report_notifications_kind_check,
  add column title text not null default '', add column link text not null default '';
insert into private.notification_kinds (kind, label) values ('mention', 'x');
alter table public.report_notifications add foreign key (kind) references private.notification_kinds (kind);
create function private.notify_open(p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.report_notifications (user_id, kind, actor_id, title, body, link, dedupe)
  select p_user, p_kind, p_actor, left(p_title, 150), left(p_body, 300), p_link, p_dedupe
   where p_user is distinct from p_actor and exists (select 1 from private.app_users
     where id = p_user and active and not (p_kind = any (notify_off)))
  on conflict (dedupe) do nothing;
$$;`;
for (const m of ["20270108090000_grid_tables", "20270108100000_grid_import", "20270109090000_grid_practice",
  "20270110090000_grid_manage", "20270111090000_grid_links_files", "20270112090000_grid_row_order",
  "20270112100000_grid_write_back"]) await db.exec(sql(m));
const whole = existsSync(`supabase/migrations/${real}.sql`);
await db.exec(whole ? sql(real) : kinds0);
for (let i = 0; i < 2; i++) await db.exec(sql("20270115090000_grid_social"));


const cut = (name, from, to) => { const m = sql(name); const i = m.indexOf(from); return m.slice(i, m.indexOf(to, i) + to.length); };
await db.exec(cut("20270122090000_task_conversation", "create or replace function private.chat_task", "end $$;"));
await db.exec(cut("20261226090000_daily_reports_fixes", "create or replace function private.patch_function", "end $$;"));
// The end of the real report_save, where a new task's records go in.
await db.exec(`create function private.notify_step_mentions(a jsonb, r public.activity_reports, u bigint) returns void language sql as $$ select $$;
create function public.report_save(p_token text, p_report jsonb) returns jsonb language plpgsql as $f$
declare
  me bigint := private.token_user(p_token);
  rid bigint := (p_report->>'id')::bigint;
  saved public.activity_reports;
begin
  if rid is null then
    insert into public.activity_reports(id, user_id, description, status)
      select coalesce(max(id), 0) + 1, me, p_report->>'description', 'to_do' from public.activity_reports returning * into saved;
  else
    select * into saved from public.activity_reports where id = rid;
  end if;
  perform private.notify_step_mentions(
    case when rid is null then '[]'::jsonb else '[]'::jsonb end, saved, me);
  return jsonb_build_object('id', saved.id);
end $f$;`);
for (let i = 0; i < 2; i++) await db.exec(sql("20270123090000_task_records"));

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const A = rec(1), B = rec(2), C = rec(3);

// ---- Ada manages; Ellis edits; Devon looks; Tori is a director; Jem has none
const t = await call("grid_table_save", "t1", { name: "Applications" });
const name = String(await scalar("select id from private.grid_fields where table_id = $1", [t]));
const field = async (n, type = "text", extra = {}) => String(await call("grid_field_save", "t1", t, { name: n, type, ...extra }));
const phone = await field("Phone", "phone"), notes = await field("Notes", "long_text");
const a1 = await field("A1"), a2 = await field("A2"), a3 = await field("A3"), a4 = await field("A4"), a5 = await field("A5");
const secret = await field("Account no", "text", { sensitive: true });
const due = await field("Deadline", "date");
const status = await field("Status", "choice", { choices: [{ name: "Sent", color: "blueBright" }] });
await call("grid_access_set", "t1", t, [{ user: 2, level: 2 }, { user: 3, level: 1 }, { user: 4, level: 1 }]);
await call("grid_add", "t1", t, A, { [name]: "Wren Hale", [phone]: "0700000001", [notes]: "Long", [secret]: "998877", [due]: "2027-02-01" });
await call("grid_add", "t1", t, B, { [name]: "Ola Birch" });
const hush = await call("grid_table_save", "t1", { name: "Balances" });
const hushName = String(await scalar("select id from private.grid_fields where table_id = $1", [hush]));
await call("grid_add", "t1", hush, C, { [hushName]: "Hidden Person" });
await db.exec(`insert into public.activity_reports(id, user_id, description, status) values
  (1, 2, 'Send the form', 'to_do'), (2, 5, 'Call the school', 'to_do'), (3, 1, 'Ada only', 'to_do');
  insert into private.sees values (1, 1), (1, 2), (3, 1), (5, 1), (4, 1);`);

// ---- Linking, and what the task shows
let out = await call("task_record_set", "t2", 1, t, A, true);
assert.equal(out.tables.length, 1);
assert.deepEqual([out.tables[0].name, out.tables[0].level, out.other], ["Applications", 2, 0]);
const shows = (x) => x.tables[0].fields.map((f) => f.name);
// The name, a status and a deadline whatever their place; no notes, nothing sensitive.
assert.equal(String(out.tables[0].fields[0].id), name);
assert.deepEqual(shows(out).slice(1), ["Phone", "A1", "A2", "A3", "Deadline", "Status"]);
assert.deepEqual(out.tables[0].rows[0].cells, { [name]: "Wren Hale", [phone]: "0700000001", [due]: "2027-02-01" });
assert.ok(!JSON.stringify(out).includes("998877") && !JSON.stringify(out).includes("Account no"));
// Twice is once; the order is the order they were linked in.
await call("task_record_set", "t2", 1, t, A, true);
out = await call("task_record_set", "t1", 1, t, B, true);
assert.deepEqual(out.tables[0].rows.map((r) => r.rec), [A, B]);
// Who only looks may link too, and sees the level they have.
assert.equal((await call("task_records", "t3", 1)).tables[0].level, 1);

// ---- What isn't open to someone is only counted, never named
await call("task_record_set", "t1", 1, hush, C, true);
out = await call("task_records", "t2", 1);
assert.deepEqual([out.tables.length, out.other], [1, 1]);
assert.ok(!JSON.stringify(out).includes("Balances") && !JSON.stringify(out).includes("Hidden Person"));
out = await call("task_records", "t5", 1);
assert.deepEqual([out.tables, out.other], [[], 3]);
await fails(call("task_record_set", "t5", 1, t, A, false), "unknown_table");
await fails(call("task_record_set", "t2", 1, hush, C, false), "unknown_table");
await fails(call("task_record_set", "t2", 1, t, rec(9), true), "unknown_record");
await fails(call("task_record_set", "t2", 3, t, A, true), "not_allowed");
await fails(call("task_records", "t2", 3), "not_allowed");
await fails(call("task_records", "t2", 99), "unknown_report");

// ---- The record's side: only tasks the person sees
await call("task_record_set", "t1", 1, t, A, true);
await call("task_records", "t1", 3);
await call("task_record_set", "t1", 3, t, A, true);
assert.deepEqual((await call("grid_record_tasks", "t1", t, A)).map((x) => x.title), ["Ada only", "Send the form"]);
assert.deepEqual((await call("grid_record_tasks", "t2", t, A)).map((x) => [x.title, x.user]), [["Send the form", "Ellis Ndege"]]);
await fails(call("grid_record_tasks", "t5", t, A), "unknown_table");
await db.exec("update public.activity_reports set review = 'approved' where id = 3");
assert.deepEqual((await call("grid_record_tasks", "t1", t, A)).map((x) => x.id), [1, 3]);
await db.exec("update private.app_users set pages = '{tables}' where id = 3");
assert.deepEqual(await call("grid_record_tasks", "t3", t, A), []);
await fails(call("task_records", "t3", 1), "not_allowed");

// ---- A new task's own records: only those the person may link
const made = (await call("report_save", "t2", { description: "New", records: [
  { table: t, rec: B }, { table: hush, rec: C }, { table: t, rec: "nope" }, { table: "x", rec: A }, 7, null] })).id;
assert.deepEqual((await call("task_records", "t2", made)).tables.map((x) => x.rows.map((r) => r.rec)), [[B]]);
assert.equal((await call("task_records", "t2", made)).other, 0);
for (const records of [undefined, null, "x", {}]) await call("report_save", "t2", { description: "None", records });
// Changing a task leaves its records alone.
await call("report_save", "t2", { id: made, records: [{ table: t, rec: A }] });
assert.equal((await call("task_records", "t2", made)).tables[0].rows.length, 1);

// ---- At most 20 on a task
for (let i = 20; i < 39; i++) { await call("grid_add", "t1", t, rec(i), { [name]: "R" + i }); await call("task_record_set", "t2", made, t, rec(i), true); }
await fails(call("task_record_set", "t2", made, t, A, true), "too_many_records");
await call("task_record_set", "t2", made, t, B, true);
await call("task_record_set", "t2", made, t, B, false);
await call("task_record_set", "t2", made, t, A, true);

// ---- A client's Timeline finds the tasks by their records
await db.exec(`create table private.students(rec_id text primary key, name text);
create function private.student_documents_caller(p_token text, p_rec text) returns bigint language sql as
  $$ select private.token_user(p_token) $$;
alter table public.activity_reports add column visa jsonb, add column reference text not null default '',
  add column created_at timestamptz not null default now(), add column updated_at timestamptz;`);
for (let i = 0; i < 2; i++) await db.exec(sql("20270124090000_timeline_task_records"));
const S = rec(61), S2 = rec(62), L = rec(63), N = rec(64), H = rec(65);
await db.query("insert into private.students values ($1, 'Amina  Reed'), ($2, 'Brian Cole')", [S, S2]);
const people = await call("grid_table_save", "t1", { name: "Clients" });
const peopleName = String(await scalar("select id from private.grid_fields where table_id = $1", [people]));
await call("grid_add", "t1", people, S, { [peopleName]: "Amina Reed" });
await db.query(`insert into private.grid_fields (table_id, name, type, position, options) values
  ($1, 'Client', 'links', 90, jsonb_build_object('table', $2::bigint))`, [t, people]);
const link = String(await scalar("select id from private.grid_fields where table_id = $1 and type = 'links'", [t]));
await call("grid_add", "t1", t, L, { [name]: "Offer 12" });
await db.query("update private.grid_rows set cells = cells || jsonb_build_object($1::text, jsonb_build_array($2::text)) where rec = $3",
  [link, S, L]);
await call("grid_add", "t1", t, N, { [name]: "amina reed" });
await call("grid_add", "t1", hush, H, { [hushName]: "Amina Reed" });
await db.exec(`insert into public.activity_reports(id, user_id, description, status) values
  (51, 2, 'Own record', 'to_do'), (52, 2, 'Links to her', 'to_do'), (53, 2, 'Called the same', 'to_do'),
  (54, 2, 'In a closed table', 'to_do'), (55, 2, 'Someone else', 'to_do'), (56, 1, 'Not seen', 'to_do');
  insert into private.sees select 1, id from public.activity_reports where id between 51 and 55;`);
for (const [task, table, r] of [[51, people, S], [52, t, L], [53, t, N], [54, hush, H], [55, t, A], [56, people, S]]) {
  await call("task_record_set", "t1", task, table, r, true);
}
const about = async (token, r) => (await call("student_tasks", token, r)).map((x) => x.id);
assert.deepEqual(await about("t1", S), [56, 54, 53, 52, 51]);
// Never by a table that isn't open to them; their own record always counts.
assert.deepEqual(await about("t2", S), [53, 52, 51]);
assert.deepEqual(await about("t1", S2), []);
// A column that is hidden from them says nothing either.
await db.query("update private.grid_fields set sensitive = true where id = $1", [link]);
assert.deepEqual(await about("t2", S), [53, 51]);
assert.deepEqual(await about("t1", S), [56, 54, 53, 52, 51]);
// Two clients of one name: only what belongs to the record itself.
await db.query("update private.students set name = 'Amina  Reed' where rec_id = $1", [S2]);
assert.deepEqual(await about("t1", S), [56, 52, 51]);
assert.deepEqual(await about("t1", S2), []);
// A deleted record no longer counts; a name in an older task still does.
await db.query("update private.students set name = 'Brian Cole' where rec_id = $1", [S2]);
await call("grid_delete", "t1", t, N, true);
await db.exec("update public.activity_reports set reference = 'Student tracker: Brian Cole' where id = 55");
assert.deepEqual(await about("t1", S), [56, 54, 52, 51]);
assert.deepEqual(await about("t1", S2), [55]);
// Tasks aren't among their pages: none.
await db.exec("update private.app_users set pages = '{students}' where id = 2");
assert.deepEqual(await about("t2", S), []);
await db.exec("update private.app_users set pages = null where id = 2");
await db.exec("delete from public.activity_reports where id between 51 and 56");

// ---- Deleted, archived, gone
await call("grid_delete", "t2", t, B, true);
assert.deepEqual((await call("task_records", "t1", 1)).tables[0].rows.map((r) => r.rec), [A]);
await call("grid_delete", "t2", t, B, false);
assert.deepEqual((await call("task_records", "t1", 1)).tables[0].rows.map((r) => r.rec), [A, B]);
await db.query("update private.grid_tables set archived_at = now() where id = $1", [t]);
assert.deepEqual((await call("task_records", "t2", 1)).other, 1);
await db.query("update private.grid_tables set archived_at = null where id = $1", [t]);
await db.exec("delete from public.activity_reports where id = 1");
assert.equal(await scalar("select count(*)::int from private.task_records where report_id = 1"), 0);

// ---- Records and files on a checklist's steps
await db.exec("alter table public.activity_reports add column checklist jsonb not null default '[]'::jsonb");
await db.exec(cut("20270101090000_visa_tasks", "create or replace function private.clean_match", "$function$;\n"));
for (let i = 0; i < 2; i++) await db.exec(sql("20270129090000_step_links"));
const step = (more) => ({ id: "s1", text: "Call the university", done: false, ...more });
const clean = (items) => scalar("select private.clean_checklist($1)", [JSON.stringify(items)]);
const kept = (before, now, role = "doer") => scalar("select private.keep_step_meta($1, $2, private.clean_checklist($3))",
  [role, JSON.stringify(before), JSON.stringify(now)]);
// Only which record it is: never the name an app may send along.
assert.deepEqual((await clean([step({ files: [7, 7, "8", -1, 9.5],
  records: [{ table: t, rec: A, name: "Offer 1" }, { table: t, rec: A }, { table: "x", rec: A }, { table: t, rec: "no" }, 4, null] })]))[0],
  step({ files: [7], records: [{ table: t, rec: A }] }));
const linked = [step({ files: [7], records: [{ table: t, rec: A }], payments: [3] })];
// An app from before this: as they were. Sent empty: taken off.
assert.deepEqual((await kept(linked, [step({ done: true })]))[0],
  step({ done: true, files: [7], records: [{ table: t, rec: A }] }));
assert.deepEqual((await kept(linked, [step({ files: [], records: [] })]))[0], step());
assert.deepEqual((await kept([], [step({ records: [{ table: t, rec: B }] })]))[0], step({ records: [{ table: t, rec: B }] }));
// A step's records are its task's too; taken off the task, it isn't put back.
await db.query("insert into public.activity_reports(id, user_id, description, status, checklist) values (70, 2, 'Steps', 'to_do', $1)",
  [JSON.stringify(linked)]);
const own = async () => (await call("task_records", "t2", 70)).tables.flatMap((x) => x.rows.map((r) => r.rec));
assert.deepEqual(await own(), [A]);
await call("task_record_set", "t2", 70, t, A, false);
await db.query("update public.activity_reports set checklist = $1 where id = 70",
  [JSON.stringify([...linked, { id: "s2", text: "Pay", done: false, records: [{ table: t, rec: B }, { table: t, rec: rec(999) }] }])]);
assert.deepEqual(await own(), [B]);
await db.exec("delete from public.activity_reports where id = 70");

// ---- Nobody but the functions reads them
for (const role of ["anon", "authenticated"]) {
  assert.equal(await scalar("select has_table_privilege($1, 'private.task_records', 'select')", [role]), false);
  for (const f of ["private.task_records_json(bigint, bigint)", "private.grid_main_fields(bigint, int)",
    "private.task_records_new(bigint, bigint, jsonb)", "private.student_record_tasks(bigint, text, text)"]) {
    assert.equal(await scalar("select has_function_privilege($1, $2, 'execute')", [role, f]), false);
  }
  for (const f of ["public.task_records(text, bigint)", "public.grid_record_tasks(text, bigint, text)"]) {
    assert.equal(await scalar("select has_function_privilege($1, $2, 'execute')", [role, f]), true);
  }
}
console.log("task records: fine");
