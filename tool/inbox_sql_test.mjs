import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The Inbox (20270126090000_inbox.sql, 20270128090000_inbox_polish.sql): that only the people in a chat get
// anything of it (an admin neither), that nothing written lies readable in
// the database, groups and who manages them, what someone added later sees,
// cards by each person's own rights, notifications, forwarding to and from
// tasks, search, links and files. Accounts, tasks and tables are stand-ins;
// the notification and conversation migrations are the real ones.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions;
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
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int)
  returns bigint language sql as $$select 1::bigint$$;
create publication supabase_realtime;
create table private.app_users(
  id bigint primary key, full_name text, username text, active boolean default true, role text default 'team',
  department_id bigint, pages text[], sees_transactions boolean default false,
  notify_off text[] not null default '{}');
create table private.admin_tokens(token_hash text primary key, user_id bigint,
  expires_at timestamptz default now() + interval '1 day');
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select u.id into v from private.app_users u join private.admin_tokens t on t.user_id = u.id
   where t.token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex') and u.active and t.expires_at > now();
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
create function private.token_role(p_token text) returns text language sql stable as
  $$ select role from private.app_users where id = private.token_user(p_token) $$;
create function private.token_pages(p_token text) returns text[] language sql stable as
  $$ select pages from private.app_users where id = private.token_user(p_token) $$;
create function private.token_sees_money(p_token text) returns boolean language sql as
  $$ select sees_transactions from private.app_users where id = private.token_user(p_token) $$;
create function private.may_sync(p_pages text[], p_table text) returns boolean language sql as
  $$ select p_pages is null or p_table = any (p_pages) $$;
create function private.require_page(p_token text, p_page text) returns void language plpgsql as $$
begin
  if not private.may_sync(private.token_pages(p_token), p_page) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;
create table public.activity_reports(id bigint primary key, user_id bigint, assigned_by bigint, reviewed_by bigint,
  reviewer_id bigint, more_reviewers bigint[], description text, due_date date, report_date date,
  urgency text default 'normal', review text default 'none', status text default 'to_do');
create table public.activity_collaborators(report_id bigint, user_id bigint);
create function private.can_see_task(p_user bigint, r public.activity_reports) returns boolean language sql stable as
  $$ select coalesce(r.user_id = p_user, false) or coalesce(r.reviewer_id = p_user, false)
       or (select role from private.app_users where id = p_user) = 'admin' $$;
create function private.can_review(p_user bigint, r public.activity_reports) returns boolean language sql as
  $$ select coalesce(r.reviewer_id = p_user, false) $$;
create function private.today() returns date language sql as $$ select current_date $$;
create table public.report_comments (id bigint generated always as identity primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint references private.app_users(id) on delete set null, kind text not null default 'comment',
  body text not null constraint report_comments_body_check check (length(body) <= 1000), parent_id bigint,
  created_at timestamptz not null default now());
create table public.report_files (id bigint generated always as identity primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade, user_id bigint not null,
  name text not null, mime text not null, size int not null, data bytea, created_at timestamptz not null default now(),
  drive_id text, linked boolean not null default false);
create function private.report_json(r public.activity_reports) returns jsonb language sql stable as $$
  select jsonb_build_object(
    'comment_count', (select count(*) from public.report_comments c
                      where c.report_id = r.id and c.kind = 'comment'),
    'file_count', (select count(*) from public.report_files f
                   where f.report_id = r.id));
$$;
create table private.report_comment_reactions(comment_id bigint, user_id bigint, emoji text);
create function private.comment_reactions_json(bigint) returns jsonb language sql as $$ select '[]'::jsonb $$;
create function private.report_file_json(f public.report_files) returns jsonb language sql stable as
  $$ select jsonb_build_object('id', f.id, 'name', f.name, 'mime', f.mime, 'size', f.size) $$;
create function private.staff_profile_json(p_viewer bigint, p_user bigint) returns jsonb language plpgsql as $$
declare
  u private.app_users;
  v_admin boolean := (select role from private.app_users where id = p_viewer) = 'admin';
begin
  select * into u from private.app_users where id = p_user;
  return jsonb_build_object(
    'last_active', greatest(null::timestamptz,
                            (select max(now()) from private.admin_tokens t
                              where t.user_id = u.id)),
    'id', u.id);
end $$;
create function private.risky_file_name(p_name text) returns boolean language sql immutable as $$ select p_name like '%.exe' $$;
create function private.patch_function(p_function regprocedure, p_edits text[])
returns void language plpgsql set search_path to '' as $$
declare src text := pg_get_functiondef(p_function); i int;
begin
  for i in 1 .. array_length(p_edits, 1) loop
    if position(p_edits[i][1] in src) = 0 then raise exception 'patch % of % no longer matches', i, p_function; end if;
    src := replace(src, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute src;
end $$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users(id) on delete cascade, kind text not null,
  report_id bigint references public.activity_reports(id) on delete cascade, actor_id bigint,
  body text not null default '', dedupe text unique, created_at timestamptz not null default now(),
  read_at timestamptz, student_id text,
  constraint report_notifications_kind_check check (kind in ('assigned', 'comment', 'mention')));
create function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint,
  p_body text default '', p_dedupe text default null) returns void language sql as $$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body, dedupe)
  select p_user, p_kind, p_report, p_actor, p_body, p_dedupe where p_user is distinct from p_actor
  on conflict (dedupe) do nothing;
$$;
create table private.grid_tables(id bigint primary key, name text, description text, source text, archived_at timestamptz);
create table private.grid_rows(table_id bigint, rec text, cells jsonb, deleted_at timestamptz);
create table private.grid_access(user_id bigint, table_id bigint, level int);
create function private.grid_level(p_user bigint, p_table bigint) returns int language sql stable as
  $$ select coalesce(max(level), 0) from private.grid_access where user_id = p_user and table_id = p_table $$;
create function private.grid_told_level(p_user bigint, p_table bigint) returns int language sql stable as
  $$ select private.grid_level(p_user, p_table) $$;
create function private.grid_rec_name(p_table bigint, p_rec text, p_level int) returns text language sql stable as
  $$ select cells->>'1' from private.grid_rows where table_id = p_table and rec = p_rec $$;
create function private.grid_main_fields(bigint, int) returns jsonb language sql stable as
  $$ select '[{"id": "1", "name": "Name", "type": "text"}]'::jsonb $$;
create function private.grid_visible(p_table bigint, p_cells jsonb, p_level int) returns jsonb language sql as
  $$ select case when p_level = 3 then p_cells else p_cells - '9' end $$;
create function private.grid_row_json(r private.grid_rows, p_level int) returns jsonb language sql stable as
  $$ select jsonb_build_object('rec', r.rec, 'cells', r.cells) $$;
create table private.students(rec_id text primary key, name text, status text, department text, contact text);
create function private.may_see_student(p_user bigint, p_rec text) returns boolean language sql as $$ select p_user = 1 $$;
create table public.applications(id bigint primary key, student text, rto text, country text, status text, position int);
create table private.news_sources(id bigint primary key, name text);
create table private.news_articles(id bigint primary key, source_id bigint, url text, title text, summary text,
  image_url text, published_at timestamptz, hidden boolean default false);
create table public.revenue_entries(id bigint generated by default as identity, date text, amount_cents bigint,
  note text not null default '', purpose text, created_at text not null default '');

insert into private.app_users(id, full_name, username, role, pages, sees_transactions) values
  (1, 'Ellis Ndege', 'ellis', 'team', null, false), (2, 'Tori Wells', 'tori', 'team', null, true),
  (3, 'Ada Admin', 'ada', 'admin', null, true), (4, 'Devon Moss', 'devon', 'team', '{todo}', false),
  (5, 'Jem Fox', 'jem', 'team', null, false), (6, 'Gil Gone', 'gil', 'team', null, false);
update private.app_users set active = false where id = 6;
insert into private.admin_tokens(token_hash, user_id)
  select encode(extensions.digest('t' || id, 'sha256'), 'hex'), id from private.app_users;
