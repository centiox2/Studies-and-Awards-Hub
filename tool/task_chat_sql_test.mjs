import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// A task's conversation on its own: files and voice messages, answers,
// editing, deleting, forwarding, who has read what, typing, link previews,
// and what versions of the app from before still get. The accounts, the page
// check and who sees a task are stand-ins. The migration runs twice.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create table private.app_users(
  id bigint primary key, full_name text, username text, active boolean default true,
  role text default 'team', report_access text default 'employee',
  department_id bigint, pages text[], notify_off text[] not null default '{}');
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from private.app_users where id = substr(coalesce(p_token, 'x'), 2)::bigint and active;
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
create function private.require_page(p_token text, p_page text) returns void language plpgsql as $$
begin
  if exists (select 1 from private.app_users where id = private.token_user(p_token)
              and pages is not null and not (p_page = any(pages))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;
create table public.departments(id bigint primary key, name text);
create table public.activity_reports(id bigint primary key, user_id bigint, assigned_by bigint,
  reviewed_by bigint, reviewer_id bigint, more_reviewers bigint[], description text);
create table public.activity_collaborators(report_id bigint, user_id bigint);
create table public.report_comments (
  id bigint generated always as identity primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint references private.app_users(id) on delete set null,
  kind text not null default 'comment',
  body text not null constraint report_comments_body_check check (length(trim(body)) > 0 and length(body) <= 1000),
  created_at timestamptz not null default now());
create table public.report_files (
  id bigint generated always as identity primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint not null, name text not null, mime text not null, size int not null,
  data bytea, created_at timestamptz not null default now(), drive_id text, linked boolean not null default false);
create table private.sees(user_id bigint, report_id bigint);
create function private.can_see_task(p_user bigint, r public.activity_reports) returns boolean language sql stable as $$
  select coalesce(r.user_id = p_user or r.assigned_by is not distinct from p_user or exists (
    select 1 from private.sees where user_id = p_user and report_id = r.id), false);
$$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint, kind text, report_id bigint, actor_id bigint, body text);
create function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint,
  p_body text default '', p_dedupe text default null) returns void language sql as $$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body)
  select p_user, p_kind, p_report, p_actor, left(coalesce(p_body, ''), 300)
  where p_user is not null and p_user is distinct from p_actor;
$$;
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
create function private.report_file_json(f public.report_files) returns jsonb language sql stable as $$
  select jsonb_build_object('id', f.id, 'report_id', f.report_id, 'user_id', f.user_id, 'name', f.name,
    'mime', f.mime, 'size', f.size, 'created_at', f.created_at, 'drive', f.drive_id is not null);
$$;
create function public.report_files(p_token text, p_report bigint) returns jsonb language plpgsql security definer as $$
begin
  return coalesce((select jsonb_agg(private.report_file_json(f) order by f.id)
                     from public.report_files f where f.report_id = p_report), '[]'::jsonb);
end $$;
create function private.report_json(r public.activity_reports) returns jsonb language sql stable as $$
  select jsonb_build_object(
    'comment_count', (select count(*) from public.report_comments c
                      where c.report_id = r.id and c.kind = 'comment'),
    'file_count', (select count(*) from public.report_files f
                   where f.report_id = r.id));
$$;
create function public.report_comments(p_token text, p_report bigint)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'body', c.body, 'kind', c.kind, 'created_at', c.created_at,
      'user_id', c.user_id,
      'user_name', (select full_name from private.app_users where id = c.user_id)) order by c.id)
    from public.report_comments c where c.report_id = p_report), '[]'::jsonb);
