import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";
import { placedTitle, wording } from "../supabase/functions/push-sender/send.ts";

// Windows notifications with the app closed (20270214090000_notify_agent):
// the computer's own key and what ends it, what it is told and what not, the
// same words as the phones get, several at once, quiet hours, and to-dos
// whose time has come. Accounts and tasks are stand-ins.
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
  department_id bigint, pages text[], must_change boolean not null default false, notify_off text[] not null default '{}');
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
await db.exec(`
create table private.reached(user_id bigint);
create function private.chat_reached(p_user bigint) returns void language sql as
  $$insert into private.reached values (p_user)$$;
create function private.inbox_told(p_kind text, p_link text, p_body text) returns text
  language sql as $$select case when p_kind = 'message' then 'opened: ' || p_body else p_body end$$;
create table public.todo_items(user_id bigint, id bigint, title text, done boolean default false,
  deleted boolean default false, extra jsonb default '{}');
`);
await db.exec("insert into private.notification_kinds(kind, label) values ('message', 'Messages') on conflict do nothing");
await run("20270214090000_notify_agent");
// Safe to run again.
await run("20270214090000_notify_agent");

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const news = (key, after = null, todos = null) =>
  scalar("select public.agent_news($1, $2, $3, '4.0.0')", [key, after, todos]);
const enroll = async (t) => (await scalar("select public.agent_enroll($1)", [t])).key;
const tell = (user, kind, body = "", task = null, actor = 1) =>
  db.query("select private.notify($1, $2, $3, $4, $5)", [user, kind, task, actor, body]);
const clear = () => db.exec("delete from public.report_notifications");

// ---------------------------------------------------------------- the key
await assert.rejects(enroll("nobody"), /not_signed_in/);
const first = await enroll("t2");
assert.match(first, /^[0-9a-f]{64}$/);
assert.equal(await scalar("select count(*)::int from private.notify_agents where key_hash = $1", [first]), 0,
  "only its fingerprint is kept");
const key = await enroll("t2");
assert.deepEqual(await news(first), { ok: false }, "the one before it stops working");
for (const bad of [null, "", "x", "t2"]) assert.deepEqual(await news(bad), { ok: false });
for (const role of ["anon", "authenticated"]) {
  assert.equal(await scalar(`select has_table_privilege('${role}', 'private.notify_agents', 'select')`), false);
  assert.equal(await scalar(`select has_function_privilege('${role}',
    'public.agent_news(text, bigint, timestamptz, text)', 'execute')`), true);
}
assert.equal(await scalar("select relrowsecurity from pg_class where oid = 'private.notify_agents'::regclass"), true);
// It is no sign-in: nothing else takes it.
await assert.rejects(scalar("select public.report_notifications($1)", [key]), /not_signed_in/);

// ---------------------------------------------------------------- the words
const cases = [];
for (const kind of ["assigned", "submitted", "returned", "comment", "approved", "blocked",
  "reassigned", "mention", "overdue", "reminder", "digest", "follow_up", "doc_expiry",
  "leave_request", "leave_decision", "grid_comment", "grid_follow", "message", "new_device", "made_up"]) {
  for (const body of ["", "Plain words", "Updated: due Friday", "Helping: with it",
    "Details: @tori look", "Checklist: @tori", "Cancelled: Annual leave", "Declined: Busy",
    "Approved: Annual leave", "Not sent for review by 3 pm: Visa file"]) {
    for (const task of ["Visa file", "", null]) {
      for (const actor of ["Ellis", " ", null]) {
        for (const [title, link] of [["", ""], ["Its own title ", "sahub://chat/4/9"], ["", "sahub://table/12/x"], [null, null]]) {
          cases.push({ kind, body, task, actor_name: actor, title, link });
        }
      }
    }
  }
}
const words = (await db.query(`select w.title, w.body from jsonb_array_elements($1::jsonb) with ordinality c(j, i)
  cross join lateral private.notification_words(j->>'kind', j->>'title', j->>'body', j->>'actor_name',
    j->>'task', j->>'link') w order by c.i`, [JSON.stringify(cases)])).rows;
assert.equal(words.length, cases.length);
cases.forEach((c, i) => assert.deepEqual(words[i],
  { title: placedTitle({ id: 1, ...c }), body: wording({ id: 1, ...c }).body }, JSON.stringify(c)));

// ---------------------------------------------------------------- what is new
await clear();
await tell(2, "returned", "before");
let n = await news(key);
assert.equal(n.ok, true);
assert.deepEqual(n.show, [], "the first time: only where things are");
const from = n.latest;
await tell(2, "returned", "One photo is missing", 10);
await tell(3, "returned", "for someone else");
n = await news(key, from);
assert.equal(n.show.length, 1);
assert.equal(n.show[0].title, "Tasks: Ellis returned your task");
assert.equal(n.show[0].body, "“Visa file”: One photo is missing");
assert.equal(n.show[0].link, `sahub://notification/${n.latest}`);
assert.equal(n.show[0].tag, `n${n.latest}`);
assert.deepEqual((await news(key, n.latest)).show, [], "said once");
assert.ok(await scalar("select count(*)::int from private.reached where user_id = 2") > 0);
assert.equal(await scalar("select version from private.notify_agents where user_id = 2"), "4.0.0");