insert into public.activity_reports(id, user_id, reviewer_id, description) values (10, 1, 2, 'Visa file'), (11, 5, null, 'Jem''s own');
insert into private.grid_tables values (3, 'Enrolments', 'Who starts when', 'airtable', null);
insert into private.grid_rows values (3, 'recAAAAAAAAAAAAAA', '{"1": "Grace Hill", "2": "x", "9": "private"}', null);
insert into private.grid_access values (1, 3, 2);
insert into private.students values ('recSTUDENT1', 'Amina Sole', 'Enrolled', 'Visa', 'Ellis');
insert into public.applications values (1, 'Brian Ké Ott', 'A college', 'Australia', 'Offer', 1);
insert into private.news_sources values (1, 'Home Affairs');
insert into private.news_articles values (7, 1, 'https://example.com/n', 'New fees', 'They go up', null, now(), false), (8, 1, 'https://example.com/h', 'Hidden', '', null, now(), true);
insert into public.revenue_entries(date, amount_cents) values ('2026-12-01', 5000), ('2026-12-07', 2500), ('2026-11-28', 1000), ('2026-12-08', 9);
`);
const run = (name) => db.exec(readFileSync(`supabase/migrations/${name}.sql`, "utf8"));
for (const m of ["20261214090000_push_devices", "20261225090000_notification_settings", "20270114090000_notifications",
  "20270122090000_task_conversation"]) await run(m);
await run("20270126090000_inbox");
await run("20270126090000_inbox");
await run("20270128090000_inbox_polish");
await run("20270128090000_inbox_polish");
await run("20270130090000_task_cards");
await run("20270130090000_task_cards");
await run("20270201090000_inbox_better");
await run("20270201090000_inbox_better");
await run("20270203090000_inbox_more");
await run("20270203090000_inbox_more");
await run("20270205090000_ticks_online");
await run("20270205090000_ticks_online");
await run("20270211090000_poll_more");
await run("20270211090000_poll_more");

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const num = async (q, args) => Number(await scalar(q, args));
const call = (fn, ...args) => scalar(`select public.${fn}(${args.map((_, i) => `$${i + 1}`).join(", ")})`, args);
const fails = (work, code) => assert.rejects(work, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const read = (who, chat, o = {}) => call("inbox_chat", who, chat, o.known ?? null, o.seen ?? null, o.typing ?? null, o.count ?? 60);
const send = (who, chat, body, o = {}) =>
  call("inbox_send", who, chat, body, o.reply ?? null, o.files ?? null, o.key ?? null, o.card ?? null);
const last = (c) => c.messages.at(-1);
const b64 = (s) => Buffer.from(s).toString("base64");
const list = async (who) => (await call("inbox_list", who)).chats;
const bell = async (who) => (await call("report_notifications", who)).filter((n) => n.kind === "message");

// ---- Two people
const pair = Number(await call("inbox_direct", "t1", 2));
assert.equal(Number(await call("inbox_direct", "t2", 1)), pair, "one chat for the two");
await fails(call("inbox_direct", "t1", 1), "unknown_user");
await fails(call("inbox_direct", "t1", 6), "unknown_user");
assert.equal((await list("t1")).length, 0, "nothing written yet");
let c = await send("t1", pair, "  The offer for Bartholomew came ");
const first = last(c);
assert.equal(first.body, "The offer for Bartholomew came");
assert.deepEqual(c.people.map((p) => [p.id, p.upto === first.id]), [[1, true], [2, false]]);
assert.equal((await list("t2"))[0].unread, 1);
assert.equal((await list("t2"))[0].last.words, "The offer for Bartholomew came");
// One tick until their app has asked for its numbers, two until they open it.
const tick = async (who, i = 0) => { const l = (await list(who))[i].last; return [l.got, l.seen]; };
assert.deepEqual(await tick("t1"), [false, false], "sent");
await call("report_badge", "t1");
assert.deepEqual(await tick("t1"), [false, false], "their own app says nothing about the other");
await call("report_badge", "t2");
assert.deepEqual(await tick("t1"), [true, false], "reached");
// Their app was there a moment ago: two ticks at once, without waiting for it.
const away = (user) => db.query("update private.chat_got set at = now() - interval '3 minutes', inbox = 0, tasks = 0 where user_id = $1", [user]);
const ringAt = () => scalar("select at::text from public.inbox_ping where id = 1");
await db.exec("update private.chat_got set inbox = 0");
assert.deepEqual(await tick("t1"), [true, false], "online: reached as it's sent");
await away(2);
assert.deepEqual(await tick("t1"), [false, false], "offline");
let ring = await ringAt();
await call("report_badge", "t2");
assert.deepEqual(await tick("t1"), [true, false], "back");
assert.notEqual(await ringAt(), ring, "the sender's ticks are told");
ring = await ringAt();
await call("report_badge", "t2");
assert.equal(await ringAt(), ring, "once");
c = await read("t1", pair);
assert.deepEqual(c.people.map((p) => [p.id, p.got >= first.id, p.upto >= first.id]), [[1, true, true], [2, true, false]]);
assert.ok((await list("t1"))[0].people.every((p) => !("got" in p) && !("upto" in p)), "the list doesn't change with each");

// Nobody else: not an admin, not by any door.
for (const who of ["t3", "t4"]) {
  await fails(read(who, pair), "unknown_chat");
  await fails(send(who, pair, "Hi"), "unknown_chat");
  await fails(call("inbox_mine", who, pair, true), "unknown_chat");
  await fails(call("inbox_file", who, pair, "a.txt", "text/plain", b64("x")), "unknown_chat");
  for (const f of ["inbox_delete", "inbox_page_ask", "inbox_page_picture"]) await fails(call(f, who, first.id), "unknown_comment");
  await fails(call("inbox_edit", who, first.id, "x"), "unknown_comment");
  await fails(call("inbox_react", who, first.id, "👍"), "unknown_comment");
  await fails(call("inbox_forward", who, "chat", first.id, null, [10]), "unknown_comment");
  assert.deepEqual(await call("inbox_search", who, "Bartholomew"), []);
  assert.deepEqual(await list(who), []);
}
await fails(read("t6", pair), "not_signed_in");

// Nothing written is readable in the database, with the notification.
const anywhere = async (word) => {
  const tables = (await db.query(`select table_schema || '.' || quote_ident(table_name) t from information_schema.tables
    where table_schema in ('private', 'public') and table_type = 'BASE TABLE'`)).rows;
  const hits = [];
  for (const { t } of tables) {
    // As text, and as bytes.
    if (await num(`select count(*) from ${t} x where x::text like $1 or x::text like $2`,
      [`%${word}%`, `%${Buffer.from(word).toString("hex")}%`])) hits.push(t);
  }
  return hits;
};
assert.deepEqual(await anywhere("Bartholomew"), []);
const key = await scalar("select decrypted_secret from vault.secrets where name = 'inbox_key'");
assert.match(key, /^[0-9a-f]{64}$/);
assert.equal(await num("select count(*) from vault.secrets where name = 'inbox_key'"), 1, "run twice, the same key");

// ---- Notifications: one for each chat, gone once it's seen
let [n] = await bell("t2");
assert.deepEqual([n.title, n.body, n.link], ["Ellis Ndege", "The offer for Bartholomew came", `sahub://chat/${pair}/${first.id}`]);
c = await send("t1", pair, "Second", { key: "k1" });
await send("t1", pair, "Second", { key: "k1" });
assert.equal((await read("t1", pair)).messages.length, 2, "sent twice, there once");
assert.deepEqual((await bell("t2")).map((x) => x.body), ["Second"]);
let badge = await call("report_badge", "t2");
assert.deepEqual([badge.unread, badge.messages, badge.inbox], [1, 1, 1]);
assert.equal((await bell("t1")).length, 0);
await read("t2", pair, { seen: first.id });
assert.equal((await bell("t2")).length, 1, "not the newest yet");
c = await read("t2", pair, { seen: 999999 });
assert.equal(c.upto, last(c).id, "not past what there is");
assert.equal((await bell("t2")).length, 0);
badge = await call("report_badge", "t2");
assert.deepEqual([badge.unread, badge.messages, badge.inbox], [0, 0, 0]);
assert.deepEqual(await tick("t1"), [true, true]);
// With everyone, those without an account any more aside.
const ticked = (people) => scalar("select private.chat_tick($1::jsonb, 1, 5)", [JSON.stringify(people)]);
const me1 = { id: 1, upto: 0, got: 0 };
assert.equal(await ticked([me1, { id: 2, upto: 5, got: 5 }, { id: 3, upto: 4, got: 5 }]), 1);
assert.equal(await ticked([me1, { id: 2, upto: 5, got: 5 }, { id: 3, upto: 0, got: 4 }]), 0);
assert.equal(await ticked([me1, { id: 2, upto: 5, got: 5 }, { id: 3, upto: 0, got: 0, active: false }]), 2);
assert.equal(await ticked([me1, { id: 3, upto: 0, got: 0, active: false }]), 0);
assert.equal(await ticked([me1]), 0, "alone");
// Older ones can no longer be read by someone taken out (below).

