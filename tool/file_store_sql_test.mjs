import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { createDecipheriv, createHash, randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Files outside the database (20270208090000_file_store.sql): the links it
// signs, that the database lets go of a file only when its copy came back
// whole, that who may open one is as before, forwarding, what counts as
// room, and that only what no one has is deleted, 30 days later. The file
// functions are the real ones; accounts, chats and tasks are stand-ins.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions; create extension pgcrypto with schema extensions;
create schema cron;
create table cron.job(jobname text, jobid bigint generated always as identity);
create function cron.schedule(p_name text, text, text) returns bigint language sql as
  $$insert into cron.job(jobname) values (p_name) returning jobid$$;
create function cron.unschedule(p bigint) returns boolean language sql as $$delete from cron.job where jobid = p returning true$$;
create schema vault;
create table vault.secrets(id uuid default gen_random_uuid(), name text, decrypted_secret text);
create view vault.decrypted_secrets as select * from vault.secrets;
create function vault.create_secret(text, text, text default null) returns void language sql as
  $$insert into vault.secrets(decrypted_secret, name) values ($1, $2)$$;
select vault.create_secret('a long made-up key', 'inbox_key');
create schema net;
create table net.sent(url text, headers jsonb);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int)
  returns bigint language sql as $$insert into net.sent values (url, headers); select 1::bigint$$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create table private.app_users(id bigint primary key, role text, active boolean default true);
insert into private.app_users values (1, 'admin'), (2, 'team'), (3, 'team');
create function private.token_user(p_token text) returns bigint language sql stable as $$select substr(p_token, 2)::bigint$$;
create function private.token_role(p_token text) returns text language sql stable as
  $$select role from private.app_users where id = private.token_user(p_token)$$;
create function private.template_is_admin(p bigint) returns boolean language sql stable as $$select p = 1$$;
create function private.template_is_head(p bigint) returns boolean language sql stable as $$select false$$;
create function private.require_page(text, text) returns void language sql as $$select$$;
create table public.activity_reports(id bigint primary key, user_id bigint);
create function private.can_see_task(me bigint, r public.activity_reports) returns boolean language sql stable as
  $$select me = 1 or me = r.user_id$$;
create table public.report_files(id bigint generated always as identity primary key, report_id bigint, user_id bigint, name text,
  mime text, size int, data bytea, drive_id text, created_at timestamptz default now());
create table private.inbox_files(id bigint generated always as identity primary key, chat_id bigint, user_id bigint, message_id bigint,
  later_id bigint, name bytea, mime text, size int, data bytea, voice_ms int, wave smallint[], created_at timestamptz default now());
