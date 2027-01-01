import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// App insights: usage is kept only when switched on, as codes and by role;
// a batch sent twice counts once; errors are grouped over versions, fixed
// and back; the admins are told; who is removed after 30 days.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon; create role authenticated;
create schema extensions; create extension pgcrypto with schema extensions;
create schema private;
create table private.account_roles(id bigint primary key, name text);
create table private.app_users(id bigint primary key, full_name text, role text default 'team',
  role_id bigint, active boolean default true, notify_off text[] not null default '{}');
create table private.admin_tokens(token_hash text primary key, user_id bigint, role text,
  expires_at timestamptz default now() + interval '1 day');
create table private.notification_kinds(kind text primary key, label text, hint text,
  pops_up boolean, page text, sort int);
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint, kind text, title text, body text, link text, dedupe text unique,
  created_at timestamptz default now(), read_at timestamptz);
create function private.notify_open(p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null)
returns void language sql as $$
  insert into public.report_notifications (user_id, kind, title, body, link, dedupe)
  values (p_user, p_kind, p_title, p_body, p_link, p_dedupe) on conflict (dedupe) do nothing $$;
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select t.user_id into v from private.admin_tokens t join private.app_users u on u.id = t.user_id and u.active
   where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  if v is null then raise exception 'not_signed_in'; end if;
  perform set_config('app.actor', (select full_name from private.app_users where id = v), true);
  return v;
end $$;
create function private.token_role(p_token text) returns text language sql as
  $$select role from private.app_users where id = private.token_user(p_token)$$;
create table private.error_reports (id bigserial primary key, first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(), count integer not null default 1,
  fingerprint text not null unique, message text not null, stack text not null default '',
  app_version text not null default '', platform text not null default '', who text not null default '',
  context text not null default '', source text not null default '');
create table private.news_runs(started_at timestamptz);
create table private.ai_summary_jobs(input_snapshot jsonb, status text, created_at timestamptz);
create table private.audit_log(at timestamptz);
create schema cron; create table cron.job_run_details(start_time timestamptz);
insert into private.account_roles values (1, 'Adviser'), (2, 'Lone role');
insert into private.app_users(id, full_name, role, role_id) values
  (1, 'Amina', 'admin', null), (2, 'Ellis', 'team', 1), (3, 'Noor', 'team', 1),
  (4, 'Sam', 'team', 1), (5, 'Kit', 'team', 2), (6, 'Ari', 'admin', null);
insert into private.app_users(id, full_name, active) values (7, 'Gone', false);
insert into private.admin_tokens(token_hash, user_id)
  select encode(extensions.digest('t' || id, 'sha256'), 'hex'), id from private.app_users;
insert into private.error_reports(fingerprint, message, stack, app_version, who)
  values ('old', 'StateError', 'a · package:x/a.dart:10:2', '3.54.0', 'Ellis');
`);
const sql = readFileSync("supabase/migrations/20270213090000_app_insights.sql", "utf8");
await db.exec(sql);
await db.exec(sql); // Twice does no harm.

const q = async (s, p = []) => (await db.query(s, p)).rows;
const call = async (name, ...args) =>
  Object.values((await q(`select public.${name}(${args.map((_, i) => `$${i + 1}`).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a))))[0])[0];
const refuses = (p, why) => assert.rejects(p, (e) => e.message.includes(why) || assert.fail(e.message));
const n = async (s) => Number(Object.values((await q(s))[0])[0]);

// ---- Off until an admin switches it on.
const batch = (code, no, more = {}) => ({
  code, n: no, platform: "windows", version: "4.0.0", ago: 120,
  counts: [["page", "revenue", 2, 90], ["feature", "revenue/add", 3, 0], ["move", "start>revenue", 1, 0],
    ["form", "payment", 2, 40], ["form_done", "payment", 1, 0]],
  steps: [[0, "page", "start"], [5, "page", "revenue"], [9, "tap", "add"], [20, "error", ""]], ...more });
assert.deepEqual(await call("usage_state", "t2"), { on: false });
assert.deepEqual(await call("usage_add", "t2", batch("abcdefgh1", 1)), { on: false });
assert.equal(await n("select count(*) from private.usage_daily"), 0);
await refuses(call("usage_switch", "t2", true), "not_allowed");
assert.deepEqual(await call("usage_switch", "t1", true), { on: true });
assert.deepEqual(await call("usage_state", "t2"), { on: true });
await refuses(call("usage_state", "t7"), "not_signed_in");