// The same messages aren't sent again; how far they've read is.
let known = (await read("t1", pair)).stamp;
assert.equal((await read("t1", pair, { known })).messages, null);
// Starting and stopping rings the second bell, going on writing doesn't.
const bellAt = (id) => scalar("select at::text from public.inbox_ping where id = $1", [id]);
let quiet = await bellAt(2);
await read("t1", pair);
await read("t2", pair, { typing: false });
assert.equal(await bellAt(2), quiet);
await read("t2", pair, { typing: true });
assert.notEqual(await bellAt(2), quiet, "started");
quiet = await bellAt(2);
await read("t2", pair, { typing: true });
assert.equal(await bellAt(2), quiet, "still writing");
assert.deepEqual(await call("inbox_typing", "t1"), [{ chat: pair, names: ["Tori Wells"] }]);
assert.deepEqual(await call("inbox_typing", "t2"), [], "not oneself");
assert.deepEqual(await call("inbox_typing", "t3"), [], "only in one's own chats");
c = await read("t1", pair, { known });
assert.deepEqual([c.messages, c.typing.map((p) => p.name)], [null, ["Tori Wells"]]);
await read("t2", pair, { typing: false });
assert.notEqual(await bellAt(2), quiet, "stopped");
assert.deepEqual(await call("inbox_typing", "t1"), []);
assert.deepEqual((await read("t1", pair)).typing, []);
await call("inbox_react", "t2", first.id, "👍");
c = await read("t1", pair, { known });
assert.deepEqual(c.messages[0].reactions, [{ emoji: "👍", user_ids: [2], names: ["Tori Wells"] }]);
await call("inbox_react", "t2", first.id, "👍");
assert.deepEqual((await read("t1", pair)).messages[0].reactions, []);
await fails(call("inbox_react", "t2", first.id, "x"), "bad_value");

// ---- Answer, edit, delete
c = await send("t2", pair, "Great", { reply: first.id });
assert.equal(last(c).parent_id, first.id);
await fails(send("t2", pair, "Hm", { reply: 9999 }), "unknown_comment");
await fails(call("inbox_edit", "t2", first.id, "x"), "not_allowed");
await fails(call("inbox_delete", "t2", first.id), "not_allowed");
c = await call("inbox_edit", "t1", first.id, "The offer came");
assert.deepEqual([c.messages[0].body, c.messages[0].edited_at !== null], ["The offer came", true]);
await fails(send("t1", pair, " "), "description_required");
await fails(send("t1", pair, "x".repeat(4001)), "comment_too_long");

// ---- Files
const f = await call("inbox_file", "t1", pair, "Passport Bartholomew.pdf", "application/pdf", b64("PDF of Bartholomew".repeat(9)));
await fails(call("inbox_file_get", "t2", f.id), "unknown_file");
c = await send("t1", pair, "", { files: [f.id] });
const withFile = last(c);
assert.equal(withFile.files[0].name, "Passport Bartholomew.pdf");
const got = await call("inbox_file_get", "t2", f.id);
assert.equal(Buffer.from(got.data, "base64").toString(), "PDF of Bartholomew".repeat(9));
assert.ok(!got.data.includes("\n"));
await fails(call("inbox_file_get", "t3", f.id), "unknown_file");
assert.deepEqual(await anywhere("Bartholomew"), []);
assert.equal((await bell("t2"))[0].body, "📎 Passport Bartholomew.pdf");
await fails(send("t1", pair, "again", { files: [f.id] }), "unknown_file");
await fails(call("inbox_file", "t1", pair, "a.exe", "", b64("x")), "blocked_file_type");
const v = await call("inbox_file", "t1", pair, "Voice", "audio/mp4", b64("v"), 65000, [1, 200]);
assert.deepEqual(v.wave, [1, 100]);
c = await send("t1", pair, "", { files: [v.id] });
assert.equal((await list("t2"))[0].last.words, "🎤 Voice message (1:05)");
c = await call("inbox_delete", "t1", withFile.id);
const gone = c.messages.find((m) => m.id === withFile.id);
assert.deepEqual([gone.deleted, gone.body, gone.files], [true, "", []]);
assert.equal(await num("select count(*) from private.inbox_files where id = $1", [f.id]), 0);
await fails(call("inbox_edit", "t1", withFile.id, "x"), "not_a_comment");

// ---- Paging
for (let i = 0; i < 25; i++) await send("t1", pair, `Line ${i}`);
c = await read("t1", pair, { count: 20 });
assert.deepEqual([c.messages.length, c.more, last(c).body], [20, true, "Line 24"]);
assert.equal((await read("t1", pair, { count: 200 })).more, false);
assert.deepEqual((await call("inbox_search", "t2", "line 2")).map((x) => x.words).slice(0, 2), ["Line 24", "Line 23"]);
assert.deepEqual(await call("inbox_search", "t2", "%"), []);

// ---- Groups
await fails(call("inbox_group", "t1", "  ", [2]), "group_name");
await fails(call("inbox_group", "t1", "Visa team", [1, 6]), "group_empty");
const g = Number(await call("inbox_group", "t1", " Visa  team ", [2, 5, 6]));
// Pressed twice: the same group, unless others are in it.
assert.equal(Number(await call("inbox_group", "t1", "Visa team", [6, 5, 2])), g);
c = await read("t2", g);
assert.deepEqual([c.chat.name, c.chat.manager, last(c).kind, c.people.length], ["Visa team", false, "group_made", 3]);
assert.equal((await list("t2")).find((x) => x.id === g).marked, true, "new to them");
await read("t2", g, { seen: last(c).id });
assert.equal((await list("t2")).find((x) => x.id === g).marked, false);
await fails(read("t3", g), "unknown_chat");
const old = last(await send("t1", g, "Only for the three of us"));
await fails(call("inbox_group_change", "t2", g, "add", [4]), "not_allowed");
await fails(call("inbox_group_change", "t3", g, "add", [3]), "unknown_chat");
await fails(call("inbox_group_change", "t1", pair, "rename", null, "Ours"), "not_allowed");
await call("inbox_group_change", "t1", g, "add", [4, 6]);
c = await read("t4", g);
assert.deepEqual(c.messages.map((m) => [m.kind, m.body]), [["group_added", "Devon Moss"]], "not what was before");
await fails(call("inbox_react", "t4", old.id, "👍"), "unknown_comment");
await fails(send("t4", g, "?", { reply: old.id }), "unknown_comment");
assert.deepEqual(await call("inbox_search", "t4", "three of us"), []);
// Muted: only when named.
await call("inbox_mine", "t4", g, null, true);
await db.exec("delete from public.report_notifications");
await send("t1", g, "Morning");
assert.equal((await bell("t4")).length, 0);
assert.equal((await call("report_badge", "t4")).inbox, 0);
await send("t1", g, "Morning @devon");
assert.deepEqual((await bell("t4")).map((x) => [x.title, x.body]), [["Ellis Ndege · Visa team", "Morning @devon"]]);
assert.deepEqual((await bell("t2")).map((x) => x.body), ["Morning @devon"]);
// Switched off altogether.
await db.exec("update private.app_users set notify_off = '{message}' where id = 5; delete from public.report_notifications");
await send("t1", g, "Hello @jem");
assert.equal((await bell("t5")).length, 0);
// What the phones are sent.
await db.exec(`
  insert into private.push_devices(fcm_token, user_id, token_hash, platform)
    select repeat('p', 30), 2, encode(extensions.digest('t2', 'sha256'), 'hex'), 'android'`);
