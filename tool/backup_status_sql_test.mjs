import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Whether the nightly copy was made, and telling the admins when it wasn't.
// What it uses is a stand-in here.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create schema private;
create table private.app_users(id bigint primary key, role text, active boolean default true);
create table private.notification_kinds(kind text primary key, label text, hint text,
  pops_up boolean, page text, sort int);
create table told(user_id bigint, kind text, title text, body text, dedupe text unique);
create function private.notify_open(p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null)
returns void language sql as
  $$insert into public.told values (p_user, p_kind, p_title, p_body, p_dedupe)
    on conflict do nothing$$;
create function private.token_role(p_token text) returns text language sql as
  $$select role from private.app_users where id = p_token::bigint$$;
insert into private.app_users values (1, 'admin', true), (2, 'team', true), (3, 'admin', false);
`);
const run = readFileSync("supabase/migrations/20270202100000_backup_status.sql", "utf8");
await db.exec(run);
await db.exec(run); // Twice does no harm.

const status = async (who = "1") =>
  (await db.query("select public.backup_status($1) s", [who])).rows[0].s;
const check = async () => (await db.query("select private.backup_check() n")).rows[0].n;
const told = async () => (await db.query("select * from told order by user_id")).rows;

// Before the first one there is nothing to warn about.
assert.deepEqual(await status(), { last_good: null, late: false, runs: [] });
assert.equal(await check(), 0);

// A good night.
await db.exec("select private.backup_done(true, 150, 20027, 3500000)");
let s = await status();
assert.equal(s.last_good.records, 20027);
assert.equal(s.late, false);
assert.equal(await check(), 0);

// Then a night that failed: told once to each admin who is active.
await db.exec("update private.backup_runs set at = now() - interval '30 hours'");
await db.exec("select private.backup_done(false)");
s = await status();
assert.equal(s.late, true);
assert.deepEqual(s.runs.map((r) => r.ok), [false, true]);
assert.equal(await check(), 1);
await check();
assert.equal((await told()).length, 1);
assert.equal((await told())[0].user_id, 1);
assert.match((await told())[0].body, /^The last good one is from \d+ \w+, \d\d:\d\d\./);

// Only admins ask, and nobody writes from the app.
await assert.rejects(status("2"), /not_allowed/);
await db.exec("set role anon");
await assert.rejects(db.exec("select private.backup_done(true)"), /permission denied/);
await db.exec("reset role");
console.log("backup status sql: ok");