end $$;
create function public.report_comment_delete(p_token text, p_comment bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  delete from public.report_comments c
  where c.id = p_comment and c.kind = 'comment'
    and (c.user_id = me or (select role from private.app_users where id = me) = 'admin');
end $$;
insert into private.app_users(id, full_name, username, role) values
  (1, 'Jem Ellis', 'jem', 'team'), (2, 'Tori Devon', 'tori', 'team'), (3, 'Ada Admin', 'ada', 'admin'),
  (4, 'Devon Hill', 'devon', 'team'), (5, 'Sam Out', 'sam', 'team'), (6, 'Ned Nopage', 'ned', 'team');
update private.app_users set pages = '{todo}' where id = 6;
insert into public.activity_reports values (10, 1, 2, null, 4, '{}', 'Call the embassy'),
  (11, 1, null, null, null, null, 'Second'), (12, 5, null, null, null, null, 'Not theirs');
insert into private.sees values (3, 10), (4, 10), (3, 11), (3, 12), (6, 10);
`);
const sql = (name) => readFileSync(`supabase/migrations/${name}.sql`, "utf8");
for (const m of ["20270107090000_task_templates_comments", "20270122090000_task_conversation",
  "20270122090000_task_conversation"]) await db.exec(sql(m));
// The one that reads a file, as it is live, then its line breaks taken out.
const drive = sql("20261231130000_google_drive");
const from = drive.indexOf("create or replace function public.report_file_get(");
await db.exec(drive.slice(from, drive.indexOf("end $$;", from) + 7));
await db.exec(sql("20270125090000_files_without_line_breaks"));

const scalar = async (q, args = []) => Object.values((await db.query(q, args)).rows[0] ?? { x: null })[0];
const call = (fn, ...args) => scalar(`select public.${fn}(${args.map((_, i) => `$${i + 1}`).join(", ")})`, args);
const fails = (work, code) => assert.rejects(work, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const told = async () => {
  const rows = (await db.query("select user_id::int u, kind k, body b from public.report_notifications order by user_id, kind")).rows;
  await db.exec("delete from public.report_notifications");
  return rows.map((r) => `${r.u} ${r.k}: ${r.b}`);
};
const send = (who, body, o = {}) => call("task_chat_send", who, o.task ?? 10, body, o.reply ?? null, o.files ?? null, o.key ?? null);
const last = (chat) => chat.messages.at(-1);
const b64 = (s) => Buffer.from(s).toString("base64");

// ---- Words
let chat = await send("t1", "  Morning @tori, see https://example.com/deadlines. Thanks ");
const first = last(chat);
assert.equal(first.body, "Morning @tori, see https://example.com/deadlines. Thanks");
assert.deepEqual([first.deleted, first.forwarded, first.files, first.link, first.parent_id], [false, false, [], null, null]);
// Tori gave it, so it's a comment, not a mention too.
assert.deepEqual(await told(), ["2 comment: Morning @tori, see https://example.com/deadlines. Thanks"]);
await fails(send("t1", "   "), "description_required");
await fails(send("t1", "x".repeat(1001)), "comment_too_long");
await fails(send("t5", "Hi"), "not_allowed");
await fails(send("t6", "Hi"), "not_allowed");
await fails(send("t1", "Hi", { task: 99 }), "unknown_report");
// Sent twice (the connection went before the answer): there once.
await send("t1", "Once", { key: "abc" });
chat = await send("t1", "Once", { key: "abc" });
assert.equal(chat.messages.filter((m) => m.body === "Once").length, 1);
assert.equal((await told()).length, 1);
await send("t2", "Mine", { key: "abc" });
await told();

// ---- Photos, files and voice messages
const photo = await call("task_chat_file", "t2", 10, "form.jpg", "image/jpeg", b64("photo"), null, null);
const voice = await call("task_chat_file", "t2", 10, "voice.m4a", "audio/mp4", b64("sound"), 18400, [0, 50, 100, 900]);
assert.deepEqual([voice.voice_ms, voice.wave], [18400, [0, 50, 100, 100]]);
// Long enough that base64 is written over several lines.
const long = "sound ".repeat(400);
const spoken = await call("task_chat_file", "t2", 10, "voice.m4a", "audio/mp4", b64(long), 3286, [10]);
assert.equal((await call("report_file_get", "t2", spoken.id)).data, b64(long));
await db.query("delete from public.report_files where id = $1", [spoken.id]);
await fails(call("task_chat_file", "t2", 10, "bad.exe", "", b64("x"), null, null), "blocked_file_type");
await fails(call("task_chat_file", "t2", 10, "a.pdf", "", "%%%", null, null), "bad_file");
await fails(call("task_chat_file", "t2", 10, "a.m4a", "", b64("x"), 99999999, null), "bad_file");
await fails(call("task_chat_file", "t5", 10, "a.pdf", "", b64("x"), null, null), "not_allowed");
// Someone else's isn't theirs to send, nor for another task.
await fails(send("t1", "", { files: [photo.id] }), "unknown_file");
chat = await send("t2", "", { files: [photo.id, voice.id], reply: first.id });
const files = last(chat);
assert.deepEqual(files.files.map((f) => [f.name, f.voice_ms]), [["form.jpg", null], ["voice.m4a", 18400]]);
assert.equal(files.parent_id, first.id);
assert.deepEqual(await told(), ["1 comment: 📷 Photo, 🎤 Voice message (0:18)"]);
await fails(send("t2", "", { files: [photo.id] }), "unknown_file");
assert.deepEqual(await call("report_files", "t1", 10), [], "not among the task's own files");
await fails(call("report_file_delete", "t2", photo.id), "not_allowed");

// ---- An answer to an answer; what an older app gets
chat = await send("t1", "Got it", { reply: files.id });
const deep = last(chat);
assert.equal(deep.parent_id, files.id);
let old = await call("report_comments", "t1", 10);
assert.equal(old.find((c) => c.id === deep.id).parent_id, first.id, "one level deep");
assert.equal(old.find((c) => c.id === files.id).body, "📷 Photo, 🎤 Voice message (0:18)");
await fails(send("t1", "x", { reply: 9999 }), "unknown_comment");
const elsewhere = last(await send("t1", "Other task", { task: 11 }));
await fails(send("t1", "x", { reply: elsewhere.id }), "unknown_comment");
await told();

// ---- Editing
chat = await call("task_chat_edit", "t1", deep.id, "Got it, thank you @devon");
let m = chat.messages.find((x) => x.id === deep.id);
assert.equal(m.body, "Got it, thank you @devon");
assert.ok(m.edited_at);
assert.deepEqual(await told(), ["4 mention: Got it, thank you @devon"]);
await call("task_chat_edit", "t1", deep.id, "Got it, thanks @devon");
assert.deepEqual(await told(), [], "told once");
await fails(call("task_chat_edit", "t2", deep.id, "Mine"), "not_allowed");
await fails(call("task_chat_edit", "t3", deep.id, "Mine"), "not_allowed");
await fails(call("task_chat_edit", "t1", deep.id, " "), "description_required");

// ---- Reactions
chat = await call("task_chat_react", "t2", deep.id, "👍");
assert.deepEqual(chat.messages.find((x) => x.id === deep.id).reactions[0].user_ids, [2]);

// ---- Who has read what, and typing
let c1 = await call("task_chat", "t1", 10, null, null, null);
assert.deepEqual(c1.people.map((p) => p.name), ["Jem Ellis", "Tori Devon", "Devon Hill"]);
let c2 = await call("task_chat", "t2", 10, c1.stamp, 999999, true);
assert.equal(c2.messages, null, "the same: not sent again");
assert.equal(c2.upto, deep.id, "not past what there is");
c1 = await call("task_chat", "t1", 10, c1.stamp, null, null);
assert.equal(c1.people.find((p) => p.id === 2).upto, deep.id);
assert.deepEqual(c1.typing, [{ id: 2, name: "Tori Devon" }]);
assert.deepEqual((await call("task_chat", "t2", 10, null, null, null)).typing, [], "not one's own");
await call("task_chat", "t2", 10, null, first.id, false);
c1 = await call("task_chat", "t1", 10, null, null, null);
assert.deepEqual(c1.typing, []);
assert.equal(c1.people.find((p) => p.id === 2).upto, deep.id, "never back");
await fails(call("task_chat", "t5", 10, null, null, null), "not_allowed");

// ---- Forwarding
await fails(call("task_chat_forward", "t1", files.id, [12]), "not_allowed");
await fails(call("task_chat_forward", "t1", files.id, []), "bad_value");
assert.equal(await call("task_chat_forward", "t1", files.id, [11, 11]), 1);
m = last(await call("task_chat", "t1", 11, null, null, null));
assert.deepEqual([m.forwarded, m.user_id, m.files.map((f) => f.name)], [true, 1, ["form.jpg", "voice.m4a"]]);
assert.equal(await scalar("select convert_from(data, 'UTF8') from public.report_files where id = $1", [m.files[0].id]), "photo");
await fails(call("task_chat_edit", "t1", m.id, "Mine"), "not_allowed");

// ---- Deleting
await fails(call("task_chat_delete", "t1", files.id), "not_allowed");
chat = await call("task_chat_delete", "t2", files.id);
m = chat.messages.find((x) => x.id === files.id);
assert.deepEqual([m.deleted, m.deleted_by, m.body, m.files, m.parent_id], [true, 2, "", [], first.id]);
assert.ok(chat.messages.some((x) => x.id === deep.id), "answers stay");
await fails(call("task_chat_delete", "t2", files.id), "not_a_comment");
await fails(call("task_chat_react", "t1", files.id, "👍"), "not_a_comment");
await fails(call("task_chat_forward", "t1", files.id, [11]), "not_a_comment");
old = await call("report_comments", "t1", 10);
assert.ok(!old.some((c) => c.id === files.id));
await call("report_comment_delete", "t3", deep.id);
assert.equal((await call("task_chat", "t1", 10, null, null, null)).messages.find((x) => x.id === deep.id).deleted_by, 3, "an admin's, from an older app");
const counts = await scalar("select private.report_json(r) from public.activity_reports r where id = 11");
assert.deepEqual(counts, { comment_count: 2, file_count: 0 });

// ---- A link's page
assert.equal(await call("link_preview_ask", "t1", first.id), "https://example.com/deadlines");
assert.equal(await call("link_preview_ask", "t2", first.id), null, "asked already");
await fails(call("link_preview_ask", "t5", first.id), "not_allowed");
await call("link_preview_save", "https://example.com/deadlines", " Application deadlines ", "Dates", b64("png"), "image/png");
m = (await call("task_chat", "t1", 10, null, null, null)).messages[0];
assert.deepEqual(m.link, { url: "https://example.com/deadlines", title: "Application deadlines", about: "Dates", image: true });
assert.equal(await call("task_chat_picture", "t2", first.id), b64("png"));
await fails(call("task_chat_picture", "t5", first.id), "not_allowed");
for (const [text, link] of [["(see http://a.example/x?y=1)", "http://a.example/x?y=1"], ["none here", null], ["https://a.example/b!", "https://a.example/b"]]) {
  assert.equal(await scalar("select private.first_link($1)", [text]), link);
}

// ---- Who may call what
const may = (role, fn) => scalar("select has_function_privilege($1, $2, 'execute')", [role, fn]);
assert.equal(await may("anon", "public.task_chat(text,bigint,text,bigint,boolean)"), true);
for (const fn of ["public.link_preview_ask(text,bigint)", "public.link_preview_save(text,text,text,text,text)",
  "private.chat_remove(bigint,bigint)", "private.chat_messages(bigint)"]) assert.equal(await may("anon", fn), false, fn);
assert.equal(await may("service_role", "public.link_preview_ask(text,bigint)"), true);
console.log("task chat: all checks passed");