const pushed = await scalar("select public.push_claim((select decrypted_secret from vault.secrets where name = 'push_job_token'))");
assert.deepEqual(pushed.map((x) => [x.user, x.title, x.body]), [[2, "Ellis Ndege · Visa team", "Hello @jem"]]);
// Managers.
await call("inbox_group_change", "t1", g, "manager", [2]);
await call("inbox_group_change", "t2", g, "member", [1]);
await fails(call("inbox_group_change", "t2", g, "member", [2]), "last_manager");
await fails(call("inbox_group_change", "t2", g, "remove", [2]), "unknown_user");
await call("inbox_group_change", "t2", g, "rename", null, "Visas");
const jems = last(await send("t5", g, "Rude"));
await fails(call("inbox_delete", "t1", jems.id), "not_allowed");
await call("inbox_delete", "t2", jems.id);
await call("inbox_group_change", "t2", g, "remove", [5]);
await fails(read("t5", g), "unknown_chat");
await db.query("select private.notify_open(5, 'message', 1, 'x', '', $1)", [`sahub://chat/${g}/${old.id}`]);
await db.exec("update private.app_users set notify_off = '{}' where id = 5");
await db.query("select private.notify_open(5, 'message', 1, 'x', '', $1)", [`sahub://chat/${g}/${old.id}`]);
assert.equal((await bell("t5")).length, 0, "no longer theirs to see");
await call("inbox_group_change", "t2", g, "leave");
c = await read("t1", g);
assert.deepEqual([c.chat.manager, c.messages.slice(-3).map((m) => m.kind)], [true, ["group_renamed", "comment", "group_removed", "group_left"].slice(-3)]);
await call("inbox_group_change", "t4", g, "leave");
await call("inbox_group_change", "t1", g, "leave");
assert.equal(await num("select count(*) from private.inbox_chats where id = $1", [g]), 0);
assert.equal(await num("select count(*) from private.inbox_messages where chat_id = $1", [g]), 0);

// ---- What's shared: each by their own rights
const team = Number(await call("inbox_group", "t1", "Team", [2, 3, 4]));
const share = async (who, card) => last(await send(who, team, "", { card })).id;
const seen = async (who, id) => (await read(who, team)).messages.find((m) => m.id === id).card;
let id = await share("t1", "sahub://task/10");
assert.equal((await seen("t2", id)).title, "Visa file");
assert.deepEqual(await seen("t4", id), { link: "sahub://task/10", kind: "task", ok: false });
known = (await read("t2", team)).stamp;
await db.exec("update public.activity_reports set status = 'done' where id = 10");
assert.equal((await read("t2", team, { known })).messages.at(-1).card.status, "done", "it shows how it is now");
id = await share("t1", "sahub://table/3/recAAAAAAAAAAAAAA");
let card = await seen("t1", id);
assert.deepEqual([card.title, card.table.name, card.table.rows[0].cells], ["Grace Hill", "Enrolments", { 1: "Grace Hill" }]);
assert.equal((await seen("t2", id)).ok, false);
assert.equal((await bell("t2")).at(0).body, "📇 Airtable", "no name for those who may not see it");
await fails(share("t2", "sahub://table/3/recAAAAAAAAAAAAAA"), "bad_card");
id = await share("t1", "sahub://table/3");
assert.equal((await seen("t1", id)).title, "Enrolments");
id = await share("t1", "sahub://student/recSTUDENT1");
assert.deepEqual([(await seen("t1", id)).title, (await seen("t3", id)).ok], ["Amina Sole", false]);
id = await share("t2", "sahub://client/brian%20k%C3%A9%20ott");
assert.deepEqual([(await seen("t2", id)).title, (await seen("t2", id)).applications[0].status], ["Brian Ké Ott", "Offer"]);
id = await share("t1", "sahub://news/7");
assert.deepEqual([(await seen("t2", id)).title, (await seen("t4", id)).ok], ["New fees", false]);
await fails(share("t1", "sahub://news/8"), "bad_card");
await fails(share("t1", "sahub://revenue/2026-12-01/2026-12-07"), "bad_card");
id = await share("t2", "sahub://revenue/2026-12-01/2026-12-07");
card = await seen("t2", id);
assert.deepEqual([card.cents, card.count, card.before_cents].map(Number), [7500, 2, 1000]);
assert.deepEqual(await seen("t1", id), { link: "sahub://revenue/2026-12-01/2026-12-07", kind: "revenue", ok: false });
// One payment, by those who see money.
await db.exec("update public.revenue_entries set note = 'M-Pesa · Grace Hill', purpose = 'Application fee', created_at = '2026-12-01T09:30:00' where id = 1");
// (Its number as the app makes them: 16 digits.)
const paid = 1766400000123456;
await db.query("update public.revenue_entries set id = $1 where id = 1", [paid]);
await fails(share("t1", `sahub://payment/${paid}`), "bad_card");
id = await share("t2", `sahub://payment/${paid}`);
card = await seen("t2", id);
assert.deepEqual([card.ok, card.title, card.about, Number(card.cents), card.date], [true, "M-Pesa · Grace Hill", "Application fee", 5000, "2026-12-01"]);
assert.deepEqual(await seen("t1", id), { link: `sahub://payment/${paid}`, kind: "payment", ok: false });
assert.equal((await list("t1")).find((x) => x.id === team).last.words, "💳 Payment", "nothing of it for the others");
await fails(share("t2", "sahub://payment/99"), "bad_card");
for (const bad of ["https://example.com", "sahub://payment/x", "sahub://chat/1", "sahub://task/x", "sahub://revenue/2026-13-01/2026-13-02",
  "sahub://client/nobody", "sahub://task/999"]) await fails(share("t2", bad), "bad_card");

// ---- Forwarding
id = last(await send("t1", team, "The plan")).id;
assert.equal(await call("inbox_forward", "t1", "chat", id, [pair], [10]), 2);
c = await read("t2", pair);
assert.deepEqual([last(c).body, last(c).forwarded, last(c).user_id], ["The plan", true, 1]);
await fails(call("inbox_edit", "t1", last(c).id, "x"), "not_allowed");
const said = (await call("task_chat", "t1", 10)).messages.at(-1);
assert.deepEqual([said.body, said.forwarded], ["The plan", true]);
await fails(call("inbox_forward", "t1", "chat", id, null, [11]), "not_allowed");
await fails(call("inbox_forward", "t4", "chat", id, [pair], null), "unknown_chat");
const tf = await call("task_chat_file", "t1", 10, "Offer.pdf", "application/pdf", b64("offer"));
const tm = (await call("task_chat_send", "t1", 10, "See", null, [tf.id], null)).messages.at(-1);
await call("inbox_forward", "t1", "task", tm.id, [team], null);
const sent = last(await read("t2", team));
assert.deepEqual([sent.body, sent.files[0].name], ["See", "Offer.pdf"]);
assert.equal(Buffer.from((await call("inbox_file_get", "t2", sent.files[0].id)).data, "base64").toString(), "offer");
await fails(call("inbox_forward", "t4", "task", tm.id, [team], null), "not_allowed");
await call("inbox_forward", "t2", "chat", sent.id, null, [10]);
assert.equal((await call("task_chat", "t1", 10)).messages.at(-1).files[0].name, "Offer.pdf");

// ---- Cards in a task's conversation
const say = (who, body, card, o = {}) => call("task_chat_send", who, o.task ?? 10, body, null, null, o.key ?? null, card);
const chatOf = async (who, task = 10) => (await call("task_chat", who, task)).messages.at(-1);
const pay = `sahub://payment/${paid}`;
let tcard = (await say("t2", "", pay, { key: "k1" })).messages.at(-1);
assert.deepEqual([tcard.body, tcard.card.ok, Number(tcard.card.cents)], ["", true, 5000]);
assert.deepEqual((await chatOf("t1")).card, { link: pay, kind: "payment", ok: false }, "each reader's own rights");
assert.equal((await say("t2", "", pay, { key: "k1" })).messages.at(-1).id, tcard.id, "sent twice, there once");
assert.equal(await scalar("select private.comment_words(c) from public.report_comments c where id = $1", [tcard.id]), "💳 Payment");
assert.equal((await call("inbox_list", "t1")).tasks[0].last.words, "💳 Payment");
await fails(say("t1", "Look", pay), "bad_card");
await fails(say("t2", "", "https://example.com"), "bad_card");
await fails(say("t2", "", null), "description_required");
// Words added and taken off again: the card is enough.
await call("task_chat_edit", "t2", tcard.id, "This one");
assert.equal((await call("task_chat_edit", "t2", tcard.id, "")).messages.at(-1).card.ok, true);
// On to a chat and back, as a card; not by one who can't see it.
await call("inbox_forward", "t2", "task", tcard.id, [team], [10]);
assert.deepEqual([last(await read("t2", team)).card.title, (await chatOf("t2")).card.link], ["M-Pesa · Grace Hill", pay]);
await fails(call("inbox_forward", "t1", "task", tcard.id, [team], null), "nothing_to_send");
await fails(call("task_chat_forward", "t1", tcard.id, [10]), "nothing_to_send");
await call("task_chat_forward", "t2", tcard.id, [10]);
assert.deepEqual([(await chatOf("t2")).card.ok, (await chatOf("t2")).forwarded], [true, true]);
const chatCard = await share("t2", "sahub://news/7");
await call("inbox_forward", "t2", "chat", chatCard, null, [10]);
tcard = await chatOf("t1");
assert.deepEqual([tcard.body, tcard.card.title], ["", "New fees"]);
const taken = (await call("task_chat_delete", "t2", tcard.id)).messages.at(-1);
assert.deepEqual([taken.deleted, taken.card], [true, null]);
assert.equal(await scalar("select card from public.report_comments where id = $1", [tcard.id]), null);
// Put back as the rest of this test knows it.
await db.exec("delete from public.report_comments where card is not null or deleted_at is not null");

