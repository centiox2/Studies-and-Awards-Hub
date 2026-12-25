import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Notifications on their own: the accounts, tasks and tables they look at
// are stand-ins; the push and settings migrations before this one are the
// real ones. Checks the list of kinds, titles and links from the server,
// that nobody sees (or is sent) what they may no longer open, the counts,
// what is read or put off until later, quiet hours, and what the phones
// are sent.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema cron;
create table cron.job(jobname text, jobid bigint generated always as identity);
create function cron.schedule(p_name text, text, text) returns bigint language sql as
  $$insert into cron.job(jobname) values (p_name) returning jobid$$;
create function cron.unschedule(bigint) returns boolean language sql as $$select true$$;
create schema vault;
create table vault.secrets(id uuid default gen_random_uuid(), name text, decrypted_secret text);
create view vault.decrypted_secrets as select * from vault.secrets;
create function vault.create_secret(text, text, text default null) returns void language sql as
  $$insert into vault.secrets(decrypted_secret, name) values ($1, $2)$$;
create schema net;
create table net.calls(url text);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int)
  returns bigint language sql as $$insert into net.calls values (url) returning 1::bigint$$;
create table private.app_users(
  id bigint primary key, full_name text, active boolean default true,
  department_id bigint, pages text[], notify_off text[] not null default '{}');
create table private.admin_tokens(token_hash text primary key, user_id bigint,
  expires_at timestamptz default now() + interval '1 day');
-- A token is "t" and the account's id.
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select u.id into v from private.app_users u
    join private.admin_tokens t on t.user_id = u.id
   where t.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
     and u.active and t.expires_at > now();
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
create table public.activity_reports(id bigint primary key, user_id bigint,
  reviewer_id bigint, description text, due_date date, report_date date,
  urgency text default 'normal', review text default 'none', status text default 'to_do');
create function private.can_see_task(p_user bigint, r public.activity_reports)
  returns boolean language sql as $$select r.user_id = p_user or r.reviewer_id = p_user$$;
create function private.can_review(p_user bigint, r public.activity_reports)
  returns boolean language sql as $$select coalesce(r.reviewer_id = p_user, false)$$;
create function private.report_json(r public.activity_reports) returns jsonb
  language sql as $$select to_jsonb(r)$$;
create function private.today() returns date language sql as
  $$select (now() at time zone 'Africa/Nairobi')::date$$;
create table private.grid_tables(id bigint primary key, archived_at timestamptz);
insert into private.grid_tables(id) values (12);
create table private.grid_access(user_id bigint, table_id bigint);
create function private.grid_level(p_user bigint, p_table bigint) returns int
  language sql as $$select count(*)::int from private.grid_access
    where user_id = p_user and table_id = p_table$$;
create table public.report_notifications(
  id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users(id) on delete cascade,
  kind text not null, report_id bigint references public.activity_reports(id) on delete cascade,
  actor_id bigint, body text not null default '', dedupe text unique,
  created_at timestamptz not null default now(), read_at timestamptz, student_id text,
  constraint report_notifications_kind_check check (kind in ('assigned', 'comment', 'mention',
    'reassigned', 'overdue', 'digest', 'follow_up', 'leave_decision')));
create function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint,
  p_body text default '', p_dedupe text default null) returns void language sql as $$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body, dedupe)
  select p_user, p_kind, p_report, p_actor, p_body, p_dedupe
   where p_user is distinct from p_actor
  on conflict (dedupe) do nothing;
$$;
insert into private.app_users(id, full_name, pages) values
  (1, 'Ellis', null), (2, 'Devon', null), (3, 'Tori', '{tables,todo}');
insert into private.admin_tokens(token_hash, user_id)
  select encode(extensions.digest('t' || id, 'sha256'), 'hex'), id from private.app_users;
insert into public.activity_reports(id, user_id, reviewer_id, description) values
  (10, 1, 2, 'Visa file'), (11, 2, null, 'Devon''s own');