// ---- Counted, once however often it is sent.
await call("usage_add", "t2", batch("abcdefgh1", 1));
await call("usage_add", "t2", batch("abcdefgh1", 1));
await call("usage_add", "t2", batch("abcdefgh1", 2, { steps: [[300, "page", "tables"]] }));
await call("usage_add", "t3", batch("abcdefgh1", 1, { platform: "android" })); // Another's own visit.
await call("usage_add", "t5", batch("zzzzzzzz5", 1));
// Nothing but codes gets in: no spaces, capitals first or odd kinds.
await call("usage_add", "t5", batch("zzzzzzzz5", 2, {
  counts: [["page", "Ellis Example", 1, 1], ["feature", "a b", 1, 1], ["typed", "x", 1, 1], ["people", "x", 9, 0],
    "junk", ["page", "news", "many", -4], ["page", "news", 99999, 99999]],
  steps: [[1, "tap", "Ellis Example"], [1, "typed", "x"], ["x", "tap", "y"], "junk", [2, "tap", "ok"]] }));
assert.equal(await n("select count(*) from private.usage_daily where name ~ '[ ]|Ellis' or kind = 'people'"), 0);
assert.deepEqual(await q("select uses, seconds from private.usage_daily where name = 'news'"), [{ uses: 5000, seconds: 7200 }]);
for (const bad of [{ code: "A!" }, { n: -1 }, { platform: "" }, { counts: {} }, { steps: null }, { ago: "x" },
  { steps: Array(501).fill([1, "tap", "x"]) }]) await refuses(call("usage_add", "t2", batch("abcdefgh2", 1, bad)), "bad_usage");

// ---- The look: admins only; by role, a rare one as Other, never a name.
await refuses(call("usage_overview", "t2", 30, null, null), "not_allowed");
let o = await call("usage_overview", "t1", 7, null, null);
assert.equal(o.people, 3);
assert.deepEqual(o.roles, ["Adviser", "Other"]);
assert.deepEqual(o.platforms, ["android", "windows"]);
assert.ok(!/Ellis|Noor|Kit|[0-9a-f]{64}/.test(JSON.stringify(o)));
assert.deepEqual(o.daily.length, 1);
assert.deepEqual(o.daily[0].slice(1, 3), [3, 3]); // people, opened
assert.deepEqual(o.pages.find((p) => p[0] === "revenue"), ["revenue", 8, 360, 3, 0]);
assert.deepEqual(o.features, [["revenue/add", 12, 3, 0]]);
assert.deepEqual(o.moves, [["start>revenue", 4]]);
assert.deepEqual(o.forms, [["payment", 8, 4, 160]]);
assert.equal(o.hours.length, 1);
assert.equal((await call("usage_overview", "t1", 7, "Adviser", "android")).people, 1);
assert.deepEqual((await call("usage_overview", "t1", 7, "Nobody", null)).pages, []);

// ---- Visits: the hour, the way through, then the steps.
await refuses(call("usage_visits", "t2", null, null, false), "not_allowed");
await refuses(call("usage_visit", "t2", 1), "not_allowed");
let visits = await call("usage_visits", "t1", "Adviser", "windows", false);
assert.equal(visits.length, 1);
assert.deepEqual([visits[0].route, visits[0].pages, visits[0].errors, visits[0].steps], [["start", "revenue", "tables"], 3, 1, 5]);
assert.match(visits[0].started, /:00:00/);
assert.ok(!("who" in visits[0]));
assert.deepEqual((await call("usage_visit", "t1", visits[0].id)).at(-1), [300, "page", "tables"]);
assert.deepEqual(await call("usage_visits", "t1", "Nobody", null, false), []);

// ---- After 30 days who is gone, the numbers stay.
await db.exec("update private.usage_daily set day = day - 40; update private.usage_sessions set started = now() - interval '31 days'");
await q("select private.housekeeping()"); await q("select private.housekeeping()");
assert.equal(await n("select count(*) from private.usage_daily where who <> ''"), 0);
assert.equal(await n("select count(*) from private.usage_sessions"), 0);
o = await call("usage_overview", "t1", 90, null, null);
assert.equal(o.daily[0][1], 3, "how many people stays");
assert.deepEqual(o.pages.find((p) => p[0] === "revenue"), ["revenue", 8, 360, 0, 0]);
assert.equal((await call("usage_overview", "t1", 90, null, "android")).daily[0][1], 1);
// As the time before.
assert.deepEqual((await call("usage_overview", "t1", 30, null, null)).pages.find((p) => p[0] === "revenue"), ["revenue", 0, 0, 0, 8]);