// ---- Tasks in the list
let all = await call("inbox_list", "t1");
assert.deepEqual(all.tasks.map((t) => [t.id, t.title, t.unread, t.last.words]), [[10, "Visa file", 1, "📎 Offer.pdf See"]]);
assert.deepEqual((await call("inbox_list", "t4")).tasks, [], "Tasks isn't one of their pages");
// The ticks of one's own last message in a task, the same way.
await scalar("insert into public.report_comments(report_id, user_id, body) values (10, 2, 'Ticks')");
const ticks = Number(await scalar("select max(id) from public.report_comments"));
const taskTick = async (who) => { const l = (await call("inbox_list", who)).tasks[0].last; return [l.got, l.seen]; };
const other = async () => {
  const p = (await call("task_chat", "t2", 10, null, null, null)).people.find((x) => x.id === 1);
  return [p.got >= ticks, p.upto >= ticks];
};
assert.deepEqual([await taskTick("t2"), await other()], [[true, false], [true, false]], "online: reached as it's sent");
await away(1);
assert.deepEqual([await taskTick("t2"), await other()], [[false, false], [false, false]], "sent");
assert.deepEqual(await taskTick("t1"), [null, null], "not one's own");
await call("report_badge", "t1");
assert.deepEqual([await taskTick("t2"), await other()], [[true, false], [true, false]], "reached");
await call("task_chat", "t1", 10, null, ticks, null);
assert.deepEqual([await taskTick("t2"), await other()], [[true, true], [true, true]], "seen");
await scalar("delete from public.report_comments where id = $1", [ticks]);
assert.deepEqual((await call("inbox_list", "t3")).tasks, [], "an admin isn't on it");
all = await call("inbox_list", "t1");
assert.equal((await call("inbox_list", "t1", all.stamp)).chats, undefined, "the same as they have");

// ---- One's own settings
await call("inbox_mine", "t2", pair, true, null, true);
let mine = (await list("t2")).find((x) => x.id === pair);
assert.deepEqual([mine.pinned, mine.archived], [true, true]);
assert.equal((await list("t1")).find((x) => x.id === pair).pinned, false);
await send("t1", pair, "Back");
assert.equal((await list("t2")).find((x) => x.id === pair).archived, false);
await call("inbox_mine", "t2", pair, null, null, null, false);
mine = (await list("t2")).find((x) => x.id === pair);
assert.deepEqual([mine.unread, mine.marked], [0, false]);
await call("inbox_mine", "t2", pair, null, null, null, true);
assert.equal((await list("t2")).find((x) => x.id === pair).marked, true);

// ---- Links
const web = last(await send("t1", pair, "See https://example.com/a.")).id;
assert.equal(await call("inbox_page_ask", "t2", web), "https://example.com/a");
assert.equal(await call("inbox_page_ask", "t2", web), null, "asked already");
await call("inbox_page_save", web, "https://example.com/a", "Deadlines", "For May", b64("img"), "image/png");
c = await read("t2", pair);
assert.deepEqual(last(c).link, { url: "https://example.com/a", title: "Deadlines", about: "For May", image: true });
assert.equal(await call("inbox_page_picture", "t2", web), b64("img"));
assert.deepEqual(await anywhere("Deadlines"), []);
await call("inbox_edit", "t1", web, "See https://example.com/b");
assert.equal(last(await read("t2", pair)).link, null);
await call("inbox_page_save", web, "https://example.com/a", "Old", "");
assert.equal(last(await read("t2", pair)).link, null);

// ---- Any of the app's emoji as a reaction
c = await call("inbox_react", "t2", web, "🎓");
assert.deepEqual(last(c).reactions.map((r) => [r.emoji, r.user_ids]), [["🎓", [2]]]);
c = await call("inbox_react", "t2", web, "🎓");
assert.deepEqual(last(c).reactions, [], "taken back");
for (const bad of ["🤡", "ok", "", null]) await fails(call("inbox_react", "t2", web, bad), "bad_value");

// ---- Who is writing on a task
const pingAt = () => scalar("select at::text from public.inbox_ping where id = 2");
let rang = await pingAt();
await call("task_chat", "t2", 10, null, null, true);
assert.notEqual(await pingAt(), rang, "the bell rings when they start");
rang = await pingAt();
await call("task_chat", "t2", 10, null, null, true);
await call("task_chat", "t2", 10, null, null, null);
assert.equal(await pingAt(), rang, "said once");
assert.deepEqual(await call("inbox_typing", "t1"), [], "an app from before is told of chats only");
assert.deepEqual(await call("inbox_typing", "t1", true), [{ task: 10, names: ["Tori Wells"] }]);
assert.deepEqual(await call("inbox_typing", "t2", true), [], "not oneself");
assert.deepEqual(await call("inbox_typing", "t3", true), [], "an admin isn't on it");
assert.deepEqual(await call("inbox_typing", "t4", true), [], "Tasks isn't one of their pages");
await call("task_chat", "t2", 10, null, null, false);
assert.notEqual(await pingAt(), rang, "and when they stop");
assert.deepEqual(await call("inbox_typing", "t1", true), []);

// ---- Named with an @: the list says so until it's seen
const squad = Number(await call("inbox_group", "t1", "Named here", [2, 5]));
const named = async (who) => (await list(who)).find((x) => x.id === squad).named;
await send("t1", squad, "Hello all, write to tori@example.com");
assert.equal(await named("t2"), false);
const at = last(await send("t1", squad, "@tori can you look?")).id;
assert.deepEqual([await named("t1"), await named("t2"), await named("t5")], [false, true, false]);
await send("t1", squad, "Today, please");
assert.equal(await named("t2"), true, "still, with more after it");
await read("t2", squad, { seen: at });
assert.equal(await named("t2"), false);

// ---- Inside one chat: search, and its photos, files and links
await send("t1", pair, "The blue folder");
await send("t1", squad, "The blue chair");
const words = async (...a) => (await call("inbox_search", ...a)).map((x) => x.words);
assert.deepEqual(await words("t2", "blue"), ["The blue chair", "The blue folder"]);
assert.deepEqual(await words("t2", "blue", pair), ["The blue folder"]);
assert.deepEqual(await words("t3", "blue", pair), [], "not someone who isn't in it");
const pic = (await call("inbox_file", "t1", squad, "Desk.png", "image/png", b64("png"), null, null)).id;
const talk = (await call("inbox_file", "t1", squad, "v.m4a", "audio/mp4", b64("abc"), 2000, "{1,2}")).id;
await send("t1", squad, "", { files: [pic] });
await send("t1", squad, "", { files: [talk] });
const linked = last(await send("t2", squad, "Read https://example.com/rules, please")).id;
let things = await call("inbox_things", "t5", squad);
assert.deepEqual(things.files.map((f) => [f.name, f.user_name, f.message > 0]), [["Desk.png", "Ellis Ndege", true]]);
assert.deepEqual(things.links.map((l) => [l.message, l.url, l.user_name]), [[linked, "https://example.com/rules", "Tori Wells"]]);
await fails(call("inbox_things", "t3", squad), "unknown_chat");
await call("inbox_group_change", "t1", squad, "add", [4], null);
things = await call("inbox_things", "t4", squad);
assert.deepEqual([things.files, things.links], [[], []], "nothing from before they were added");

// ---- Kept at the top, starred
const top = async (who) => (await read(who, squad)).chat.pin;
const chair = (await call("inbox_search", "t2", "blue chair", squad))[0].id;
await call("inbox_pin", "t2", chair, true);
assert.deepEqual([(await top("t1")).words, (await top("t1")).user_name], ["The blue chair", "Ellis Ndege"]);
assert.equal(await top("t4"), null, "not one from before they were added");
await call("inbox_pin", "t1", at, true);
await call("inbox_pin", "t1", chair, false);
assert.equal((await top("t2")).id, at, "taking off another one leaves this one");
await fails(call("inbox_pin", "t3", chair, true), "unknown_comment");
known = (await read("t2", squad)).stamp;
await call("inbox_star", "t2", [chair, at], true);
c = await read("t2", squad, { known });
assert.deepEqual(c.messages.filter((m) => m.starred).map((m) => m.id).sort(), [chair, at].sort());
assert.equal((await read("t1", squad)).messages.some((m) => m.starred), false, "one's own");
assert.deepEqual((await call("inbox_starred", "t2")).map((x) => x.id).sort(), [chair, at].sort());
await call("inbox_star", "t2", [at], false);
assert.deepEqual((await call("inbox_starred", "t2")).map((x) => x.words), ["The blue chair"]);
await fails(call("inbox_star", "t3", [chair], true), "unknown_comment");
assert.deepEqual(await call("inbox_starred", "t1"), []);

