import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Task templates, and reactions and replies on comments, on their own: the
// accounts, the page check, who sees a task, notifications and the
// conversation are stand-ins here (the rest of the schema is tested
// elsewhere). Checks who sees and changes which templates, sharing rules,
// limits, replies (one level), reactions (toggled), that both need the task
// to be visible, and that the migration runs twice.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.audit_seen(table_name text, op text);
create function private.audit_row() returns trigger language plpgsql as $$
begin
  insert into private.audit_seen values (tg_table_name, tg_op);
  return null;
end $$;
create table private.app_users(
  id bigint primary key, full_name text, username text, active boolean default true,
  role text default 'team', report_access text default 'employee',
  department_id bigint, pages text[], notify_off text[] not null default '{}');
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from private.app_users
   where id = substr(coalesce(p_token, 'x'), 2)::bigint and active;
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
-- Stand-in for 20261125064349: accounts without the page are refused.
create function private.require_page(p_token text, p_page text) returns void
language plpgsql as $$
begin
  if exists (select 1 from private.app_users where id = private.token_user(p_token)
              and pages is not null and not (p_page = any(pages))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;
create table public.departments(id bigint primary key, name text);
insert into public.departments values (1, 'Admissions'), (2, 'Visas');
create table public.activity_reports(id bigint primary key, user_id bigint,
  assigned_by bigint, reviewed_by bigint, description text);
create table public.report_comments (
  id bigint generated always as identity primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint references private.app_users(id) on delete set null,
  kind text not null default 'comment',
  body text not null check (length(trim(body)) > 0 and length(body) <= 1000),
  created_at timestamptz not null default now());
-- Who sees a task: its owner, and anyone listed here.
create table private.sees(user_id bigint, report_id bigint);
create function private.can_see_task(p_user bigint, r public.activity_reports)
returns boolean language sql stable as $$
  select coalesce(r.user_id = p_user or exists (select 1 from private.sees
    where user_id = p_user and report_id = r.id), false);
$$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint, kind text, report_id bigint, actor_id bigint, body text);
create function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint,
  p_body text default '', p_dedupe text default null) returns void language sql as $$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body)
  select p_user, p_kind, p_report, p_actor, left(coalesce(p_body, ''), 300)
  where p_user is not null and p_user is distinct from p_actor
    and exists (select 1 from private.app_users where id = p_user and active
                 and not (p_kind = any(notify_off)));
$$;
-- 20261226090000: small edits to long functions.
create function private.patch_function(p_function regprocedure, p_edits text[][])
returns void language plpgsql set search_path to '' as $$
declare
  src text := pg_get_functiondef(p_function);
  i int;
begin
  for i in 1 .. array_length(p_edits, 1) loop
    if position(p_edits[i][1] in src) = 0 then
      raise exception 'patch % of % no longer matches', i, p_function;
    end if;
    src := replace(src, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute src;
end $$;
-- The live conversation (20261115090000, with the page check added).
create function public.report_comments(p_token text, p_report bigint)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null or not private.can_see_task(me, r) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'body', c.body, 'kind', c.kind, 'created_at', c.created_at,
      'user_id', c.user_id,
      'user_name', (select full_name from private.app_users where id = c.user_id))
      order by c.id)
    from public.report_comments c where c.report_id = p_report), '[]'::jsonb);
