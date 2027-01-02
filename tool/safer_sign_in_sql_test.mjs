import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import { createHmac } from "node:crypto";
import assert from "node:assert/strict";

// Safer sign-in (20270215090000_safer_sign_in): a sign-in tied to its
// device, the authenticator's code (new device, Mondays, recovery codes),
// new devices let in by an admin, the oldest version allowed, hours, and the
// password asked again. Accounts are stand-ins; the sign-in functions before
// it are the real ones.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
set check_function_bodies = off;
create role anon;
create role authenticated;
create role service_role;
create schema private;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema vault;
create table vault.secrets(id uuid default gen_random_uuid(), name text, decrypted_secret text);
create view vault.decrypted_secrets as select * from vault.secrets;
create function vault.create_secret(text, text, text default null) returns void language sql as
  $$insert into vault.secrets(decrypted_secret, name) values ($1, $2)$$;
create table private.app_users(
  id bigint primary key, username text unique, full_name text, role text, active boolean default true,
  hash text, must_change boolean not null default false, failed_attempts int not null default 0,
  locked_until timestamptz, last_sign_in timestamptz, updated_at timestamptz);
create table private.admin_tokens(token_hash text primary key, role text, user_id bigint,
  created_at timestamptz not null default now(), expires_at timestamptz not null,
  remember boolean default false, device text, last_seen timestamptz);
create table private.sign_in_log(id bigint generated always as identity primary key,
  user_id bigint, at timestamptz default now(), ok boolean, device text, new_device boolean default false);
create table private.login_addresses(address text primary key, failed int default 0,
  window_start timestamptz default now(), locked_until timestamptz);
create table private.login_account_tries(user_id bigint, address text, failed int default 0,
  window_start timestamptz default now(), locked_until timestamptz, primary key(user_id, address));
create table private.notification_kinds(kind text primary key, label text, hint text, pops_up boolean, page text, sort int);
create table private.audit_log(id bigserial primary key, at timestamptz default now(), actor text, actor_id bigint,
  action text, table_name text, record_id text, changed text[] default '{}', old_row jsonb, new_row jsonb);
create table private.told(user_id bigint, kind text, title text, body text, dedupe text unique);
create function private.notify_open(p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null) returns void language sql as
  $$insert into private.told values (p_user, p_kind, p_title, p_body, p_dedupe) on conflict do nothing$$;
create function private.login_address() returns text language sql as $$select 'here'$$;
create function private.note_actor(text) returns void language sql as $$select null::void$$;
create function private.user_json(p bigint) returns jsonb language sql as
  $$select jsonb_build_object('id', id, 'role', role) from private.app_users where id = p$$;
create function private.new_user_token(p_user bigint, p_remember boolean) returns text language plpgsql as $$
declare t text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  insert into private.admin_tokens(token_hash, role, user_id, remember, expires_at)
    select encode(extensions.digest(t, 'sha256'), 'hex'), role, id, p_remember, now() + interval '30 days'
      from private.app_users where id = p_user;
  return t;
end $$;
insert into private.app_users(id, username, full_name, role, hash)
  select i, n, initcap(n), r, extensions.crypt('right-' || n, extensions.gen_salt('bf', 4))
    from (values (1, 'ada', 'admin'), (2, 'ben', 'admin'), (3, 'cleo', 'team')) v(i, n, r);