// ---- Several at once
const some = [];
for (const w of ["One", "Two", "Three"]) some.push(last(await send("t1", squad, w)).id);
assert.equal(await call("inbox_forward_many", "t1", "chat", [some[1], some[0]], [pair], null, "on-1"), 2);
assert.equal(await call("inbox_forward_many", "t1", "chat", [some[1], some[0]], [pair], null, "on-1"), 0, "asked twice, sent once");
assert.deepEqual((await read("t1", pair)).messages.slice(-2).map((m) => m.body), ["One", "Two"], "in the order they were said");
await fails(call("inbox_delete_many", "t2", some), "not_allowed");
assert.equal((await read("t2", squad)).messages.filter((m) => some.includes(m.id) && m.deleted).length, 0, "all or nothing");
await call("inbox_star", "t2", [some[0]], true);
await call("inbox_pin", "t1", some[0], true);
c = await call("inbox_delete_many", "t1", some);
assert.equal(c.messages.filter((m) => some.includes(m.id) && m.deleted).length, 3);
assert.deepEqual([c.chat.pin, (await call("inbox_starred", "t2")).length], [null, 1], "gone from the top and the stars too");

// ---- Polls
c = await call("inbox_poll", "t1", squad, "Lunch on Friday?", ["Pilau", " ", "Chapati", "pilau"], false, "poll-1");
const poll = last(c).id;
assert.deepEqual([last(c).body, last(c).poll.options.map((o) => o.text), last(c).poll.many], ["Lunch on Friday?", ["Pilau", "Chapati"], false]);
assert.equal(last(await call("inbox_poll", "t1", squad, "Lunch on Friday?", ["Pilau", "Chapati"], false, "poll-1")).id, poll, "sent twice, there once");
assert.equal((await list("t2")).find((x) => x.id === squad).last.words, "📊 Poll: Lunch on Friday?");
assert.deepEqual(await anywhere("Chapati"), []);
const votes = (x) => x.messages.find((m) => m.id === poll).poll.options.map((o) => o.user_ids);
assert.deepEqual(votes(await call("inbox_vote", "t2", poll, [0])), [[2], []]);
assert.deepEqual(votes(await call("inbox_vote", "t2", poll, [1])), [[], [2]], "another choice takes its place");
await fails(call("inbox_vote", "t2", poll, [0, 1]), "bad_value");
await fails(call("inbox_vote", "t2", poll, [2]), "bad_value");
await fails(call("inbox_vote", "t3", poll, [0]), "unknown_comment");
await fails(call("inbox_vote", "t2", at, [0]), "bad_value");
await fails(call("inbox_edit", "t1", poll, "Dinner?"), "not_allowed");
await fails(call("inbox_poll", "t1", squad, "One?", ["Yes"], false), "bad_poll");
const many = last(await call("inbox_poll", "t2", squad, "Which days?", ["Mon", "Tue", "Wed"], true)).id;
c = await call("inbox_vote", "t5", many, [0, 2]);
assert.deepEqual(last(c).poll.options.map((o) => o.names), [["Jem Fox"], [], ["Jem Fox"]]);
assert.deepEqual(last(await call("inbox_vote", "t5", many, [])).poll.options.map((o) => o.names), [[], [], []]);
await fails(call("inbox_poll_close", "t5", many), "not_allowed");
assert.equal(last(await call("inbox_poll_close", "t1", many)).poll.closed, true, "a manager may");
await fails(call("inbox_vote", "t5", many, [1]), "poll_closed");
await call("inbox_forward", "t1", "chat", poll, [pair], null);
c = await read("t2", pair);
assert.deepEqual([last(c).body, last(c).poll], ["Lunch on Friday?\n• Pilau\n• Chapati", null]);
c = await call("inbox_delete", "t1", poll);
assert.equal(c.messages.find((m) => m.id === poll).poll, null);

// ---- More that a poll can do (20270211090000_poll_more.sql)
const ask = (who, text, o = {}) => call("inbox_poll_ask", who, squad, text, o.options ?? ["Yes", "No"], o.many ?? false, o.key ?? null, o.ends ?? null, o.hidden ?? false, o.open ?? false);
const secret = last(await ask("t1", "Move the office?", { hidden: true, many: true })).id;
const of = (x, id) => x.messages.find((m) => m.id === id).poll;
await call("inbox_vote", "t2", secret, [0]);
c = await call("inbox_vote", "t5", secret, [0, 1]);
assert.equal(of(c, secret).hidden, true);
assert.equal(of(c, secret).options[0].user_ids.length, 2, "how many is seen");
assert.deepEqual(of(c, secret).options[1].user_ids, [5], "and one's own");
c = await read("t1", squad);
const anon = of(c, secret).options;
assert.ok(anon.flatMap((o) => o.user_ids).every((id) => id < 0), "not who, by the one who asked either");
assert.deepEqual([...new Set(anon.flatMap((o) => o.names))], ["Someone"]);
assert.equal(new Set(anon.flatMap((o) => o.user_ids)).size, 2, "people can still be counted");
const ends = last(await ask("t1", "By tonight?", { ends: new Date(Date.now() + 3600e3).toISOString() })).id;
assert.equal(of(await call("inbox_vote", "t2", ends, [0]), ends).closed, false);
await fails(ask("t1", "Late?", { ends: new Date(Date.now() - 1000).toISOString() }), "bad_poll_end");
await fails(ask("t1", "Late?", { ends: new Date(Date.now() + 400 * 864e5).toISOString() }), "bad_poll_end");
await db.exec(`update private.inbox_messages set poll = private.inbox_seal(jsonb_set(private.inbox_open(poll, private.inbox_key())::jsonb,
  '{ends}', to_jsonb(now() - interval '1 second'))::text, private.inbox_key()) where id = ${ends}`);
assert.equal(of(await read("t2", squad), ends).closed, true, "it ended by itself");
await fails(call("inbox_vote", "t2", ends, [1]), "poll_closed");
const addable = last(await ask("t1", "What to eat?", { open: true })).id;
await call("inbox_vote", "t2", addable, [1]);
c = await call("inbox_poll_add", "t2", addable, " Maybe ");
assert.deepEqual(of(c, addable).options.map((o) => [o.text, o.user_ids.length]), [["Yes", 0], ["No", 1], ["Maybe", 0]], "last, and votes stay");
assert.deepEqual(of(await call("inbox_vote", "t5", addable, [2]), addable).options[2].user_ids, [5]);
await fails(call("inbox_poll_add", "t2", addable, "maybe"), "poll_answer_there");
await fails(call("inbox_poll_add", "t2", addable, " "), "bad_poll");
await fails(call("inbox_poll_add", "t3", addable, "Me too"), "unknown_comment");
await fails(call("inbox_poll_add", "t2", secret, "Later"), "not_allowed");
for (let i = 4; i <= 10; i++) await call("inbox_poll_add", "t5", addable, `No. ${i}`);
await fails(call("inbox_poll_add", "t5", addable, "No. 11"), "bad_poll");
await call("inbox_poll_close", "t1", addable);
await fails(call("inbox_poll_add", "t2", addable, "One more"), "poll_closed");