create table private.inbox_chats(id bigint primary key, rev int default 0);
create table private.inbox_members(chat_id bigint, user_id bigint, after_id bigint default 0);
insert into private.inbox_members values (1, 1), (1, 2);
create function private.inbox_ring() returns void language sql as $$select$$;
insert into public.activity_reports values (1, 2), (2, 3);
`);
const read = (f) => readFileSync(`supabase/migrations/${f}.sql`, "utf8").replaceAll("\r", "");
// One function (or a few) out of a migration.
const part = (f, name) => {
  const all = read(f), at = all.indexOf(`create or replace function ${name}(`);
  assert.ok(at >= 0, name);
  return all.slice(at, all.indexOf("$$;", all.indexOf("as $$", at)) + 3);
};
const fixes = "20261226090000_daily_reports_fixes", inbox = "20270126090000_inbox", more = "20270203090000_inbox_more";
await db.exec(part(fixes, "private.patch_function"));
await db.exec(`create or replace function private.report_file_json(f public.report_files) returns jsonb language sql stable as
  $$select jsonb_build_object('id', f.id, 'name', f.name, 'size', f.size)$$`);
await db.exec(part("20261231130000_google_drive", "public.report_file_get"));
await db.exec(read("20270125090000_files_without_line_breaks").split("select private.patch_function('public.task_chat")[0]);
for (const f of ["private.inbox_key", "private.inbox_seal", "private.inbox_open", "private.inbox_seal_bytes", "private.inbox_open_bytes",
  "public.inbox_file_get"]) await db.exec(part(inbox, f).replace("private.inbox_file_json(f, k)", "jsonb_build_object('id', f.id)"));
await db.exec("select private.patch_function('public.inbox_file_get(text,bigint)', array[array['if f.id is null then', 'if f.id is null or f.data is null then']])");
for (const f of ["public.inbox_storage", "public.inbox_storage_clear"]) await db.exec(part(more, f));
// (Only what the room patch looks for; the real two run in inbox_sql_test.)
await db.exec(`
create function public.inbox_file(text, bigint, text, text, text, int, int[]) returns bigint language sql as
  $$select coalesce(sum(size), 0) from private.inbox_files where data is not null$$;
create function public.inbox_forward(text, text, bigint, bigint[], bigint[]) returns bigint language sql as
  $$select coalesce(sum(size), 0) from private.inbox_files where data is not null$$;`);
await db.exec(read("20270113090300_file_types").split("revoke all")[0]);
await db.exec(read("20270206090000_message_templates"));
await db.exec(read("20270207090000_tools"));
const sql = read("20270208090000_file_store");
await db.exec(sql);
await db.exec(sql);

const scalar = async (q, p) => Object.values((await db.query(q, p)).rows[0])[0];
const fails = (p, why) => assert.rejects(p, (e) => e.message.includes(why) || assert.fail(`${e.message} ≠ ${why}`));
const call = (name, ...args) => scalar(`select public.${name}(${args.map((_, i) => `$${i + 1}`).join(", ")})`, args);
const sum = (b) => createHash("sha256").update(b).digest("hex");
const jobs = (await db.query("select jobname from cron.job order by 1")).rows.map((r) => r.jobname);
assert.deepEqual(jobs, ["file-store", "file-store-sweep"], "once each, though it ran twice");

// ---- The links: Amazon's own example.
assert.equal(await scalar(`select private.s3_link('GET', 'examplebucket.s3.amazonaws.com', '/test.txt', 'us-east-1',
  'AKIAIOSFODNN7EXAMPLE', 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY', '2013-05-24T00:00:00Z', 86400)`),
  "https://examplebucket.s3.amazonaws.com/test.txt?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404");
assert.equal(await scalar("select private.uri_text('a/b ü~')"), "a%2Fb%20%C3%BC~");

// ---- Some files.
const photo = randomBytes(5000), voice = randomBytes(4000), form = randomBytes(3000), small = randomBytes(300);
const task = await scalar("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'a.jpg', 5000, $1) returning id", [photo]);
const tiny = await scalar("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'b.txt', 300, $1) returning id", [small]);
const put = (data, message) => scalar(`insert into private.inbox_files(chat_id, user_id, message_id, mime, size, data)
  values (1, 1, $2, 'image/png', $3, private.inbox_seal_bytes($1, private.inbox_key())) returning id`, [data, message, data.length]);
const said = await put(voice, 7), draft = await put(voice, null);
await call("office_form_save", "t1", null, "Visa form", "", "", null, "v.pdf", "application/pdf", form.toString("base64"));
const formId = await scalar("select max(id) from private.office_forms");
const job = await scalar("select decrypted_secret from vault.secrets where name = 'file_store_job_token'");
assert.match(job, /^[0-9a-f]{64}$/);

// ---- Not set up: all as before.
await fails(call("file_store_next", "0".repeat(64)), "not_allowed");
await fails(call("file_store_next", null), "not_allowed");
assert.equal(await call("file_store_next", job), null);
await db.exec("select private.file_store_wake()");
assert.equal(await scalar("select count(*)::int from net.sent"), 0);
await db.exec("update private.file_store_config set on_now = true");
assert.equal(await call("file_store_next", job), null, "no place yet");
for (const host of ["https://b.example.com", "b.example.com/x", "u@b.example.com", "b.example.com?a"]) {
  await fails(db.query("insert into private.file_places values ('bad', $1, 'eu', 'bucket')", [host]), "check");
}
await db.exec(`insert into private.file_places values ('backblaze', 's3.eu-central-003.backblazeb2.com', 'eu-central-003', 'made-up-bucket'); update private.file_store_config set place = 'backblaze'`);
await fails(call("file_store_next", job), "files_away");
assert.equal(await scalar("select count(*)::int from private.stored_files"), 0);
await db.exec(`select vault.create_secret('keyid', 'files_backblaze_key_id'); select vault.create_secret('secret', 'files_backblaze_key');
select private.file_store_wake()`);
assert.equal(await scalar("select count(*)::int from net.sent"), 0, "no address yet");
await db.exec("select vault.create_secret('https://x.supabase.co/functions/v1/file-store', 'file_store_url'); select private.file_store_wake()");
assert.deepEqual((await db.query("select * from net.sent")).rows.map((r) => [r.url, r.headers["x-file-job-token"] === job]),
  [["https://x.supabase.co/functions/v1/file-store", true]]);

// ---- One goes out.
let next = await call("file_store_next", job);
assert.match(next.put, new RegExp(`^https://s3\\.eu-central-003\\.backblazeb2\\.com/made-up-bucket/files/${next.id}\\?.*eu-central-003%2Fs3`));
assert.notEqual(next.put, next.get);
let body = Buffer.from(next.body, "base64");
assert.ok(!body.includes(photo.subarray(0, 16)), "locked");
assert.equal(await call("file_store_done", job, next.id, sum(Buffer.from("spoiled"))), false);
assert.equal((await call("report_file_get", "t2", task)).data, photo.toString("base64"), "still here");
const second = await call("file_store_next", job);
assert.notEqual(second.id, next.id, "the same one isn't picked twice");
await fails(call("file_store_done", "1".repeat(64), next.id, sum(body)), "not_allowed");
assert.equal(await call("file_store_done", job, next.id, sum(body)), true);
assert.equal(await call("file_store_done", job, next.id, sum(body)), false, "once");
assert.equal(await scalar("select octet_length(data) from public.report_files where id = $1", [task]), 24);

const opened = (got, locked) => {
  const d = createDecipheriv("aes-256-cbc", Buffer.from(got.key, "hex"), Buffer.from(got.iv, "hex"));
  const out = Buffer.concat([d.update(locked), d.final()]);
  assert.equal(got.sum, sum(out));
  return out;
};
let got = await call("report_file_get", "t2", task, true);
assert.equal(got.data, undefined);
assert.equal(got.name, "a.jpg");
assert.match(got.link, new RegExp(`/files/${next.id}\\?.*X-Amz-Expires=900&`));
assert.ok(opened(got, body).equals(photo));
await fails(call("report_file_get", "t2", task), "update_required");
await fails(call("report_file_get", "t3", task, true), "not_allowed");
const mark = await scalar("select encode(token, 'hex') from private.stored_files where stored_at is not null");
assert.ok(!JSON.stringify(got).includes(mark), "the marker stays inside");
assert.equal((await call("report_file_get", "t2", tiny, true)).data, small.toString("base64"));

// ---- The others.
const out = { [next.id]: body };
const all = [second];
for (let n; (n = await call("file_store_next", job));) all.push(n);
assert.equal(all.length, 2, "the chat's and the form's; not the small one, nor what wasn't sent");
for (const n of all) {
  out[n.id] = Buffer.from(n.body, "base64");
  assert.equal(await call("file_store_done", job, n.id, sum(out[n.id])), true);
}
const idOf = (g) => /files\/([0-9a-f-]{36})\?/.exec(g.link)[1];
got = await call("inbox_file_get", "t2", said, true);
assert.ok(opened(got, out[idOf(got)]).equals(voice));
await fails(call("inbox_file_get", "t3", said, true), "unknown_file");
await fails(call("inbox_file_get", "t2", said), "update_required");
assert.equal((await call("inbox_file_get", "t1", draft)).data, voice.toString("base64"));
got = await call("office_form_get", "t3", formId, true);
assert.ok(opened(got, out[idOf(got)]).equals(form));
assert.equal(got.file_name, "v.pdf");

// ---- Room.
let room = await call("inbox_storage", "t1");
assert.deepEqual([room.used, room.files, room.away], [4000, 1, { on: true, problem: null, size: 12000, files: 3 }]);
assert.equal(await call("inbox_file", null, null, null, null, null, null, null), 4000);
await db.exec("update private.inbox_files set created_at = now() - interval '4 months'");
room = await call("inbox_storage_clear", "t1", 3);
assert.equal(room.used, 4000);
assert.ok((await call("inbox_file_get", "t2", said, true)).link, "clearing makes room; it doesn't touch these");

// ---- Someone sends a file that says it's a marker: it's just a file.
const fake = Buffer.concat([Buffer.from("SAHSTORE"), randomBytes(16)]);
const faked = await scalar("insert into public.report_files(report_id, user_id, name, size, data) values (2, 3, 'x', 24, $1) returning id", [fake]);
assert.equal((await call("report_file_get", "t3", faked, true)).data, fake.toString("base64"));

// ---- Replaced while it was on its way.
const later = randomBytes(6000);
await call("office_form_save", "t1", formId, "Visa form", "", "", null, "v2.pdf", "application/pdf", later.toString("base64"));
next = await call("file_store_next", job);
await db.query("update private.office_form_files set data = $1 where form_id = $2", [form, formId]);
assert.equal(await call("file_store_done", job, next.id, sum(Buffer.from(next.body, "base64"))), false);
assert.equal((await call("office_form_get", "t2", formId, true)).data, form.toString("base64"));
await call("office_form_delete", "t1", formId);

// ---- Trouble: it waits longer each time, and others go first.
const stuck = await scalar("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'c.jpg', 5000, $1) returning id", [photo]);
next = await call("file_store_next", job);
assert.equal(await call("file_store_next", job), null);
await db.exec("update private.stored_files set tried_at = now() - interval '11 minutes' where from_id is not null");
const again = await call("file_store_next", job);
assert.equal(again.id, next.id, "over the same one, not beside it");
assert.notEqual(again.body, next.body);
await db.exec("update private.stored_files set tried_at = now() - interval '11 minutes' where from_id is not null");
assert.equal(await call("file_store_next", job), null);
await call("file_store_report", job, "refused");
assert.equal((await call("inbox_storage", "t1")).away.problem, "refused");
await call("file_store_report", job, null);
assert.equal((await call("inbox_storage", "t1")).away.problem, null);
await db.query("delete from public.report_files where id = $1", [stuck]);
await db.exec("update private.stored_files set tried_at = now() - interval '2 hours' where from_id is not null; select private.file_store_sweep()");

// ---- Forwarded: two have it, and it goes only when neither does.
const copy = await scalar(`insert into public.report_files(report_id, user_id, name, size, data)
  select 2, 3, 'v', size, private.inbox_open_bytes(data, private.inbox_key()) from private.inbox_files where id = $1 returning id`, [said]);
got = await call("report_file_get", "t3", copy, true);
assert.ok(opened(got, out[idOf(got)]).equals(voice));
let gone = await call("file_store_gone", job);
// The form's two unfinished or replaced copies and the task's: all without an owner now.
const kept = [idOf(got), idOf(await call("report_file_get", "t2", task, true))];
assert.ok(gone.length >= 2 && gone.every((g) => !kept.includes(g.id) && g.delete.includes(g.id)));
await call("file_store_erased", job, gone.map((g) => g.id));
await db.query("delete from private.inbox_files where id = $1", [said]);
await db.exec("select private.file_store_sweep()");
const drop = (id) => scalar("select round(extract(epoch from drop_after - now()) / 86400)::int from private.stored_files where id = $1", [id]);
assert.equal(await drop(kept[0]), null);
await db.query("delete from public.report_files where id = $1", [copy]);
await db.exec("select private.file_store_sweep()");
assert.equal(await drop(kept[0]), 30);
await call("file_store_erased", job, kept);
assert.equal(await scalar("select count(*)::int from private.stored_files where id = any($1)", [kept]), 2, "not before its time");
// Someone still had it after all (a copy of the database put back).
await db.query(`insert into public.report_files(report_id, user_id, name, size, data)
  select 2, 3, 'v', size, private.file_marker(token) from private.stored_files where id = $1`, [kept[0]]);
await db.exec("update private.stored_files set drop_after = now() - interval '1 day' where drop_after is not null");
gone = await call("file_store_gone", job);
assert.ok(!gone.some((g) => kept.includes(g.id)), "looked at again right before");
await db.exec("delete from public.report_files where name = 'v'; select private.file_store_sweep()");
await db.exec("update private.stored_files set drop_after = now() - interval '1 day' where drop_after is not null");
gone = await call("file_store_gone", job);
assert.ok(gone.some((g) => g.id === kept[0]) && !gone.some((g) => g.id === kept[1]));
await call("file_store_erased", job, gone.map((g) => g.id));
assert.ok((await call("report_file_get", "t2", task, true)).link);

// ---- Moving to another place: a server of one's own.
await db.exec(`insert into private.file_places values ('office', 'files.example.com:9000', 'us-east-1', 'hub');
update private.file_store_config set place = 'office'`);
await fails(call("file_store_next", job), "files_away");
await db.exec(`select vault.create_secret('own', 'files_office_key_id'); select vault.create_secret('own secret', 'files_office_key');
delete from net.sent; select private.file_store_wake()`);
assert.equal(await scalar("select count(*)::int from net.sent"), 1);
const from = await call("report_file_get", "t2", task, true);
let move = await call("file_store_next", job);
assert.equal(move.body, undefined);
assert.match(move.from, /^https:\/\/s3\.eu-central-003\.backblazeb2\.com\/made-up-bucket\/files\//);
assert.match(move.put, /^https:\/\/files\.example\.com:9000\/hub\/files\/.*%2Fus-east-1%2Fs3/);
assert.equal(await call("file_store_next", job), null, "not twice");
assert.equal(await call("file_store_done", job, move.id, sum(Buffer.from("spoiled"))), false);
assert.match((await call("report_file_get", "t2", task, true)).link, /backblazeb2/, "opens from where it is");
await db.exec("update private.stored_files set tried_at = now() - interval '11 minutes'");
move = await call("file_store_next", job);
assert.equal(await call("file_store_done", job, move.id, sum(out[move.id])), true);
got = await call("report_file_get", "t2", task, true);
assert.match(got.link, /files\.example\.com:9000/);
assert.deepEqual([got.key, got.iv, got.sum], [from.key, from.iv, from.sum]);
assert.ok(opened(got, out[idOf(got)]).equals(photo));
assert.equal(await call("file_store_next", job), null, "all moved");

// ---- Turned off: nothing more goes, and what's out still opens.
await db.exec("update private.file_store_config set on_now = false");
await db.query("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'd', 5000, $1)", [photo]);
assert.equal(await call("file_store_next", job), null);
assert.ok((await call("report_file_get", "t2", task, true)).link);
await db.exec("delete from vault.secrets where name = 'files_office_key'");
await fails(call("report_file_get", "t2", task, true), "files_away");

// ---- Who may call what.
const open = (await db.query(`select n.nspname || '.' || p.proname as f, has_function_privilege('anon', p.oid, 'execute') as anon,
    has_function_privilege('service_role', p.oid, 'execute') as service
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.proname ~ '^(file_|files_|s3_|uri_)' or p.proname in ('report_file_get', 'inbox_file_get', 'office_form_get')`)).rows;
for (const x of open) {
  assert.equal(x.anon, x.f.endsWith("_get"), x.f);
  if (x.f.startsWith("public.file_store")) assert.equal(x.service, true, x.f);
}
assert.equal(open.filter((x) => x.f.endsWith("_get")).length, 3, "one of each");
for (const t of ["file_places", "stored_files", "file_store_config"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', 'private.${t}', 'select')`), false);
  assert.equal(await scalar("select relrowsecurity from pg_class where oid = $1::regclass", [`private.${t}`]), true);
}

// ---- With a real storage (S3_TRY=host:port, on GitHub): files go in, move
// to another bucket, open, and are deleted, with the function's own code.
if (process.env.S3_TRY) {
  const { run } = await import("../supabase/functions/file-store/run.ts");
  // The links are https; the try-out server isn't.
  const plain = (link, init) => fetch(link.replace("https://", "http://"), init);
  const rpc = (name, p = {}) => call(name, job, ...Object.values(p));
  const go = async () => {
    const r = await run(rpc, plain);
    assert.equal(r.problem, null, JSON.stringify(r));
    return r;
  };
  await db.exec("delete from public.report_files; delete from private.inbox_files; delete from private.stored_files; update private.file_store_config set place = null; delete from private.file_places");
  for (const bucket of ["first", "second"]) {
    await db.query("insert into private.file_places values ($1, $2, 'us-east-1', $3)", [bucket, process.env.S3_TRY, `${bucket}-bucket`]);
    await db.query("select vault.create_secret('made-up-key', $1), vault.create_secret('made-up-key', $2)", [`files_${bucket}_key_id`, `files_${bucket}_key`]);
  }
  await db.exec("update private.file_store_config set place = 'first', on_now = true");
  const id = await scalar("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'a.jpg', 5000, $1) returning id", [photo]);
  const fetched = async (g) => Buffer.from(await (await plain(g.link)).arrayBuffer());
  assert.equal((await go()).stored, 1);
  const first = await call("report_file_get", "t2", id, true);
  assert.ok(opened(first, await fetched(first)).equals(photo));
  await db.exec("update private.file_store_config set place = 'second'");
  assert.equal((await go()).stored, 1);
  const second = await call("report_file_get", "t2", id, true);
  assert.match(second.link, /second-bucket/);
  assert.ok(opened(second, await fetched(second)).equals(photo));
  // Changed, or without its signature: refused.
  assert.equal((await plain(second.link.replace("second-bucket", "first-bucket"))).status, 403);
  assert.equal((await plain(second.link.split("?")[0])).status, 403);
  await db.exec("delete from public.report_files; select private.file_store_sweep(); update private.stored_files set drop_after = now() - interval '1 day'");
  assert.equal((await go()).deleted, 1);
  assert.equal((await plain(second.link)).status, 404);
  await db.exec("update vault.secrets set decrypted_secret = 'wrong wrong' where name = 'files_second_key'");
  await db.query("insert into public.report_files(report_id, user_id, name, size, data) values (1, 2, 'a.jpg', 5000, $1)", [photo]);
  assert.equal((await run(rpc, plain)).problem, "refused");
  console.log("file store with a real storage: ok");
}
console.log("file store: ok");