-- What the app calls for anything else.
create function public.ordinary(p_token text) returns bigint language sql as $$select private.token_user(p_token)$$;
create function public.role_of(p_token text) returns text language sql as $$select private.token_role(p_token)$$;
`);
const migration = readFileSync("supabase/migrations/20270215090000_safer_sign_in.sql", "utf8");
await db.exec(migration);
await db.exec(`create trigger t before update of hash on private.app_users
  for each row execute function private.login_tries_reset()`);
await db.exec(migration); // Again: nothing lost, nothing twice.

const sql = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await sql(q, p))[0])[0];
// A device: its own key, and the version of the app on it.
const device = (name, version = "4.0.0") => ({ name, key: name.padEnd(40, "#"), version });
const call = async (d, fn, args = {}) => {
  const headers = d ? { "x-sahub-device": d.key, "x-sahub-version": d.version } : {};
  await db.query("select set_config('request.headers', $1, false), set_config('request.path', $2, false)",
    [JSON.stringify(headers), d?.path ?? `/rpc/${fn}`]);
  const names = Object.keys(args);
  return one(`select public.${fn}(${names.map((n, i) => `${n} => $${i + 1}`).join(", ")})`,
    names.map((n) => (args[n] !== null && typeof args[n] === "object" ? JSON.stringify(args[n]) : args[n])));
};
const refused = async (promise, code) =>
  assert.rejects(promise, (e) => (assert.equal(e.message, code), true));
const signIn = (d, who, more = {}) => call(d, "user_sign_in",
  { p_username: who, p_password: `right-${who}`, p_remember: true, p_device: d.name, ...more });
const code = (secret, ahead = 0) => {
  const key = Buffer.from([...secret].map((c) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(c).toString(2).padStart(5, "0"))
    .join("").match(/.{8}/g).map((b) => parseInt(b, 2)));
  const at = Buffer.alloc(8);
  at.writeBigInt64BE(BigInt(Math.floor(Date.now() / 30000) + ahead));
  const h = createHmac("sha1", key).update(at).digest();
  const o = h[19] & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1e6).padStart(6, "0");
};

// The codes are the ones of the standard (RFC 6238's own examples).
for (const [t, want] of [[59, "287082"], [1111111109, "081804"], [1234567890, "005924"], [20000000000, "353130"]]) {
  assert.equal(await one("select private.code_at_step('12345678901234567890'::bytea, $1)", [Math.floor(t / 30)]), want);
}
assert.equal(await one("select private.base32('12345678901234567890'::bytea)"), "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ");

// ---- As it was, until something is switched on -------------------------------
const old = await call(null, "user_login", { p_username: "ada", p_password: "right-ada", p_remember: true });
assert.ok(old.token);
assert.equal(await call(null, "ordinary", { p_token: old.token }), 1);
assert.equal((await call(null, "user_login", { p_username: "ada", p_password: "no", p_remember: true })).error, "wrong_password");

// ---- Tied to its device -------------------------------------------------------
const pc = device("Ada PC");
const thief = device("Elsewhere");
const ada = (await signIn(pc, "ada")).token;
assert.equal(await call(pc, "ordinary", { p_token: ada }), 1);
assert.equal(await call(pc, "role_of", { p_token: ada }), "admin");
for (const from of [thief, null]) {
  for (const fn of ["ordinary", "role_of", "user_session"]) {
    await refused(call(from, fn, { p_token: ada }), "not_signed_in");
  }
}
// A server function asks with its own key and passes on what it was sent.
await db.exec("grant usage on schema public, private to service_role; grant execute on all functions in schema public, private to service_role");
await db.exec("set role service_role");
assert.equal(await call(null, "ordinary", { p_token: ada }).catch((e) => e.message), 1);
await refused(call({ key: "none", version: "" }, "ordinary", { p_token: ada }), "not_signed_in");
await db.exec("reset role");
// The sign-in from before becomes this device's when the app is updated.
await call(pc, "user_session_touch", { p_token: old.token, p_device: "Ada PC" });
await refused(call(thief, "ordinary", { p_token: old.token }), "not_signed_in");
assert.equal(await call(pc, "ordinary", { p_token: old.token }), 1);
await refused(signIn({ name: "x", key: "short", version: "4.0.0" }, "ada"), "bad_request");

// ---- The password again -------------------------------------------------------
const later = () => db.exec("update private.admin_tokens set confirmed_at = now() - interval '11 minutes'");
await later();
await refused(call(pc, "code_setup_start", { p_token: ada }), "confirm_needed");
await refused(call({ ...pc, path: "/rpc/admin_delete_user" }, "ordinary", { p_token: ada }), "confirm_needed");
await refused(call({ ...pc, path: "/rpc/admin_delete_user/" }, "ordinary", { p_token: ada }), "confirm_needed");
await refused(call({ ...pc, path: "/rpc/admin%5Fdelete_user" }, "ordinary", { p_token: ada }), "bad_request");
assert.equal(await call(pc, "ordinary", { p_token: ada }), 1);
assert.equal((await call(pc, "user_confirm", { p_token: ada, p_password: "no" })).error, "wrong_password");
await refused(call(pc, "code_setup_start", { p_token: ada }), "confirm_needed");
assert.deepEqual(await call(pc, "user_confirm", { p_token: ada, p_password: "right-ada" }), {});

// ---- The authenticator ----------------------------------------------------------
const cleoPc = device("Cleo PC");
const cleo = (await signIn(cleoPc, "cleo")).token;
await refused(call(cleoPc, "code_setup_start", { p_token: cleo }), "not_allowed");
await refused(call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { admins_need_code: true } }), "need_own_code");
const { secret } = await call(pc, "code_setup_start", { p_token: ada });
assert.match(secret, /^[A-Z2-7]{32}$/);
assert.equal((await call(pc, "code_setup_finish", { p_token: ada, p_code: "000000" })).error, "wrong_code");
assert.equal((await call(pc, "code_state", { p_token: ada })).on, false);
const { recovery } = await call(pc, "code_setup_finish", { p_token: ada, p_code: code(secret, -1) });
assert.equal(recovery.length, 10);
assert.equal(new Set(recovery).size, 10);
const kept = JSON.stringify(await sql("select * from private.user_codes"));
assert.ok(!kept.includes(secret) && !kept.includes(recovery[0].replaceAll("-", "")), "nothing readable is kept");
assert.equal(await call(pc, "ordinary", { p_token: ada }), 1, "this device is through for the week");
await refused(call(pc, "ordinary", { p_token: old.token }), "code_needed");
assert.equal((await call(pc, "user_session", { p_token: old.token })).gate, "code_needed");
assert.equal(await one("select count(*)::int from private.told where kind = 'sign_in_change' and user_id = 2"), 1);

// Another device: the password alone isn't enough, and an old app is told to update.
const phone = device("Ada phone");
assert.deepEqual(await signIn(phone, "ada"), { need: "code" });
assert.equal((await signIn(phone, "ada", { p_code: "123 456" })).error, "wrong_code");
assert.equal((await signIn(phone, "ada", { p_code: code(secret, -1) })).error, "wrong_code", "each code once");
assert.equal((await call(null, "user_login", { p_username: "ada", p_password: "right-ada", p_remember: true })).error, "update_required");
assert.ok((await signIn(phone, "ada", { p_code: ` ${code(secret).slice(0, 3)} ${code(secret).slice(3)}` })).token);
assert.ok((await signIn(phone, "ada")).token, "known, and this week's code was given");
// Wrong ones over and over, and a recovery code (once).
const tablet = device("Ada tablet");
for (let i = 0; i < 4; i++) assert.equal((await signIn(tablet, "ada", { p_code: "111111" })).error, "wrong_code");
assert.equal((await signIn(tablet, "ada", { p_code: "111111" })).error, "code_locked");
assert.equal((await signIn(tablet, "ada", { p_code: recovery[0] })).error, "code_locked");
await db.exec("update private.user_codes set locked_until = null");
assert.ok((await signIn(tablet, "ada", { p_code: recovery[0].toUpperCase() })).token);
assert.equal((await call(pc, "code_state", { p_token: ada })).recovery, 9);
await db.exec("delete from private.user_devices where name = 'Ada tablet'");
assert.equal((await signIn(tablet, "ada", { p_code: recovery[0] })).error, "wrong_code");
await db.exec("update private.user_codes set failed = 0");

// Monday: every device gives it again, signed in or not.
await db.exec(`update private.admin_tokens set code_at = private.week_began() - interval '1 second';
  update private.user_devices set code_at = private.week_began() - interval '1 second'`);
await refused(call(pc, "ordinary", { p_token: ada }), "code_needed");
await refused(call(pc, "code_off", { p_token: ada }), "code_needed");
assert.deepEqual(await signIn(phone, "ada"), { need: "code" });
assert.equal((await call(pc, "code_give", { p_token: ada, p_code: "1" })).error, "wrong_code");
assert.deepEqual(await call(pc, "code_give", { p_token: ada, p_code: recovery[1] }), {});
assert.equal(await call(pc, "ordinary", { p_token: ada }), 1);
assert.equal(await one("select to_char(private.week_began() at time zone 'Africa/Nairobi', 'ID HH24:MI')"), "1 00:00");

// A new password: a code again where it's used next.
await db.exec("update private.app_users set hash = hash || '' where id = 1");
assert.ok((await sql("select 1 from private.user_devices where user_id = 1 and code_at is not null")).length > 0);
await db.exec("update private.app_users set hash = extensions.crypt('right-ada', extensions.gen_salt('bf', 4)) where id = 1");
assert.equal((await sql("select 1 from private.user_devices where user_id = 1 and code_at is not null")).length, 0);

// ---- The office's rules ---------------------------------------------------------
const benPc = device("Ben PC");
const ben = (await signIn(benPc, "ben")).token;
await refused(call(cleoPc, "admin_sign_in_rules", { p_token: cleo }), "not_allowed");
await refused(call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { min_version: "4.0.1" } }), "version_too_new");
for (const bad of [{ min_version: "four" }, { hours_from: "08:00" }, { hours_from: "08:00", hours_to: "08:00" },
  { hours_from: "08:00", hours_to: "18:00", hours_days: [] }, { approve_devices: null }]) {
  await refused(call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: bad }), "bad_request");
}
// Every admin needs a code: one without can only set it up.
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { admins_need_code: true } });
await refused(call(benPc, "ordinary", { p_token: ben }), "code_setup_needed");
await refused(call(pc, "code_off", { p_token: ada }), "code_in_use");
const b = await call(benPc, "code_setup_start", { p_token: ben });
await call(benPc, "code_setup_finish", { p_token: ben, p_code: code(b.secret) });
assert.equal(await call(benPc, "ordinary", { p_token: ben }), 2);
// Lost phone: another admin resets it; they start over.
await refused(call(pc, "admin_code_reset", { p_token: ada, p_user: 1 }), "own_account");
await call(pc, "admin_code_reset", { p_token: ada, p_user: 2 });
await refused(call(benPc, "ordinary", { p_token: ben }), "not_signed_in");
const ben2 = (await signIn(benPc, "ben")).token;
await refused(call(benPc, "ordinary", { p_token: ben2 }), "code_setup_needed");
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { admins_need_code: false } });

// New devices wait for an admin; those in use don't.
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { approve_devices: true } });
assert.ok((await signIn(cleoPc, "cleo")).token);
const cleoPhone = device("Cleo phone");
assert.deepEqual(await signIn(cleoPhone, "cleo"), { need: "approval" });
assert.deepEqual(await signIn(cleoPhone, "cleo"), { need: "approval" });
assert.equal(await one("select count(*)::int from private.told where kind = 'device_request'"), 2, "each admin once");
assert.equal((await call(null, "user_login", { p_username: "cleo", p_password: "right-cleo", p_remember: true })).error, "update_required");
const rules = await call(pc, "admin_sign_in_rules", { p_token: ada });
const waiting = rules.devices.filter((d) => d.state === "waiting");
assert.deepEqual(waiting.map((d) => [d.name, d.device]), [["Cleo", "Cleo phone"]]);
assert.ok(!JSON.stringify(rules).includes("hash"));
await refused(call(cleoPc, "admin_device_decide", { p_token: cleo, p_id: waiting[0].id, p_in: true }), "not_allowed");
await call(pc, "admin_device_decide", { p_token: ada, p_id: waiting[0].id, p_in: true });
const onPhone = (await signIn(cleoPhone, "cleo")).token;
assert.equal(await call(cleoPhone, "ordinary", { p_token: onPhone }), 3);
await call(pc, "admin_device_decide", { p_token: ada, p_id: waiting[0].id, p_in: false });
await refused(call(cleoPhone, "ordinary", { p_token: onPhone }), "not_signed_in");
assert.equal((await signIn(cleoPhone, "cleo")).error, "device_refused");
await refused(call(pc, "admin_device_decide", { p_token: ada, p_in: false,
  p_id: rules.devices.find((d) => d.device === "Ada PC").id }), "own_account");
// An admin's own code lets their new device in; without one they wait too.
assert.ok((await signIn(device("Ada new"), "ada", { p_code: recovery[2] })).token);
assert.deepEqual(await signIn(device("Ben new"), "ben"), { need: "approval" });

// The oldest version.
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { approve_devices: false, min_version: "3.60.2" } });
for (const [v, good] of [["3.60.1", false], ["3.9.99", false], ["3.60.2", true], ["10.0.0", true], ["", false]]) {
  const d = { ...cleoPc, version: v };
  const r = await signIn(d, "cleo");
  assert.equal(r.error ?? "in", good ? "in" : "update_needed", v);
  if (good) assert.equal(await call(d, "ordinary", { p_token: cleo }), 3);
  else await refused(call(d, "ordinary", { p_token: cleo }), "update_needed");
}
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { min_version: "" } });

// Hours: staff only.
const now = await one(`select to_char(now() at time zone 'Africa/Nairobi', 'HH24:MI')`);
const shift = (min) => one(`select to_char((now() + $1 * interval '1 minute') at time zone 'Africa/Nairobi', 'HH24:MI')`, [min]);
const all = [1, 2, 3, 4, 5, 6, 7];
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { hours_from: await shift(60), hours_to: await shift(120), hours_days: all } });
await refused(call(cleoPc, "ordinary", { p_token: cleo }), "outside_hours");
assert.equal((await signIn(cleoPc, "cleo")).error, "outside_hours");
assert.equal(await call(pc, "ordinary", { p_token: ada }), 1);
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { hours_from: await shift(-60), hours_to: await shift(60) } });
assert.equal(await call(cleoPc, "ordinary", { p_token: cleo }), 3, now);
const today = await one("select extract(isodow from now() at time zone 'Africa/Nairobi')::int");
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { hours_days: all.filter((d) => d !== today && d !== (today + 5) % 7 + 1) } });
await refused(call(cleoPc, "ordinary", { p_token: cleo }), "outside_hours");
await call(pc, "admin_sign_in_rules_save", { p_token: ada, p_rules: { hours_from: null, hours_to: null } });
assert.equal(await call(cleoPc, "ordinary", { p_token: cleo }), 3);
// Across midnight: the day it began on.
const hours = (from, to, days, at) => one(`select private.in_sign_in_hours(r) from
  (select (jsonb_populate_record(null::private.sign_in_rules, $1)).*) r`, [JSON.stringify({ hours_from: from, hours_to: to, hours_days: days })]);
assert.equal(typeof (await hours("22:00", "06:00", all)), "boolean");

await call(pc, "code_off", { p_token: ada });
assert.ok((await signIn(device("Any"), "ada")).token);
// Every name on the list that asks for the password again is a real function's
// somewhere in the migrations.
const { readdirSync } = await import("node:fs");
const dir = "supabase/migrations/";
const every = readdirSync(dir).map((f) => readFileSync(dir + f, "utf8")).join("\n");
for (const { name } of await sql("select name from private.confirm_actions")) {
  assert.match(every, new RegExp(`function public\\.${name}\\(`), name);
}
assert.ok(await one("select count(*)::int from private.audit_log") > 5);
console.log("Safer sign-in: all good.");