// ---- Sent later
const soon = (min) => new Date(Date.now() + min * 60000).toISOString();
const later = (who, body, min, o = {}) => call("inbox_later_add", who, squad, body, soon(min), null, o.files ?? null, o.key ?? null, o.card ?? null);
const due = () => scalar("select private.inbox_later_run()").then(Number);
const doc = (await call("inbox_file", "t1", squad, "Plan.pdf", "application/pdf", b64("plan"), null, null)).id;
let waits = await later("t1", "Good morning", 60, { files: [doc], key: "later-1" });
assert.deepEqual([waits.length, waits[0].body, waits[0].files[0].name], [1, "Good morning", "Plan.pdf"]);
assert.equal((await later("t1", "Good morning", 60, { files: [doc], key: "later-1" })).length, 1, "asked twice, there once");
assert.deepEqual(await anywhere("Good morning"), []);
// Changed before it was asked again: the one that waits is that one now.
const doc2 = (await call("inbox_file", "t1", squad, "New plan.pdf", "application/pdf", b64("new"), null, null)).id;
waits = await later("t1", "Good evening", 90, { files: [doc2], key: "later-1" });
assert.deepEqual([waits.length, waits[0].body, waits[0].files.map((f) => f.name)], [1, "Good evening", ["New plan.pdf"]]);
const doc3 = (await call("inbox_file", "t1", squad, "Plan.pdf", "application/pdf", b64("plan"), null, null)).id;
waits = await later("t1", "Good morning", 60, { files: [doc3], key: "later-1" });
assert.deepEqual([(await read("t1", squad)).chat.later, (await read("t2", squad)).chat.later], [1, 0]);
assert.deepEqual(await call("inbox_later", "t2", squad), [], "nobody else sees it");
assert.equal(await due(), 0);
await fails(later("t1", "Before", -60), "bad_time");
await fails(call("inbox_later_change", "t2", waits[0].id, "drop"), "unknown_comment");
await call("inbox_later_change", "t1", waits[0].id, "at", soon(120));
// (A day later its file is still there.)
await db.query("update private.inbox_files set created_at = now() - interval '3 days' where id = $1", [doc3]);
await call("inbox_file", "t1", squad, "x.txt", "text/plain", b64("x"), null, null);
await db.exec("update private.inbox_later set send_at = now() - interval '1 second'");
assert.equal(await due(), 1);
c = await read("t2", squad);
assert.deepEqual([last(c).body, last(c).user_id, last(c).files[0].name], ["Good morning", 1, "Plan.pdf"]);
assert.equal((await bell("t2")).at(0).body, "📎 Plan.pdf Good morning");
assert.equal(await due(), 0, "once");
assert.deepEqual(await later("t1", "Good morning", 60, { key: "later-1" }), [], "it went already");
waits = await later("t1", "Now then", 60);
assert.deepEqual(await call("inbox_later_change", "t1", waits[0].id, "now"), []);
assert.equal(last(await read("t2", squad)).body, "Now then");
waits = await later("t1", "Never", 60);
assert.deepEqual(await call("inbox_later_change", "t1", waits[0].id, "drop"), []);

// ---- A group's look
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(200, 7)]).toString("base64");
await call("inbox_group_look", "t1", squad, "Who does what", jpeg);
c = (await read("t2", squad)).chat;
assert.deepEqual([c.about, c.picture], ["Who does what", 1]);
assert.equal(await call("inbox_group_picture", "t2", squad), jpeg);
assert.equal((await list("t2")).find((x) => x.id === squad).picture, 1);
assert.deepEqual(await anywhere("Who does what"), []);
await fails(call("inbox_group_picture", "t3", squad), "unknown_chat");
await fails(call("inbox_group_look", "t2", squad, "Mine", null), "not_allowed");
await fails(call("inbox_group_look", "t1", squad, null, b64("x".repeat(300))), "bad_file");
await fails(call("inbox_group_look", "t1", pair, "Us", null), "not_allowed");
await call("inbox_group_look", "t1", squad, null, "");
c = (await read("t2", squad)).chat;
assert.deepEqual([c.about, c.picture], ["Who does what", null]);

// ---- Here, and what they're doing
const him = async (who) => (await read(who, pair)).chat.seen_at;
assert.equal(await him("t1"), null);
await call("inbox_here", "t2");
assert.ok(await him("t1"));
assert.equal((await read("t1", squad)).chat.seen_at, null, "only between two people");
await call("inbox_presence_set", "t1", null, null, true);
assert.equal(await him("t1"), null, "whoever hides theirs doesn't see it either");
await call("inbox_here", "t1");
assert.equal(await him("t2"), null, "hidden");
const profile = (viewer) => scalar(`select private.staff_profile_json(${viewer}, 1)`);
assert.deepEqual([(await profile(2)).last_active, (await profile(2)).last_active_hidden], [null, true], "on the profile too");
assert.ok((await profile(1)).last_active && (await profile(3)).last_active, "their own, and an admin");
await call("inbox_presence_set", "t1", null, null, false);
assert.ok(await him("t2"));
await call("inbox_presence_set", "t1", " With a  client ", soon(30), null);
const doing = async () => (await call("inbox_staff", "t2")).find((p) => p.id === 1).status;
assert.equal((await doing()).text, "With a client");
assert.equal((await read("t2", pair)).people.find((p) => p.id === 1).status.text, "With a client");
await call("inbox_presence_set", "t1", null, null, true);
assert.equal((await call("inbox_presence", "t1")).status.text, "With a client", "the other setting leaves it");
await db.exec("update private.inbox_presence set status_until = now() - interval '1 minute' where user_id = 1");
assert.equal(await doing(), null, "over");
await fails(call("inbox_presence_set", "t1", "x".repeat(61), null, null), "status_too_long");
await fails(call("inbox_presence_set", "t1", "Out", soon(-5), null), "bad_time");
await call("inbox_presence_set", "t1", "", null, false);
assert.deepEqual(await call("inbox_presence", "t1"), { status: null, hide_seen: false });

// ---- Office announcements
await fails(call("inbox_office", "t1"), "not_allowed");
const office = Number(await call("inbox_office", "t3"));
assert.equal(Number(await call("inbox_office", "t3")), office, "there is one");
await fails(send("t1", office, "Hello"), "admins_write");
await send("t3", office, "Closed on Monday");
c = await read("t1", office);
assert.deepEqual([last(c).body, c.chat.office, c.chat.write, c.chat.manager], ["Closed on Monday", true, false, false]);
assert.deepEqual([(await read("t3", office)).chat.write, (await read("t3", office)).chat.manager], [true, true]);
assert.equal((await list("t4")).find((x) => x.id === office).unread, 1);
await read("t4", office, { seen: last(c).id });
assert.deepEqual((await read("t3", office)).people.filter((p) => p.upto >= last(c).id).map((p) => p.name), ["Ada Admin", "Devon Moss"], "who has read it");
for (const what of ["leave", "rename", "add", "remove"]) {
  await fails(call("inbox_group_change", "t3", office, what, [1], "X"), "not_allowed");
}
await fails(call("inbox_poll", "t1", office, "Eh?", ["Yes", "No"], false), "admins_write");
await fails(call("inbox_forward", "t1", "chat", at, [office], null), "admins_write");
await fails(call("inbox_pin", "t1", last(c).id, true), "admins_write");
await fails(call("inbox_delete", "t1", last(c).id), "not_allowed");
await call("inbox_react", "t1", last(c).id, "👍");
await db.exec("insert into private.app_users(id, full_name, username, role) values (7, 'Nia New', 'nia', 'team'); insert into private.admin_tokens(token_hash, user_id) values (encode(extensions.digest('t7', 'sha256'), 'hex'), 7)");
const fresh = (await list("t7")).find((x) => x.id === office);
assert.deepEqual([fresh.last.words, fresh.unread], ["Closed on Monday", 0], "someone new sees the earlier ones, as seen");
await db.exec("update private.app_users set role = 'team' where id = 3");
assert.equal((await read("t3", office)).chat.write, false, "no longer an admin");
await db.exec("update private.app_users set role = 'admin' where id = 3; delete from private.app_users where id = 7");

// ---- Room for files
await fails(call("inbox_storage", "t1"), "not_allowed");
let room = await call("inbox_storage", "t3");
assert.ok(room.used > 0 && room.limit === 250 * 1024 * 1024);
assert.equal(room.old.find((o) => o.months === 6).files, 0);
await db.query("update private.inbox_files set created_at = now() - interval '7 months' where id = $1", [doc3]);
room = await call("inbox_storage", "t3");
assert.deepEqual(room.old.map((o) => [o.months, o.files, Number(o.size)]), [[3, 1, 4], [6, 1, 4], [12, 0, 0]]);
await fails(call("inbox_storage_clear", "t1", 6), "not_allowed");
await fails(call("inbox_storage_clear", "t3", 0), "bad_value");
known = (await read("t2", squad)).stamp;
const less = await call("inbox_storage_clear", "t3", 6);
assert.equal(Number(room.used) - Number(less.used), 4);
c = await read("t2", squad, { known });
const cleared = c.messages.find((m) => m.files.some((f) => f.id === doc3));
assert.deepEqual([cleared.files[0].name, cleared.files[0].gone, cleared.body], ["Plan.pdf", true, "Good morning"]);
await fails(call("inbox_file_get", "t2", doc3), "unknown_file");
await call("inbox_forward", "t2", "chat", cleared.id, [pair], null);
assert.deepEqual([last(await read("t2", pair)).body, last(await read("t2", pair)).files], ["Good morning", []]);

