import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// A sign-in on a device that is new for someone, and the admins' look at
// the accounts. What they use is a stand-in here.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon;
create role authenticated;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema private;
create table private.app_users(id bigint primary key, full_name text,
  role text default 'team', active boolean default true, must_change boolean default false,
  locked_until timestamptz, last_sign_in timestamptz);
create table private.admin_tokens(token_hash text primary key, user_id bigint,
  device text, last_seen timestamptz, expires_at timestamptz default now() + interval '1 day');
create table private.sign_in_log(id bigint generated always as identity primary key,
  user_id bigint, at timestamptz not null default now(), ok boolean not null, device text);
create table private.notification_kinds(kind text primary key, label text, hint text,
  pops_up boolean, page text, sort int);
create table told(user_id bigint, kind text, body text, link text, dedupe text unique);
create function private.notify_open(p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null)
returns void language sql as
  $$insert into public.told values (p_user, p_kind, p_body, p_link, p_dedupe)
    on conflict do nothing$$;
create function private.token_user_any(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select user_id into v from private.admin_tokens
   where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  if v is null then raise exception 'not_signed_in'; end if;
  return v;
end $$;
create function private.token_role(p_token text) returns text language sql as
  $$select role from private.app_users where id = private.token_user_any(p_token)$$;
insert into private.app_users(id, full_name, role, last_sign_in) values
  (1, 'Amina', 'admin', now()), (2, 'Ellis', 'team', now());
`);
const run = readFileSync("supabase/migrations/20270127090000_security_overview.sql", "utf8");
await db.exec(run);
await db.exec(run); // Twice does no harm.

const signIn = async (user, token) => {
  await db.query("insert into private.sign_in_log(user_id, ok) values ($1, true)", [user]);
  await db.query(
    "insert into private.admin_tokens(token_hash, user_id) values (encode(extensions.digest($1, 'sha256'), 'hex'), $2)",
    [token, user]);
};
const touch = (token, device) =>
  db.query("select public.user_session_touch($1, $2)", [token, device]);
const told = async () => (await db.query("select * from told order by dedupe")).rows;
const look = async (token) =>
  (await db.query("select public.admin_security($1) j", [token])).rows[0].j;

// Their first device ever: nothing to compare it with.
await signIn(2, "a");
await touch("a", "Windows PC · DESK");
assert.equal((await told()).length, 0);
// The same device again, by another sign-in.
await signIn(2, "b");
await touch("b", "Windows PC · DESK");
assert.equal((await told()).length, 0);
// A new one: told once, however often it says so.
await signIn(2, "c");
await touch("c", "Android phone");
await touch("c", "Android phone");
let rows = await told();
assert.equal(rows.length, 1);
assert.equal(rows[0].user_id, 2);
assert.equal(rows[0].kind, "new_device");
assert.match(rows[0].body, /^Android phone\./);
// Someone else's device is not theirs.
await signIn(1, "admin");
await touch("admin", "Android phone");
assert.equal((await told()).length, 1);
// An app that doesn't say which device it is on.
await signIn(2, "d");
await touch("d", " ");
assert.equal((await told()).length, 1);
// Already signed in for long, and its name changes: no sign-in, no word.
await db.exec("update private.sign_in_log set at = now() - interval '1 day'");
await touch("a", "Windows PC · RENAMED");
assert.equal((await told()).length, 1);

// The overview: admins only.
await assert.rejects(look("a"), /not_allowed/);
await assert.rejects(look("nobody"), /not_signed_in/);
await db.exec(`
insert into private.app_users(id, full_name, must_change) values (3, 'Tori', true);
insert into private.app_users(id, full_name, last_sign_in) values
  (4, 'Jem', now() - interval '90 days');
insert into private.app_users(id, full_name, active) values (5, 'Devon', false);
update private.app_users set locked_until = now() + interval '5 minutes' where id = 2;
insert into private.sign_in_log(user_id, ok) values (2, false), (2, false), (4, false);
insert into private.sign_in_log(user_id, ok, at) values (1, false, now() - interval '8 days');
`);
const j = await look("admin");
assert.deepEqual(j.failed.map((x) => [x.name, x.times]), [["Ellis", 2], ["Jem", 1]]);
assert.deepEqual(j.locked.map((x) => x.name), ["Ellis"]);
assert.deepEqual(j.devices.map((x) => [x.name, x.device]), [["Ellis", "Android phone"]]);
assert.deepEqual(j.temporary.map((x) => x.name), ["Tori"]);
assert.deepEqual(j.unused.map((x) => x.name), ["Jem"]);
assert.equal(j.admins, 1);
assert.equal(j.signed_in, 5);
console.log("security overview: ok");
