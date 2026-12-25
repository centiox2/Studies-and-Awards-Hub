import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { existsSync, readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Comments on a record, following one, and what others changed since a
// person last looked (20270115090000_grid_social.sql): who may, who is told
// and what they're told, that a sensitive column is never given away, that
// a copy that changed nothing isn't a change, and what deleting a record,
// an account or a practice copy leaves.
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
create function private.require_page(p text, q text) returns void language sql as $$ select $$;
create table public.activity_reports(id bigint primary key, description text, urgency text, user_id bigint,
  review text, status text, due_date date, reviewer_id bigint, report_date date);
create function private.can_see_task(u bigint, r public.activity_reports) returns boolean language sql as $$ select true $$;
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

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const A = rec(1), B = rec(2), C = rec(3);
/** What the bell got since the last look. */
const told = async () => {
  const { rows } = await db.query(
    "select user_id as u, kind, title, body, actor_id as by, link from public.report_notifications order by id");
  await db.exec("delete from public.report_notifications");
  return rows;
};
const peek = async () => (await db.query("select user_id as u, body from public.report_notifications order by id")).rows;
/** The bundle's few minutes, over. */
const run = async () => {
  await db.exec("update private.grid_follow_due set last_at = now() - interval '4 minutes'");
  return scalar("select private.grid_follow_run()");
};

// ---- A table: Ada manages, Ellis edits, Tori (a director) looks, Jem has none
const t = await call("grid_table_save", "t1", { name: "Applications" });
const name = String(await scalar("select id from private.grid_fields where table_id = $1", [t]));
const field = async (n, extra = {}) => String(await call("grid_field_save", "t1", t, { name: n, type: "text", ...extra }));
const status = await field("Status"), notes = await field("Notes"), secret = await field("Account no", { sensitive: true });
const access = (...rules) => call("grid_access_set", "t1", t, rules);
await access({ user: 2, level: 2 }, { user: 3, level: 1 }, { user: 4, level: 3 });
for (const [r, n] of [[A, "Wren Hale"], [B, "Ola Birch"], [C, "Kit Marsh"]]) await call("grid_add", "t1", t, r, { [name]: n });
const put = async (who, r, column, to) => call("grid_save", who, t, r, { [column]: {
  from: (await scalar("select cells from private.grid_rows where table_id = $1 and rec = $2", [t, r]))[column] ?? null, to } });

const to = (table, r) => `sahub://table/${table}${r ? "/" + r : ""}`;

// ---- Comments: whoever sees the table; nobody else learns it's there
const said = (x) => x.comments.map((c) => c.body);
let out = await call("grid_comment_add", "t3", t, A, "  Called the school, @ELLIS please check.\n", "k1");
assert.deepEqual(said(out), ["Called the school, @ELLIS please check."]);
assert.deepEqual([out.comments[0].who, out.comments[0].mine, out.comments[0].may_delete, out.comments[0].edited],
  ["Devon Moss", true, true, false]);
assert.equal(out.following, true);
// Only those who see the table can be mentioned; not oneself, nor who left.
assert.deepEqual(out.people.map((p) => p.username), ["ada", "ellis", "tori.w"]);
assert.deepEqual(await told(), [{ u: 2, kind: "grid_comment", by: 3, link: to(t, A) + "/comments",
  title: "Devon Moss mentioned you on Wren Hale (Applications)", body: "Called the school, @ELLIS please check." }]);
// Sent twice: there once, and nobody is told again.
out = await call("grid_comment_add", "t3", t, A, "Called the school, @ELLIS please check.", "k1");
assert.equal(out.comments.length, 1);
assert.deepEqual(await told(), []);
// A director may too, though they can change nothing else.
await call("grid_comment_add", "t4", t, A, "Thanks. Not an @ in x@jem or @jem, @gone, @nobody.", "k1");
// Devon wrote and Ellis was mentioned, so both follow; Jem and Gil hear nothing.
assert.deepEqual((await told()).map((n) => [n.u, n.title]).sort(),
  [2, 3].map((u) => [u, "Tori Wells commented on Wren Hale (Applications)"]));
for (const f of [["grid_comments", t, A], ["grid_comment_add", t, A, "Hi"], ["grid_marks", t],
  ["grid_seen_set", t, A], ["grid_follow_set", t, A, true]]) {
  await fails(call(f[0], "t5", ...f.slice(1)), "unknown_table");
}
for (const [text, code] of [["  \n ", "comment_empty"], [null, "comment_empty"], ["x".repeat(2001), "comment_too_long"]]) {
  await fails(call("grid_comment_add", "t3", t, A, text), code);
}
await fails(call("grid_comment_add", "t3", t, rec(77), "Hi"), "unknown_record");
await fails(call("grid_comments", "t3", t, rec(77)), "unknown_record");

// One's own can be changed; those named now are told, the others not again.
const mine = (await call("grid_comments", "t3", t, A)).comments[0];

await call("grid_comment_add", "t2", t, B, "Private words here", "k9");
await told();
await call("grid_comment_add", "t1", t, B, "For @ellis: secret words", "k2");
const own = (await call("grid_comments", "t1", t, B)).comments[1];
out = await call("grid_comment_edit", "t1", own.id, "For @ellis and @devon: nothing");
assert.equal(out.comments[1].edited, true);
assert.deepEqual((await told()).map((n) => [n.u, n.body]), [
  [2, "For @ellis and @devon: nothing"], [3, "For @ellis and @devon: nothing"]]);
await call("grid_comment_edit", "t1", own.id, "For @ellis and @devon: nothing"); // The same.
await fails(call("grid_comment_edit", "t1", mine.id, "Mine now"), "not_allowed");
await fails(call("grid_comment_edit", "t5", mine.id, "Mine now"), "unknown_comment");
await fails(call("grid_comment_delete", "t2", mine.id), "not_allowed");
await fails(call("grid_comment_delete", "t5", mine.id), "unknown_comment");
await fails(call("grid_comment_delete", "t1", 9999), "unknown_comment");
// Deleted by its writer, or by who manages the table; gone from the bell too.
await call("grid_comment_add", "t3", t, B, "Oops @ellis", "k3");
assert.equal((await peek()).filter((n) => n.body.includes("Oops")).length, 2);
const oops = (await call("grid_comments", "t3", t, B)).comments.at(-1);
await call("grid_comment_delete", "t3", oops.id);
assert.equal((await peek()).filter((n) => n.body.includes("Oops")).length, 0);
out = await call("grid_comment_delete", "t1", mine.id);
assert.deepEqual(out.comments.map((c) => c.who), ["Tori Wells"]);
assert.deepEqual((await call("grid_marks", "t2", t)).comments, { [A]: 1, [B]: 2 });
// Those who have the table open notice: its number went up.
const v = await scalar("select version from private.grid_versions where table_id = $1", [t]);
await call("grid_comment_add", "t3", t, C, "Hello", "k4");
assert.equal(await scalar("select version from private.grid_versions where table_id = $1", [t]), v + 1);
// Nothing of it reaches the records or their history.
assert.equal(await scalar("select count(*)::int from private.grid_history where table_id = $1", [t]), 3);
await told();

// ---- What others changed: nothing at first, never one's own
await db.exec("delete from private.grid_seen");
let marks = await call("grid_marks", "t2", t, true);
assert.deepEqual(marks.changed, []);
assert.deepEqual(marks.follows.sort(), [A, B]);
await call("grid_marks", "t3", t, true);
await call("grid_marks", "t1", t, true);
await put("t2", A, status, "New");
await put("t2", B, status, "New");
const changed = async (who) => (await call("grid_marks", who, t)).changed;
assert.deepEqual(await changed("t2"), []);
assert.deepEqual(await changed("t3"), [B, A]);
assert.deepEqual(await call("grid_news", "t3"), [t]);
assert.deepEqual(await call("grid_news", "t2"), []);
assert.deepEqual(await call("grid_news", "t5"), []);
// Opened: its tab says nothing, the records still do until looked at.
marks = await call("grid_marks", "t3", t, true);
assert.deepEqual(marks.changed, [B, A]);
assert.deepEqual(await call("grid_news", "t3"), []);
// A change the app hadn't got yet when the person looked still shows.
await put("t2", A, notes, "Sent");
await call("grid_seen_set", "t3", t, A, marks.upto);
assert.deepEqual(await changed("t3"), [A, B]);
await call("grid_seen_set", "t3", t, A, (await call("grid_marks", "t3", t)).upto);
assert.deepEqual(await changed("t3"), [B]);
assert.equal(await scalar("select count(*)::int from private.grid_seen_recs"), 1);
// The last one: one mark for the table is all that's kept.
await call("grid_seen_set", "t3", t, B, null);
assert.deepEqual(await changed("t3"), []);
assert.equal(await scalar("select count(*)::int from private.grid_seen_recs"), 0);
// Mark all as seen.
await put("t2", A, notes, "Again"); await put("t2", C, notes, "Again");
assert.equal((await changed("t3")).length, 2);
await call("grid_seen_set", "t3", t, null, null);
assert.deepEqual(await changed("t3"), []);
// A sensitive column: only those who see it are shown that something changed.
await put("t1", A, secret, "0011");
await db.query("update private.grid_seen set upto = 0, opened = 0 where user_id = 1");
await call("grid_marks", "t2", t, true); await call("grid_seen_set", "t2", t);
await call("grid_marks", "t3", t, true);
await put("t1", B, secret, "0022");
assert.deepEqual(await changed("t2"), []);
assert.deepEqual(await call("grid_news", "t3"), []);
await access({ user: 2, level: 3 }, { user: 3, level: 1 }, { user: 4, level: 3 });
assert.deepEqual(await changed("t2"), [B]);
await access({ user: 2, level: 2 }, { user: 3, level: 1 }, { user: 4, level: 3 });
assert.deepEqual(await changed("t2"), []);
// Old changes aren't news, nor are deleted records.
await put("t1", B, status, "Old");
await db.query("update private.grid_history set at = now() - interval '40 days' where rec = $1", [B]);
assert.deepEqual(await changed("t2"), []);

// ---- Following: bundled, by name of the field, never one's own
await db.exec("delete from private.grid_follow_due; delete from private.grid_follows");
await told();
assert.equal(await call("grid_follow_set", "t3", t, A, true), true);
await call("grid_follow_set", "t2", t, A, true);
await put("t1", A, status, "One"); await put("t1", A, status, "Two"); await put("t1", A, notes, "Three");
await put("t2", A, name, "Wren H");
await put("t1", A, secret, "9999");
// Not yet: it may go on.
assert.equal(await scalar("select private.grid_follow_run()"), 0);
assert.equal(await run(), 2);
const sent = await told();
assert.deepEqual(sent.map((n) => [n.u, n.kind, n.link, n.title, n.body]).sort(), [
  [2, "grid_follow", to(t, A), "Wren H (Applications) was changed", "Ada Admin changed Status and Notes."],
  [3, "grid_follow", to(t, A), "Wren H (Applications) was changed", "Ada Admin changed Status and Notes. Ellis Ndege changed Name."]]);
assert.equal(await run(), 0);
// Only a sensitive column: those who can't see it hear nothing at all.
await put("t1", A, secret, "8888");
assert.equal(await run(), 0);
// Someone who manages the table does.
await call("grid_follow_set", "t1", t, A, true);
await db.exec("update private.app_users set role = 'admin' where id = 2");
await put("t2", A, secret, "7777");
assert.equal(await run(), 1);
assert.match((await told())[0].body, /Ellis Ndege changed Account no\.$/);
await db.exec("update private.app_users set role = 'team' where id = 2");
await call("grid_follow_set", "t1", t, A, false);
// It goes on changing: told after 15 minutes all the same.
await put("t1", A, status, "Busy");
await db.exec("update private.grid_follow_due set first_at = now() - interval '16 minutes'");
assert.equal(await scalar("select private.grid_follow_run()"), 2);
// Stopped: nothing more, and a comment of theirs doesn't start it again.
await call("grid_follow_set", "t3", t, A, false);
await call("grid_comment_add", "t3", t, A, "Just this", "k5");
assert.equal((await call("grid_comments", "t3", t, A)).following, false);
await told();
await put("t1", A, status, "Quiet");
assert.equal(await run(), 1);
assert.deepEqual((await told()).map((n) => n.u), [2]);
// Followed again: from now on only.
await call("grid_follow_set", "t3", t, A, true);
await put("t1", A, notes, "Fresh");
await run();
assert.match((await told()).find((n) => n.u === 3).body, /Ada Admin changed Notes\.$/);
// The table was taken away: no more, and nothing of the meantime later.
await access({ user: 2, level: 2 });
await put("t1", A, status, "Hidden");
await run();
assert.deepEqual((await told()).map((n) => n.u), [2]);
await call("grid_comment_add", "t1", t, A, "Hey @devon", "k6");
assert.deepEqual((await told()).map((n) => n.u), [2]);
await access({ user: 2, level: 2 }, { user: 3, level: 1 });
await put("t1", A, notes, "Back");
await run();
assert.match((await told()).find((n) => n.u === 3).body, /^Ada Admin changed Notes\.$/);
// An archived table is quiet.
await call("grid_table_save", "t1", { id: t, archived: true });
await put("t1", A, notes, "Archived");
assert.equal(await run(), 0);
await call("grid_table_save", "t1", { id: t, archived: false });
// Switched off by the person.
await db.exec("update private.app_users set notify_off = '{grid_follow}' where id = 3");
await put("t1", A, notes, "Off");
await run();
assert.deepEqual((await told()).map((n) => n.u), [2]);
await db.exec("update private.app_users set notify_off = '{}' where id = 3");

// ---- The list and the pop-ups have them, until the table is taken away
if (whole) {
  await call("grid_comment_add", "t1", t, A, "Look @devon", "k7");
  const list = await call("report_notifications", "t3");
  assert.deepEqual([list[0].kind, list[0].link, list[0].pops_up], ["grid_comment", to(t, A) + "/comments", true]);
  await access({ user: 2, level: 2 });
  assert.deepEqual(await call("report_notifications", "t3"), []);
  assert.deepEqual((await call("push_claim", "job")).map((c) => [c.kind, c.link]), [["grid_comment", to(t, A) + "/comments"]]);
  await access({ user: 2, level: 2 }, { user: 3, level: 1 });
  await told();
}

// ---- A record deleted keeps its comments, and has them again when put back
const before = (await call("grid_comments", "t2", t, A)).comments;
await call("grid_delete", "t2", t, A, true);
await run();
assert.match((await told()).find((n) => n.u === 3).body, /Ellis Ndege deleted the record\.$/);
for (const p of [call("grid_comments", "t2", t, A), call("grid_comment_add", "t2", t, A, "Hi"),
  call("grid_follow_set", "t2", t, A, true), call("grid_comment_delete", "t1", before[0].id)]) await fails(p, "unknown_record");
await call("grid_marks", "t3", t, true);
assert.ok(!(await changed("t3")).includes(A));
await call("grid_delete", "t2", t, A, false);
assert.deepEqual((await call("grid_comments", "t2", t, A)).comments, before);
await run(); await told();

// ---- An account deleted: its comments stay, with its name
await db.exec("delete from private.app_users where id = 4");
const left = (await call("grid_comments", "t2", t, A)).comments[0];
assert.deepEqual([left.who, left.user_id, left.mine], ["Tori Wells", null, false]);
await call("grid_comment_delete", "t1", left.id);

// ---- A copy from Airtable: many at once are told as one; none that changed nothing
const air = await scalar(`insert into private.grid_tables(name, source, airtable_id) values ('Visas', 'airtable', 'tblV') returning id`);
const fName = String(await scalar(`insert into private.grid_fields(table_id, name, type, airtable_id, position)
  values ($1, 'Name', 'text', 'fldN', 1) returning id`, [air]));
await call("grid_access_set", "t1", air, [{ user: 3, level: 1 }]);
const copy = async (n, text) => {
  for (let i = 1; i <= n; i++) {
    await db.query("insert into private.grid_staged(table_id, rec, raw, position) values ($1, $2, $3, $4)",
      [air, rec(i), JSON.stringify({ fldN: text + i }), i]);
  }
  return scalar("select private.grid_apply_staged($1)", [air]);
};
await copy(8, "Case ");
await call("grid_marks", "t3", air, true);
for (let i = 1; i <= 6; i++) await call("grid_follow_set", "t3", air, rec(i), true);
const quiet = await copy(8, "Case ");
assert.equal(quiet.changed, 0);
assert.equal(await run(), 0);
assert.deepEqual((await call("grid_marks", "t3", air)).changed, []);
await copy(8, "File ");
assert.equal((await call("grid_marks", "t3", air)).changed.length, 8);
assert.deepEqual(await call("grid_news", "t3"), [t, air]); // The first: put back, above.
assert.equal(await run(), 1);
const many = await told();
assert.equal(many.length, 1);
assert.deepEqual([many[0].link, many[0].title], [to(air), "6 records you follow in Visas changed"]);
assert.match(many[0].body, /^File \d, File \d and 4 more$/);
// One by one it's Airtable that did it.
await copy(8, "File ");
await db.query("select private.grid_take($1, $2, '{\"fldN\": \"Solo\"}', now())", [air, rec(2)]);
assert.equal(await run(), 1);
const solo = (await told())[0];
assert.deepEqual([solo.title, solo.body], ["Solo (Visas) was changed", "Airtable changed Name."]);
assert.equal(await scalar("select cells->>$2 from private.grid_rows where table_id = $1 and rec = $3", [air, fName, rec(2)]), "Solo");

// ---- Practice started again: a new copy, without what was said in the old one
const p = await call("grid_practice_make", "t1", t);
await call("grid_comment_add", "t1", p, A, "Trying", "k8");
await call("grid_practice_make", "t1", t);
assert.deepEqual((await call("grid_comments", "t1", p, A)).comments, []);
await call("grid_comment_add", "t1", p, A, "Trying", "k10");
await call("grid_practice_remove", "t1", p);
assert.equal(await scalar("select count(*)::int from private.grid_comments where table_id = $1", [p]), 0);
assert.ok((await call("grid_comments", "t1", t, A)).comments.length > 0);

// ---- Nobody reaches the tables or the helpers but through these
for (const f of ["grid_follow_run()", "grid_follow_auto(bigint, bigint, text)", "grid_unseen(bigint, int, bigint, bigint, int)"]) {
  assert.equal(await scalar(`select has_function_privilege('anon', 'private.${f}', 'execute')`), false);
}
assert.equal(await scalar("select has_function_privilege('anon', 'public.grid_comment_add(text, bigint, text, text, text)', 'execute')"), true);
assert.equal(await scalar("select has_table_privilege('anon', 'private.grid_comments', 'select')"), false);
console.log("grid_social: ok");