// Read meanwhile, put off, old, a kind that waits under the bell, one they
// switched off, and a task they can no longer open: counted, not shown.
const quiet = async (sql, why) => {
  await clear();
  await tell(2, "returned", "x", 10);
  if (sql) await db.exec(sql);
  const r = await news(key, 0);
  assert.deepEqual(r.show, [], why);
  return r.latest;
};
assert.ok(await quiet("update public.report_notifications set read_at = now()", "read") > 0);
await quiet("update public.report_notifications set remind_at = now() + interval '1 hour'", "put off");
await quiet("update public.report_notifications set created_at = now() - interval '4 days'", "old");
await quiet("update public.report_notifications set kind = 'approved'", "only under the bell");
await quiet("update public.report_notifications set report_id = 11, user_id = 3", "another's");
await db.exec("update private.app_users set notify_push_off = '{returned}' where id = 2");
await quiet("", "switched off");
await db.exec("update private.app_users set notify_push_off = '{}', quiet_from = 0, quiet_to = 1439 where id = 2");
await quiet("", "quiet hours");
await db.exec("update private.app_users set quiet_from = null, quiet_to = null where id = 2");

// Several at once come as one.
await clear();
for (const b of ["a", "b", "c"]) await tell(2, "returned", b);
assert.equal((await news(key, 0)).show.length, 3);
await tell(2, "message", "d");
n = await news(key, 0);
assert.equal(n.show.length, 1);
assert.equal(n.show[0].title, "4 new notifications");
assert.equal(n.show[0].link, "sahub://notifications");
assert.equal(n.show[0].body.split("\n").length, 3);
assert.match(n.show[0].body, /^Inbox: /);

// ---------------------------------------------------------------- to-dos
await clear();
const at = (interval) => scalar(`select to_char((now() + interval '${interval}')
  at time zone 'Africa/Nairobi', 'YYYY-MM-DD"T"HH24:MI')`);
const todo = (id, title, due, more = {}, user = 2) =>
  db.query("insert into public.todo_items(user_id, id, title, extra) values ($1, $2, $3, $4)",
    [user, id, title, JSON.stringify({ due, ...more })]);
const ago = await scalar("select now() - interval '10 minutes'");
await todo(1, "Call the embassy", await at("-2 minutes"));
await todo(2, "Another's", await at("-2 minutes"), {}, 3);
await todo(3, "Put away", await at("-2 minutes"), { archived: true });
await todo(4, "A day alone", (await at("0 minutes")).slice(0, 10));
await todo(5, "Not a time", "2027-02-31T10:00");
await todo(6, "Later", await at("30 minutes"));
await todo(7, "Too long ago", await at("-9 hours"));
n = await news(key, 0, ago);
assert.deepEqual(n.show, [{ tag: "t1", title: "To-do: it’s time", body: "Call the embassy", link: "sahub://page/todo" }]);
assert.ok(n.next_todo > 1600 && n.next_todo <= 1800, `${n.next_todo}`);
assert.deepEqual((await news(key, 0, n.todos_at)).show, [], "said once");
assert.deepEqual((await news(key, 0)).show, [], "the first time: none from before");
await todo(8, "Post the letter", await at("-1 minutes"));
assert.equal((await news(key, 0, ago)).show[0].body, "Call the embassy, and 1 more");
await db.exec("update private.app_users set pages = '{dailyReports}' where id = 2");
n = await news(key, 0, ago);
assert.deepEqual([n.show, n.next_todo], [[], null], "without the To-do page");
await db.exec("update private.app_users set pages = null where id = 2");

// ---------------------------------------------------------------- what ends it
const refused = async (sql, back) => {
  await db.exec(sql);
  assert.deepEqual(await news(key, 0), { ok: false }, sql);
  await db.exec(back);
  assert.equal((await news(key, 0)).ok, true);
};
await refused("update private.app_users set active = false where id = 2", "update private.app_users set active = true where id = 2");
await refused("update private.app_users set must_change = true where id = 2", "update private.app_users set must_change = false where id = 2");
await refused("update private.admin_tokens set expires_at = now() where user_id = 2",
  "update private.admin_tokens set expires_at = now() + interval '1 day' where user_id = 2");
await scalar("select public.agent_remove($1)", ["t3"]);
assert.equal((await news(key, 0)).ok, true, "another's sign-in doesn't end it");
await scalar("select public.agent_remove($1)", ["t2"]);
assert.deepEqual(await news(key, 0), { ok: false }, "switched off");
const again = await enroll("t2");
await db.exec("delete from private.admin_tokens where user_id = 2");
assert.deepEqual(await news(again, 0), { ok: false }, "signed out");
assert.equal(await scalar("select count(*)::int from private.notify_agents"), 0);

console.log("Windows notifications (agent): all good");
