import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The server fixes of the whole-app review on their own: the tables and
// helpers they use are stand-ins here (the rest of the schema is tested
// elsewhere); this checks the sign-in locks, risky file names, contact
// matching and visa folder access.
const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema private;
create table private.app_users(
  id bigint generated always as identity primary key,
  username text unique, full_name text, hash text, active boolean default true,
  failed_attempts integer not null default 0, locked_until timestamptz,
  last_sign_in timestamptz);
create table private.sign_in_log(user_id bigint, ok boolean, at timestamptz default now());
create table private.login_addresses(address text primary key, failed integer,
  window_start timestamptz, locked_until timestamptz);
create function private.login_address() returns text language sql as
  $$select coalesce(nullif(current_setting('test.addr', true), ''), 'unknown')$$;
create function private.new_user_token(bigint, boolean) returns text language sql as
  $$select 'token-' || $1$$;
create function private.user_json(bigint) returns jsonb language sql as
  $$select jsonb_build_object('id', $1)$$;
create table private.student_contacts(name text, user_id bigint);
create function extensions.levenshtein(a text, b text) returns integer
language plpgsql immutable as $$
declare
  prev int[]; cur int[]; i int; j int;
begin
  prev := array(select generate_series(0, length(b)));
  for i in 1..length(a) loop
    cur := array[i];
    for j in 1..length(b) loop
      cur := cur || least(prev[j + 1] + 1, cur[j] + 1,
        prev[j] + case when substr(a, i, 1) = substr(b, j, 1) then 0 else 1 end);
    end loop;
    prev := cur;
  end loop;
  return prev[length(b) + 1];
end $$;
create table private.students(rec_id text, contact text);
create table private.drive_folders(rec_id text primary key, folder_id text);
create table private.sees_all(uid bigint);
create function private.user_sees_all_students(bigint) returns boolean language sql as
  $$select exists (select 1 from private.sees_all where uid = $1)$$;
create function private.may_see_student(p_uid bigint, p_rec text) returns boolean language plpgsql as
  $$begin return private.user_sees_all_students(p_uid) or exists (
      select 1 from private.students s where s.rec_id = p_rec
        and private.student_contact_user(s.contact) = p_uid); end$$;
create table public.activity_reports(id bigint primary key, user_id bigint, assigned_by bigint);
insert into private.app_users(username, full_name, hash, active) values
 ('mary', 'Mary Wanjiru', extensions.crypt('password1', extensions.gen_salt('bf', 4)), true),
 ('kevin', 'Kevin Otieno', extensions.crypt('password1', extensions.gen_salt('bf', 4)), false),
 ('kelvin', 'Kelvin Mwangi', extensions.crypt('password1', extensions.gen_salt('bf', 4)), true),
 ('boss', 'Boss Person', extensions.crypt('password1', extensions.gen_salt('bf', 4)), true),
 ('winnie', 'Winnie Achieng', extensions.crypt('password1', extensions.gen_salt('bf', 4)), true);
`);
// Created before the stand-in: the real one is in an earlier migration.
await db.exec(
  readFileSync("supabase/migrations/20270104090000_review_server_fixes.sql", "utf8"),
);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const from = (addr) => db.exec(`set test.addr = '${addr}'`);
const login = (name, password) =>
  scalar("select public.user_login($1, $2, false)", [name, password]);

// Someone elsewhere guessing Mary's password locks her out only there.
await from("203.0.113.9");
for (let i = 0; i < 5; i++) {
  assert.deepEqual(await login("mary", "guess"), { error: "wrong_password" });
}
assert.deepEqual(await login("mary", "password1"), { error: "wrong_password" },
  "locked from the guessing address");
await from("198.51.100.1"); // the office
assert.equal((await login("mary", "password1")).token.startsWith("token-"), true,
  "the office still signs in");

// Many addresses guessing together lock the account everywhere.
for (let a = 0; a < 4; a++) {
  await from(`192.0.2.${a}`);
  for (let i = 0; i < 5; i++) await login("mary", "guess");
}
await from("198.51.100.1");
assert.deepEqual(await login("mary", "password1"), { error: "wrong_password" },
  "twenty from anywhere lock the account");
// A new password lifts the locks.
await db.exec(
  "update private.app_users set hash = extensions.crypt('password2', extensions.gen_salt('bf', 4)) where username = 'mary'",
);
assert.equal(typeof (await login("mary", "password2")).token, "string");
assert.equal(
  await scalar("select count(*)::int from private.login_account_tries t join private.app_users u on u.id = t.user_id where u.username = 'mary'"),
  0,
);

// No address known: no shared lock for every such caller.
await from("");
for (let i = 0; i < 60; i++) await login("nobody", "guess");
assert.equal(await scalar("select count(*)::int from private.login_addresses where address = 'unknown'"), 0);

// Risky names: invisible endings and the new kinds.
for (const bad of ["x.exe", "x.exe. ", "x.exe\u00a0", "x.exe\u200b", "x.exe\u3000.", "run.py", "a.jnlp", "d.accdb"]) {
  assert.equal(await scalar("select private.risky_file_name($1)", [bad]), true, bad);
}
await db.exec(readFileSync("supabase/migrations/20270113090300_file_types.sql", "utf8"));
for (const bad of ["x.exe", "x.exe\u200b", "d.accdb", "office.rdp", "prices.iqy", "Budget.SLK", "x.searchconnector-ms"]) {
  assert.equal(await scalar("select private.risky_file_name($1)", [bad]), true, bad);
}
for (const ok of ["Passport.pdf", "notes.txt", "noext", "", "exe"]) {
  assert.equal(await scalar("select private.risky_file_name($1)", [ok]), false, ok);
}

// Contacts: "Kevin" (switched off) is not matched to Kelvin; a typo with
// no exact name still finds the one person.
const id = (name) => scalar("select id from private.app_users where username = $1", [name]);
assert.equal(await scalar("select private.student_contact_user('Kevin')"), null);
assert.equal(await scalar("select private.student_contact_user('Winne')"), await id("winnie"));
assert.equal(await scalar("select private.student_contact_user('Mary')"), await id("mary"));

// Visa folders: both people on the task must see the folder's client.
const mary = await id("mary");
const boss = await id("boss");
await db.exec(`
  insert into private.sees_all values (${boss});
  insert into private.students values ('recMARY', 'Mary'), ('recOTHER', 'Winnie');
  insert into private.drive_folders values ('recMARY', 'folderMARY'), ('recOTHER', 'folderOTHER');
  insert into public.activity_reports values (1, ${mary}, ${boss}), (2, ${mary}, null), (3, ${boss}, ${boss});
`);
const allowed = (report, folders) =>
  scalar("select public.drive_visa_allowed($1, $2)", [report, folders]);
assert.equal(await allowed(1, ["sub1", "folderMARY"]), true, "inside her client's folder");
assert.equal(await allowed(2, ["folderOTHER"]), false, "another client's folder");
assert.equal(await allowed(2, ["unlinked"]), false, "a folder linked to no one");
assert.equal(await allowed(3, ["anything"]), true, "sees every client");
assert.equal(await allowed(99, ["folderMARY"]), false, "no such task");

console.log("review server fixes: ok");