// ---- Files outside the database (20270208090000_file_store.sql): sending,
// opening and forwarding work the same with one that's in storage. (The
// job itself: file_store_sql_test. Tasks' and forms' ways are stand-ins.)
await db.exec(`
create table private.office_forms(id bigint primary key, size int, updated_at timestamptz);
create table private.office_form_files(form_id bigint primary key, data bytea);
create function public.office_form_save(text, p_id bigint, text, text, text, text, text, text, text) returns bigint language sql as
  $$select (select coalesce(sum(size), 0) from private.office_forms where id is distinct from p_id)$$;
create function public.office_form_get(p_token text, p_id bigint, p_links boolean) returns jsonb language sql as $$select null::jsonb$$;
set check_function_bodies = off;
create function public.report_file_get(p_token text, p_file bigint, p_links boolean) returns jsonb language sql as
  $$select private.file_out(data, p_links) from public.report_files where id = p_file$$;
`);
await run("20270208090000_file_store");
await run("20270208090000_file_store");
await db.exec(`insert into private.file_places values ('backblaze', 's3.eu-central-003.backblazeb2.com', 'eu-central-003', 'made-up-bucket');
update private.file_store_config set place = 'backblaze', on_now = true;
select vault.create_secret('keyid', 'files_backblaze_key_id'); select vault.create_secret('secret', 'files_backblaze_key')`);
const jobToken = await scalar("select decrypted_secret from vault.secrets where name = 'file_store_job_token'");
const shotData = Buffer.alloc(9000, "photo ").toString("base64");
const beach = await call("inbox_file", "t2", squad, "Beach.jpg", "image/jpeg", shotData, null, null);
await call("inbox_send", "t2", squad, "Look", null, [beach.id], "away-1", null, 60);
const wasUsed = Number((await call("inbox_storage", "t3")).used);
for (let n; (n = await call("file_store_next", jobToken));) {
  const { createHash } = await import("node:crypto");
  const back = createHash("sha256").update(Buffer.from(n.body, "base64")).digest("hex");
  assert.equal(await call("file_store_done", jobToken, n.id, back), true);
}
assert.equal(wasUsed - Number((await call("inbox_storage", "t3")).used) >= 9000, true);
const shot = last(await read("t1", squad));
assert.deepEqual([shot.files[0].name, shot.files[0].size, shot.files[0].gone], ["Beach.jpg", 9000, false]);
const inBucket = await call("inbox_file_get", "t1", beach.id, true);
await fails(call("inbox_file_get", "t1", beach.id), "update_required");
const nameOf = (x) => /files\/([0-9a-f-]{36})/.exec(x.link)[1];
await call("inbox_forward", "t2", "chat", shot.id, [pair], [10]);
const sentOn = last(await read("t2", pair)).files[0];
assert.equal(nameOf(await call("inbox_file_get", "t2", sentOn.id, true)), nameOf(inBucket), "one file, in both chats");
const onTask = await scalar("select max(id) from public.report_files");
assert.equal(nameOf(await call("report_file_get", "t2", onTask, true)), nameOf(inBucket), "and on the task");
await call("inbox_forward", "t2", "task", await scalar("select comment_id from public.report_files where id = $1", [onTask]), [pair], null);
const andBack = last(await read("t2", pair)).files[0];
assert.notEqual(andBack.id, sentOn.id);
assert.equal(nameOf(await call("inbox_file_get", "t2", andBack.id, true)), nameOf(inBucket), "and back again");

// ---- Messages on a task reach people (20270212090000_task_message_alerts.sql)
await run("20270212090000_task_message_alerts");
await run("20270212090000_task_message_alerts");
const told = async () => (await db.query(`select user_id::int u, kind k from public.report_notifications
  where report_id = 10 and read_at is null order by user_id, kind`)).rows.map((r) => `${r.u} ${r.k}`);
const sayTask = (who, body) => call("task_chat_send", who, 10, body, null, null, null);
await db.exec("delete from public.report_notifications");
assert.equal(await scalar("select pops_up from private.notification_kinds where kind = 'comment'"), true);
ring = await ringAt();
// Ellis does it, Tori reviews it: she hears of it before she has reviewed anything.
await sayTask("t1", "The letter came");
assert.deepEqual(await told(), ["2 comment"]);
assert.notEqual(await ringAt(), ring, "computers hear of it at once");
await sayTask("t1", "And the receipt");
const ten = async (who) => (await call("report_badge", who)).tasks;
assert.deepEqual(await ten("t2"), { 10: 2 }, "the number on the task");
assert.deepEqual(await ten("t1"), {}, "not for one's own");
// On the task and namedTask with an @: told that they were namedTask, once.
const namedTask = last(await sayTask("t1", "@tori can you check it?"));
assert.deepEqual(await told(), ["2 comment", "2 comment", "2 mention"]);
// Its words changed: nobody is told again; someone namedTask only now is.
await call("task_chat_edit", "t1", namedTask.id, "@tori can you check it today?");
assert.equal((await told()).length, 3);
await call("task_chat_edit", "t1", namedTask.id, "@tori or @ada, can you check it today?");
assert.deepEqual(await told(), ["2 comment", "2 comment", "2 mention", "3 mention"]);
// Mentions switched off: still a message on their task.
await db.exec("delete from public.report_notifications; update private.app_users set notify_off = '{mention}' where id = 2");
await sayTask("t1", "@tori hello");
assert.deepEqual(await told(), ["2 comment"]);
await db.exec("update private.app_users set notify_off = '{}' where id = 2");
// Read in the conversation: read under the bell, up to there.
const seenTask = last(await sayTask("t1", "One more"));
await sayTask("t1", "And another");
await db.exec("insert into public.report_notifications (user_id, kind, report_id) values (2, 'assigned', 10)");
await call("task_chat", "t2", 10, null, seenTask.id, null);
assert.deepEqual(await told(), ["2 assigned", "2 comment"]);
// Opened: nothing of it is new. Nobody else's, no other task's.
await db.exec("insert into public.report_notifications (user_id, kind, report_id) values (3, 'assigned', 10), (5, 'assigned', 11)");
assert.equal(await call("report_task_opened", "t2", 10), 2);
assert.equal(await call("report_task_opened", "t2", 11), 0);
assert.deepEqual(await told(), ["3 assigned"]);
assert.deepEqual(await ten("t2"), {});
assert.deepEqual(await ten("t5"), { 11: 1 });
// Put off until later: it still comes.
await db.exec("insert into public.report_notifications (user_id, kind, report_id, remind_at) values (2, 'comment', 10, now() + interval '1 hour')");
assert.equal(await call("report_task_opened", "t2", 10), 0);
assert.equal(await num("select count(*) from public.report_notifications where user_id = 2 and remind_at is not null and read_at is null"), 1);
await fails(call("report_task_opened", "t9", 10), "not_signed_in");

// ---- Someone leaves the office
await db.exec("update private.app_users set active = false where id = 2");
assert.equal((await read("t1", pair)).chat.closed, true);
await fails(send("t1", pair, "Hi"), "person_left");
assert.deepEqual((await call("inbox_staff", "t1")).map((p) => p.name), ["Ada Admin", "Devon Moss", "Jem Fox"]);

// ---- Who may call what
const open = (await db.query(`select p.proname n, n.nspname s,
    has_function_privilege('anon', p.oid, 'execute') anon, has_function_privilege('service_role', p.oid, 'execute') svc
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname like 'inbox\\_%'`)).rows;
for (const x of open) {
  const own = x.n === "inbox_page_ask" || x.n === "inbox_page_save";
  assert.equal(x.anon, x.s === "public" && !own, x.n);
  if (own) assert.ok(x.svc, x.n);
}
await db.exec("set role anon");
for (const t of ["chats", "members", "messages", "files", "reactions", "votes", "stars", "later", "presence"]) {
  await fails(db.query(`select * from private.inbox_${t}`), "permission denied");
}
assert.equal((await db.query("select id from public.inbox_ping")).rows.length, 2);
await fails(db.query("update public.inbox_ping set at = now()"), "permission denied");
await db.exec("reset role");
console.log("inbox: ok");