// ---- Errors: one problem over versions; who met it; told once.
const told = (kind) => q("select user_id, title, body, link from public.report_notifications where kind = $1 order by id", [kind]);
const err = (who, version, line, more = {}) => call("report_error", who,
  { message: "RangeError", stack: `b · package:x/b.dart:${line}:7`, version, platform: "Windows", source: "unhandledError", ...more });
await err("t2", "4.0.0", 12); await err("t3", "4.0.0", 12); await err("t3", "4.0.1", 48);
let t = await told("app_error");
assert.deepEqual(t.map((x) => x.user_id), [1, 6]);
assert.equal(t[0].link, "sahub://page/appInsights");
await refuses(call("error_groups", "t2"), "not_allowed");
const group = async () => (await call("error_groups", "t1")).find((g) => g.message === "RangeError");
let g = await group();
assert.deepEqual([g.count, g.people, g.versions, g.who.length], [3, 2, ["4.0.1", "4.0.0"], 2]);
assert.equal((await call("error_groups", "t1")).length, 2, "what was there before is listed too");
// Fixed: an older version meeting it again doesn't bring it back, a newer one does, and that is told.
await refuses(call("error_fix", "t2", g.grp, true), "not_allowed");
await call("error_fix", "t1", g.grp, true);
await err("t2", "4.0.1", 48); await err("t2", "4.0.0", 12);
g = await group();
assert.deepEqual([g.back, g.fixed_version, g.fixed_by], [false, "4.0.1", "Amina"]);
assert.equal((await told("app_error")).length, 2);
await err("t2", "4.0.10", 50); await err("t2", "4.0.10", 50);
assert.equal((await group()).back, true);
t = await told("app_error");
assert.equal(t.length, 4);
assert.match(t[3].title, /back/);
await call("error_fix", "t1", g.grp, false);
assert.equal((await group()).fixed_at, null);
// The app having closed or stood still is listed, not told.
await err("t2", "4.0.0", 1, { message: "Closed unexpectedly", source: "ended" });
assert.equal((await told("app_error")).length, 4);
// One that waited on the device keeps its time; nonsense is now.
await err("t2", "4.0.0", 1, { message: "Waited", at: Math.floor(Date.now() / 1000) - 86400 });
await err("t2", "4.0.0", 1, { message: "Odd", at: "soon" });
const age = async (m) => n(`select extract(epoch from now() - last_seen) from private.error_reports where message = '${m}'`);
assert.ok(Math.abs((await age("Waited")) - 86400) < 60);
assert.ok((await age("Odd")) < 60);
// Ten a day at most.
for (let i = 0; i < 15; i++) await err("t2", "4.0.0", 1, { message: `Many ${i}` });
assert.equal(new Set((await q("select split_part(dedupe, ':', 2) g from public.report_notifications where kind = 'app_error'")).map((r) => r.g)).size, 10);
// Not signed in: nothing.
const before = await n("select count(*) from private.error_reports");
await call("report_error", null, { message: "x" }); await call("report_error", "nope", { message: "x" });
assert.equal(await n("select count(*) from private.error_reports"), before);

// ---- Notes from the team.
await refuses(call("app_note_add", "t2", "revenue", "  "), "empty_note");
await refuses(call("app_note_add", "t2", "revenue", "x".repeat(1001)), "note_too_long");
await call("app_note_add", "t2", "revenue", " The list jumps ", "Windows", "4.0.0");
await call("app_note_add", "t2", "not a page!", "More");
await refuses(call("app_notes", "t2"), "not_allowed");
let notes = await call("app_notes", "t1");
assert.deepEqual(notes.map((x) => [x.who, x.page, x.body, x.done]),
  [["Ellis", "", "More", false], ["Ellis", "revenue", "The list jumps", false]]);
assert.equal((await told("app_note")).length, 4);
await refuses(call("app_note_done", "t2", notes[1].id, true), "not_allowed");
await call("app_note_done", "t1", notes[0].id, true);
assert.equal((await call("app_notes", "t1"))[1].done, true);
for (let i = 0; i < 18; i++) await call("app_note_add", "t2", "", `n${i}`);
await refuses(call("app_note_add", "t2", "", "one more"), "too_many_notes");

// ---- Off again: nothing more is kept.
await call("usage_switch", "t1", false);
const rows = await n("select sum(uses) from private.usage_daily");
await call("usage_add", "t2", batch("abcdefgh9", 1));
assert.equal(await n("select sum(uses) from private.usage_daily"), rows);
assert.equal((await call("usage_overview", "t1", 90, null, null)).on_since, null);
// The app's own role reaches the functions, never the tables.
assert.equal(await n(`select count(*) from information_schema.role_table_grants
  where table_schema = 'private' and grantee in ('anon', 'authenticated')`), 0);
console.log("app insights: all passed");