-- One from before, to carry over.
insert into public.report_notifications(user_id, kind, body) values (1, 'digest', 'before');
`);
const run = (name) =>
  db.exec(readFileSync(`supabase/migrations/${name}.sql`, "utf8"));
await run("20261214090000_push_devices");
await run("20261225090000_notification_settings");
await run("20270114090000_notifications");
// Safe to run again.
await run("20270114090000_notifications");

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = (sql, args, code) =>
  assert.rejects(db.query(sql, args), (e) => {
    assert.match(e.message, new RegExp(code));
    return true;
  });
const list = (t) => scalar("select public.report_notifications($1)", [t]);
const badge = (t) => scalar("select public.report_badge($1)", [t]);
const claim = async () =>
  scalar("select public.push_claim((select decrypted_secret from vault.secrets where name = 'push_job_token'))");
const clear = () => db.exec("delete from public.report_notifications");
const open = (user, title, body, link, dedupe = null, kind = "test_kind", actor = 1) =>
  db.query("select private.notify_open($1, $2, $3, $4, $5, $6, $7)",
    [user, kind, actor, title, body, link, dedupe]);

// ----------------------------------------------------------- kinds
assert.equal((await list("t1")).length, 1, "the one from before is still there");
await fails("insert into public.report_notifications(user_id, kind) values (1, 'bogus')", [],
  "report_notifications_kind_fkey");
await clear();
// A kind is one row; its switches, list and pop-ups follow.
await db.exec(`insert into private.notification_kinds(kind, label, hint, pops_up, page, sort)
  values ('test_kind', 'A test', 'Now and then', true, null, 200)`);
await db.exec("insert into private.grid_access values (3, 12), (2, 12)");
await open(3, "Ellis commented on Jem", "@tori have a look", "sahub://table/12/recAAAAAAAAAAAAAA");
const [n] = await list("t3");
assert.equal(n.title, "Ellis commented on Jem");
assert.equal(n.body, "@tori have a look");
assert.equal(n.link, "sahub://table/12/recAAAAAAAAAAAAAA");
assert.equal(n.pops_up, true);
assert.equal(n.actor_name, "Ellis");
// Not to oneself, once per key, and a link elsewhere is dropped.
await open(1, "Myself", "", "");
assert.equal((await list("t1")).length, 0);
await open(2, "One", "", "https://example.com", "k1");
await open(2, "Two", "", "", "k1");
assert.deepEqual((await list("t2")).map((x) => [x.title, x.link]), [["One", ""]]);
// Settings: the new kind is there and can be switched off.
const prefs = await scalar("select public.user_notify_prefs('t3')");
assert.deepEqual(prefs.kinds.filter((k) => k.kind === "test_kind"),
  [{ kind: "test_kind", label: "A test", hint: "Now and then", pops_up: true }]);
assert.ok(!prefs.kinds.some((k) => k.kind === "assigned"), "not a page Tori has");
assert.ok(!prefs.kinds.some((k) => k.kind === "due_today"), "no longer sent");
await db.query("select public.user_notify_settings_set('t2', array['test_kind'], '{}', null, null, false, null)");
await open(2, "Three", "", "");
assert.equal((await list("t2")).length, 1, "switched off");
await db.query("select public.user_notify_settings_set('t2', '{}', '{}', null, null, false, null)");

// ------------------------------------ only what they may still open
await db.exec("delete from private.grid_access where user_id = 3");
assert.equal((await list("t3")).length, 0, "the table was taken away");
assert.equal((await badge("t3")).unread, 0);
await db.exec("insert into private.grid_access values (3, 12)");
assert.equal((await badge("t3")).unread, 1);
await clear();
await db.exec(`
  select private.notify(2, 'comment', 10, 1, 'About it');
  select private.notify(2, 'reassigned', 10, 1, 'Visa file');
  select private.notify(3, 'assigned', null, 1, 'Not their page');
  select private.notify(3, 'leave_decision', null, 1, 'Approved: Annual leave');`);
assert.equal((await list("t2")).length, 2);
await db.exec("update public.activity_reports set reviewer_id = null where id = 10");
assert.deepEqual((await list("t2")).map((x) => x.kind), ["reassigned"], "not their task any more");
assert.equal((await badge("t2")).unread, 1, "the count follows the list");
await db.exec("update public.activity_reports set reviewer_id = 2 where id = 10");
assert.deepEqual((await list("t3")).map((x) => x.kind), ["leave_decision"]);
const b3 = await badge("t3");
assert.deepEqual([b3.unread, b3.to_review, b3.needs_report], [1, 0, false]);
await fails("select public.report_notifications('t9')", [], "not_signed_in");

// ------------------------------------------- counts, reading, keeping
await clear();
await db.exec(`insert into public.report_notifications(user_id, kind, body, created_at)
  select 1, 'digest', 'old ' || i, now() - interval '100 days' from generate_series(1, 5) i;
  insert into public.report_notifications(user_id, kind, body, read_at)
  select 1, 'digest', 'read ' || i, now() from generate_series(1, 70) i;`);
let rows = await list("t1");
assert.equal(rows.filter((r) => !r.read).length, 5, "older unread ones are still in the list");
let b = await badge("t1");
assert.equal(b.unread, 5);
assert.equal(b.latest, Math.max(...rows.filter((r) => !r.read).map((r) => r.id)));
// Reading one keeps the other old unread ones.
await db.query("select public.report_notifications_read('t1', $1)", [[b.latest]]);
assert.equal((await badge("t1")).unread, 4);
// Not someone else's.
await db.query("select public.report_notifications_read('t2', null)");
assert.equal((await badge("t1")).unread, 4);
await db.query("select public.report_notifications_read('t1', null)");
b = await badge("t1");
assert.deepEqual([b.unread, b.latest], [0, 0]);

// ---------------------------------------------------------- later
await clear();
await db.exec("select private.notify(1, 'overdue', 10, null, 'Not sent: Visa file', 'due:10')");
const id = (await list("t1"))[0].id;
const later = (t, i, at) =>
  db.query(`select public.report_notification_later($1, $2, ${at})`, [t, i]);
await assert.rejects(later("t2", id, "now() + interval '1 hour'"), /unknown_notification/);
await assert.rejects(later("t1", id, "now() - interval '1 hour'"), /bad_time/);
await assert.rejects(later("t1", id, "now() + interval '60 days'"), /bad_time/);
await later("t1", id, "now() + interval '1 hour'");
assert.equal((await list("t1")).length, 0);
assert.equal((await badge("t1")).unread, 0);
assert.equal(await scalar("select private.notify_later_run()"), 0, "not yet");
// "Mark all read" and the clear-up leave it.
await db.query("select public.report_notifications_read('t1', null)");
// Undo.
await later("t1", id, "null");
assert.equal((await badge("t1")).unread, 1);
await later("t1", id, "now() + interval '1 hour'");
await db.exec("update public.report_notifications set remind_at = now() - interval '1 minute', pushed_at = now()");
assert.equal(await scalar("select private.notify_later_run()"), 1);
rows = await list("t1");
assert.equal(rows.length, 1);
assert.ok(rows[0].id > id, "back as a new one, so it pops up");
assert.equal(rows[0].read, false);
assert.equal(await scalar("select pushed_at is null from public.report_notifications"), true);
// The alert it came from isn't made a second time.
await db.exec("select private.notify(1, 'overdue', 10, null, 'Not sent: Visa file', 'due:10')");
assert.equal((await list("t1")).length, 1);

// ---------------------------------------------------------- phones
await clear();
const phone = (t, token, channel) =>
  scalar("select public.push_register($1, $2, 'android', $3)", [t, token, channel]);
assert.deepEqual(await phone("t1", "phone-of-ellis-000001", "sahub_alerts_v2_chime"),
  { ready: false, channel: "sahub_alerts_v2_chime" });
// An app from before asks without a channel; one that isn't ours is left out.
await db.query("select public.push_register(p_token => 't2', p_fcm_token => 'phone-of-devon-00001', p_platform => 'android')");
assert.equal((await phone("t3", "phone-of-tori-000001", "other; app")).channel, null);
await db.exec("insert into vault.secrets(name, decrypted_secret) values ('push_sender_url', 'https://x.example/functions/v1/push-sender')");
const woken = () => scalar("select count(*)::int from net.calls");
const before = await woken();
await db.exec("select private.notify(1, 'comment', 10, 2, 'only under the bell')");
assert.equal(await woken(), before);
await db.exec("select private.notify(1, 'mention', 10, 2, 'hello')");
assert.equal(await woken(), before + 1);
await open(3, "Ellis commented on Jem", "Look", "sahub://table/12");
await fails("select public.push_claim('wrong')", [], "not_allowed");
let sent = await claim();
assert.deepEqual(sent.map((s) => [s.user, s.kind, s.title, s.soon]), [
  [1, "mention", "", false], [3, "test_kind", "Ellis commented on Jem", false]]);
assert.deepEqual(sent[0].devices, [{ token: "phone-of-ellis-000001", channel: "sahub_alerts_v2_chime" }]);
assert.deepEqual(sent[0].tokens, ["phone-of-ellis-000001"], "as the sender before this one reads it");
assert.equal(sent[1].link, "sahub://table/12");
assert.deepEqual(await claim(), [], "once");
// Straight after another: told so, and makes no sound.
await db.exec("select private.notify(1, 'mention', 10, 2, 'again')");
assert.deepEqual((await claim()).map((s) => s.soon), [true]);
await db.exec("update public.report_notifications set pushed_at = now() - interval '1 minute'");
await db.exec("select private.notify(1, 'mention', 10, 2, 'later on')");
assert.deepEqual((await claim()).map((s) => s.soon), [false]);
// Nor about a table that was put away.
await db.exec("update private.grid_tables set archived_at = now()");
await open(3, "Put away", "", "sahub://table/12");
assert.deepEqual(await claim(), [], "table put away");
await db.exec("update private.grid_tables set archived_at = null; delete from public.report_notifications where title = 'Put away'");

// Nothing to someone who may not open it, or was switched off; nor in
// quiet hours or for a kind kept to the bell.
await db.exec("delete from private.grid_access where user_id = 3");
await open(3, "Taken away", "", "sahub://table/12");
await db.exec("update private.app_users set active = false where id = 1");
await db.exec("select private.notify(1, 'mention', 10, 2, 'left')");
assert.deepEqual(await claim(), []);
await db.exec(`update private.app_users set active = true, quiet_from = m, quiet_to = (m + 60) % 1440
  from (select (extract(hour from l) * 60 + extract(minute from l))::int as m
          from (select now() at time zone 'Africa/Nairobi' as l) x) t where id = 1`);
assert.deepEqual(await claim(), [], "quiet hours");
await db.exec("update private.app_users set quiet_from = null, quiet_to = null, notify_push_off = '{mention}' where id = 1");
assert.deepEqual(await claim(), [], "kept to the bell");
// Signed out: the phone goes with the sign-in.
await db.exec("update private.app_users set notify_push_off = '{}' where id = 1");
await db.exec("delete from private.admin_tokens where user_id = 1");
assert.deepEqual(await claim(), []);

// --------------------------------------------------- who may call what
for (const [fn, who, may] of [
  ["public.push_claim(text)", "anon", false],
  ["public.push_claim(text)", "service_role", true],
  ["public.push_register(text, text, text, text)", "anon", true],
  ["public.report_notification_later(text, bigint, timestamptz)", "anon", true],
  ["private.notify_open(bigint, text, bigint, text, text, text, text)", "anon", false],
  ["private.notify_later_run()", "authenticated", false],
  ["private.notification_visible(bigint, public.report_notifications)", "anon", false],
]) {
  assert.equal(await scalar("select has_function_privilege($1, $2, 'execute')", [who, fn]), may, `${fn} ${who}`);
}
assert.equal(await scalar("select has_table_privilege('anon', 'private.notification_kinds', 'select')"), false);
assert.equal(await scalar("select count(*)::int from cron.job where jobname = 'notify-later'"), 2);
console.log("Notifications: all checks passed.");