end $$;
-- Deleting a comment (20261115090000, with the page check added).
create function public.report_comment_delete(p_token text, p_comment bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  delete from public.report_comments c
  where c.id = p_comment and c.kind = 'comment'
    and (c.user_id = me or (select role from private.app_users where id = me) = 'admin');
end $$;
insert into private.app_users(id, full_name, username, role, report_access, department_id) values
  (1, 'Mary Wanjiru', 'mary', 'team', 'employee', 1),
  (2, 'Otis Kamau', 'otis', 'team', 'employee', 1),
  (3, 'Hana Head', 'hana', 'team', 'head', 1),
  (4, 'Ada Admin', 'ada', 'admin', 'manager', null),
  (5, 'Carl Canhead', 'carl', 'team', 'head', 2),
  (6, 'Vic Visas', 'vic', 'team', 'employee', 2),
  (7, 'Ned Nopage', 'ned', 'team', 'employee', 1);
update private.app_users set pages = '{todo}' where id = 7;
`);
const migration = readFileSync(
  "supabase/migrations/20270107090000_task_templates_comments.sql",
  "utf8",
);
await db.exec(migration);
// Safe to run again.
await db.exec(migration);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = async (sql, args, code) => {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.match(e.message, new RegExp(code));
    return true;
  });
};
const save = (token, t) =>
  scalar("select public.task_template_save($1, $2::jsonb)", [token, JSON.stringify(t)]);
const list = (token) => scalar("select public.task_templates($1)", [token]);
const names = async (token) => (await list(token)).templates.map((t) => t.name);

// ---- Templates -------------------------------------------------------------

const mine = await save("t1", {
  name: "  Weekly follow-up ",
  body: {
    title: " Follow up applications ",
    details: "Call each one",
    checklist: ["Check portal", { text: "Email the school" }, "  ", 5],
    urgency: "high",
    people: [2, 2, 999, "3", 3],
    helpers: [3],
    due_days: 2,
    due_minute: 600,
    repeat: "weekly",
    extra: "dropped",
  },
});
assert.equal(mine.name, "Weekly follow-up");
assert.equal(mine.scope, "mine");
assert.equal(mine.mine, true);
assert.equal(mine.can_edit, true);
assert.deepEqual(mine.body, {
  title: "Follow up applications",
  details: "Call each one",
  checklist: ["Check portal", "Email the school"],
  urgency: "high",
  people: [2, 3],
  helpers: [3],
  due_days: 2,
  due_minute: 600,
  repeat: "weekly",
});
// Out-of-range values are dropped; a due time without a day too.
const odd = await save("t1", {
  name: "Odd",
  body: { urgency: "panic", due_days: 400, due_minute: 600, repeat: "daily",
          checklist: Array.from({ length: 60 }, (_, i) => `Step ${i}`),
          title: "x".repeat(400) },
});
assert.equal(odd.body.urgency, "normal");
assert.equal(odd.body.due_days, null);
assert.equal(odd.body.due_minute, null);
assert.equal(odd.body.repeat, null);
assert.equal(odd.body.checklist.length, 50);
assert.equal(odd.body.title.length, 300);

// Names: required, 80 at most, once per person.
await fails("select public.task_template_save('t1', '{\"name\": \"  \"}')", [], "template_name_required");
await fails("select public.task_template_save('t1', $1::jsonb)", [JSON.stringify({ name: "x".repeat(81) })], "template_name_too_long");
await fails("select public.task_template_save('t1', '{\"name\": \"weekly FOLLOW-UP\"}')", [], "template_name_taken");
await fails("select public.task_template_save('t1', '{\"name\": \"A\", \"scope\": \"world\"}')", [], "bad_scope");
// Someone else may use the same name.
await save("t2", { name: "Weekly follow-up" });

// Sharing: employees can't.
await fails("select public.task_template_save('t1', '{\"name\": \"Shared\", \"scope\": \"department\"}')", [], "not_allowed");
await fails("select public.task_template_save('t1', '{\"name\": \"Shared\", \"scope\": \"office\"}')", [], "not_allowed");
// A head shares with their own department (whatever department is asked).
const dept = await save("t3", { name: "Intake call", scope: "department", department_id: 2 });
assert.equal(dept.scope, "department");
assert.equal(dept.department_id, 1);
assert.equal(dept.department_name, "Admissions");
const office = await save("t3", { name: "Office tidy", scope: "office" });
// An admin shares with any department.
const visas = await save("t4", { name: "Visa check", scope: "department", department_id: 2 });
assert.equal(visas.department_id, 2);
await fails("select public.task_template_save('t4', '{\"name\": \"V2\", \"scope\": \"department\", \"department_id\": 99}')", [], "unknown_department");
// An admin with no department must say which.
await fails("select public.task_template_save('t4', '{\"name\": \"V3\", \"scope\": \"department\"}')", [], "bad_scope");
await save("t5", { name: "Carl private" });

// Who sees what.
assert.deepEqual(await names("t1"), ["Intake call", "Odd", "Office tidy", "Weekly follow-up"]);
assert.deepEqual(await names("t2"), ["Intake call", "Office tidy", "Weekly follow-up"]);
assert.deepEqual(await names("t6"), ["Office tidy", "Visa check"]);
assert.deepEqual(await names("t4"), ["Intake call", "Office tidy", "Visa check"], "admins: every shared one, not private ones");
const hana = await list("t3");
assert.deepEqual(hana.me, { admin: false, head: true, department_id: 1, can_share: true });
assert.equal((await list("t1")).me.can_share, false);
assert.equal((await list("t4")).me.can_share, true);
const seen = (await list("t1")).templates.find((t) => t.name === "Intake call");
assert.equal(seen.mine, false);
assert.equal(seen.can_edit, false);
assert.equal(seen.owner_name, "Hana Head");
assert.equal((await list("t4")).templates.find((t) => t.name === "Intake call").can_edit, true);

// Changing: the owner, or an admin; others are refused.
await fails("select public.task_template_save('t1', $1::jsonb)", [JSON.stringify({ id: dept.id, name: "Mine now" })], "not_allowed");
await fails("select public.task_template_save('t5', $1::jsonb)", [JSON.stringify({ id: mine.id, name: "Mine now" })], "not_allowed");
// An admin changes shared ones only: someone's own stay theirs.
await fails("select public.task_template_save('t4', $1::jsonb)", [JSON.stringify({ id: mine.id, name: "Peek" })], "not_allowed");
await fails("select public.task_template_delete('t4', $1)", [mine.id], "not_allowed");
await fails("select public.task_template_save('t1', '{\"id\": 99999, \"name\": \"Gone\"}')", [], "unknown_template");
// Renaming without a body keeps the contents.
const renamed = await save("t1", { id: mine.id, name: "Monday follow-up" });
assert.equal(renamed.body.title, "Follow up applications");
// An admin moves Hana's to the office; the owner stays Hana.
const moved = await save("t4", { id: dept.id, name: "Intake call", scope: "office" });
assert.equal(moved.scope, "office");
assert.equal(moved.owner_id, 3);
assert.equal(moved.department_id, null);
assert.ok((await names("t6")).includes("Intake call"));
// A head no longer heading may still change what they shared (it stays
// shared as it was), or make it private, but not share it more widely.
await db.exec("update private.app_users set report_access = 'employee' where id = 3");
const kept = await save("t3", { id: office.id, name: "Office tidy up", scope: "office" });
assert.equal(kept.scope, "office");
await fails("select public.task_template_save('t3', $1::jsonb)", [JSON.stringify({ id: office.id, name: "Office tidy", scope: "department" })], "not_allowed");
const deptKept = await save("t3", { id: moved.id, name: "Intake call", scope: "office" });
assert.equal(deptKept.scope, "office");
assert.equal((await save("t3", { id: office.id, name: "Office tidy", scope: "mine" })).scope, "mine");
await db.exec("update private.app_users set report_access = 'head' where id = 3");

// Deleting: the owner or an admin.
await fails("select public.task_template_delete('t2', $1)", [odd.id], "not_allowed");
await fails("select public.task_template_delete('t1', 99999)", [], "unknown_template");
await db.query("select public.task_template_delete('t1', $1)", [odd.id]);
await db.query("select public.task_template_delete('t4', $1)", [visas.id]);
assert.equal(await scalar("select count(*)::int from private.task_templates where id in ($1, $2)", [odd.id, visas.id]), 0);

// 100 each at most.
await db.exec(`insert into private.task_templates (owner_id, name)
  select 2, 'Bulk ' || g from generate_series(1, 99) g`);
await fails("select public.task_template_save('t2', '{\"name\": \"One more\"}')", [], "too_many_templates");
// Changing one is still fine at the limit.
const bulk = await scalar("select id from private.task_templates where owner_id = 2 and name = 'Bulk 1'");
assert.equal((await save("t2", { id: bulk, name: "Bulk one" })).name, "Bulk one");

// Without the page, or signed out: refused.
await fails("select public.task_templates('t7')", [], "not_allowed");
await fails("select public.task_template_save('t7', '{\"name\": \"x\"}')", [], "not_allowed");
await fails("select public.task_templates('t999')", [], "not_signed_in");

// ---- Replies and reactions -------------------------------------------------

await db.exec(`
insert into public.activity_reports values (10, 1, 3, null, 'Mary''s task'), (11, 5, null, null, 'Carl''s task');
insert into private.sees values (2, 10), (3, 10);
insert into public.report_comments (report_id, user_id, body) values (10, 1, 'Can someone check the portal?');
insert into public.report_comments (report_id, user_id, kind, body) values (10, 1, 'submitted', 'Done');
insert into public.report_comments (report_id, user_id, body) values (11, 5, 'Private to Carl');
`);
const top = await scalar("select id from public.report_comments where body like 'Can someone%'");
const event = await scalar("select id from public.report_comments where kind = 'submitted'");
const carls = await scalar("select id from public.report_comments where report_id = 11");
await db.exec("delete from public.report_notifications");

// Otis answers Mary, naming Hana and Carl (who can't see the task).
let feed = await scalar("select public.report_comment_reply('t2', $1, $2)", [top, "  Checked it @hana @carl "]);
const reply = feed.find((c) => c.parent_id === top);
assert.equal(reply.body, "Checked it @hana @carl");
assert.equal(reply.user_id, 2);
assert.deepEqual(reply.reactions, []);
assert.equal(feed.find((c) => c.id === top).parent_id, null);
const told = (await db.query("select user_id::int, kind, actor_id::int from public.report_notifications order by id")).rows;
assert.deepEqual(told.map((n) => [n.user_id, n.kind, n.actor_id]), [[1, "comment", 2], [3, "mention", 2]]);

// One level only; not on events; text needed; the task must be visible.
await fails("select public.report_comment_reply('t1', $1, 'Thanks')", [reply.id], "reply_to_reply");
await fails("select public.report_comment_reply('t1', $1, 'Thanks')", [event], "not_a_comment");
await fails("select public.report_comment_reply('t1', $1, '   ')", [top], "description_required");
await fails("select public.report_comment_reply('t6', $1, 'Peek')", [top], "not_allowed");
await fails("select public.report_comment_reply('t1', $1, 'Peek')", [carls], "not_allowed");
await fails("select public.report_comment_reply('t1', 99999, 'x')", [], "unknown_comment");
await fails("select public.report_comment_reply('t7', $1, 'x')", [top], "not_allowed");
// Replying to oneself tells nobody.
await db.exec("delete from public.report_notifications");
await scalar("select public.report_comment_reply('t1', $1, 'Answering myself')", [top]);
assert.equal(await scalar("select count(*)::int from public.report_notifications"), 0);

// Reactions: toggled, one of each per person, in the set's order.
const react = (token, id, emoji) =>
  scalar("select public.report_comment_react($1, $2, $3)", [token, id, emoji]);
await react("t2", top, "🎉");
await react("t3", top, "👍");
feed = await react("t2", top, "👍");
let r = feed.find((c) => c.id === top).reactions;
assert.deepEqual(r.map((x) => x.emoji), ["👍", "🎉"]);
assert.deepEqual(r[0].user_ids, [3, 2]);
assert.deepEqual(r[0].names, ["Hana Head", "Otis Kamau"]);
feed = await react("t2", top, "👍");
r = feed.find((c) => c.id === top).reactions;
assert.deepEqual(r[0].user_ids, [3], "pressed again: taken back");
await react("t1", reply.id, "❤️");
assert.equal(await scalar("select count(*)::int from private.report_comment_reactions"), 3);
await fails("select public.report_comment_react('t2', $1, '🤡')", [top], "bad_emoji");
await fails("select public.report_comment_react('t2', $1, null)", [top], "bad_emoji");
await fails("select public.report_comment_react('t6', $1, '👍')", [top], "not_allowed");
await fails("select public.report_comment_react('t1', $1, '👍')", [carls], "not_allowed");
await fails("select public.report_comment_react('t1', $1, '👍')", [event], "not_a_comment");
await fails("select public.report_comment_react('t1', 99999, '👍')", [], "unknown_comment");
// Others still see nothing of a task they can't see.
assert.deepEqual(await scalar("select public.report_comments('t6', 10)"), []);

// A comment with replies can't be deleted (their replies would go too);
// a reply can, and then the comment can.
await fails("select public.report_comment_delete('t1', $1)", [top], "has_replies");
await fails("select public.report_comment_delete('t4', $1)", [top], "has_replies");
// Deleting the row itself still takes its replies and reactions with it.
await db.exec(`delete from public.report_comments where id = ${top}`);
assert.equal(await scalar("select count(*)::int from public.report_comments where parent_id is not null"), 0);
assert.equal(await scalar("select count(*)::int from private.report_comment_reactions"), 0);

// The conversation patch went in once.
const src = await scalar("select prosrc from pg_proc where oid = 'public.report_comments(text,bigint)'::regprocedure");
assert.equal(src.split("comment_reactions_json").length - 1, 1);
assert.match(src, /require_page/);

// ---- Rights and the log ----------------------------------------------------

for (const [fn, args] of [
  ["public.task_templates", "text"],
  ["public.task_template_save", "text, jsonb"],
  ["public.task_template_delete", "text, bigint"],
  ["public.report_comment_reply", "text, bigint, text"],
  ["public.report_comment_react", "text, bigint, text"],
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}(${args})', 'execute')`), true, fn);
}
for (const fn of [
  "private.template_is_admin(bigint)",
  "private.template_is_head(bigint)",
  "private.template_people(jsonb, int)",
  "private.clean_template_body(jsonb)",
  "private.comment_reactions_json(bigint)",
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}', 'execute')`), false, fn);
}
for (const t of ["private.task_templates", "private.report_comment_reactions"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', '${t}', 'select')`), false, t);
  assert.equal(await scalar("select relrowsecurity from pg_class where oid = $1::regclass", [t]), true, t);
}
const logged = (await db.query("select distinct op from private.audit_seen where table_name = 'task_templates' order by op")).rows.map((x) => x.op);
assert.deepEqual(logged, ["DELETE", "INSERT", "UPDATE"]);

console.log("task templates SQL test passed");
