import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { pgcrypto } from "npm:@electric-sql/pglite@0.5.16/contrib/pgcrypto";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const db = new PGlite({ extensions: { pgcrypto } });
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema extensions;
create extension pgcrypto with schema extensions;
create schema cron;
create schema vault;
create schema net;
create publication supabase_realtime;
create function public.rls_auto_enable() returns event_trigger language plpgsql as $$begin end$$;
create table vault.decrypted_secrets(id uuid primary key default gen_random_uuid(), decrypted_secret text, name text);
create function vault.create_secret(text,text,text default null) returns uuid language sql
 as $$insert into vault.decrypted_secrets(decrypted_secret,name) values($1,$2) returning id$$;
create function net.http_post(url text,headers jsonb,body jsonb,timeout_milliseconds integer)
 returns bigint language sql as $$select 1::bigint$$;
create function cron.schedule(text,text,text) returns bigint language sql as $$select 1::bigint$$;
create table cron.job(jobname text, jobid bigint generated always as identity);
create table cron.job_run_details(jobid bigint, start_time timestamptz, end_time timestamptz, status text);
create function cron.unschedule(text) returns boolean language sql as $$select true$$;
create type extensions.http_response as (status integer, content text);
`);
const schema = readFileSync("supabase/schema.sql", "utf8")
  .replace(/^create extension if not exists (http|pg_cron|pg_net).*;$/gm, "");
await db.exec(schema);

// Roles: the three to start with, giving one, changing one (and its
// people), deleting one, and the guards: own admin access, last admin.
for (const f of [
  "supabase/migrations/20261207120000_overview_cards.sql",
  "supabase/migrations/20261227090000_account_roles.sql",
]) {
  await db.exec(readFileSync(f, "utf8"));
}

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
await db.exec(`
insert into private.app_users(username,full_name,role,hash,must_change,active)
values
 ('owner','Owner','admin',extensions.crypt('password1',extensions.gen_salt('bf',10)),false,true),
 ('joy','Joy','team',extensions.crypt('password1',extensions.gen_salt('bf',10)),false,true),
 ('sam','Sam','team',extensions.crypt('password1',extensions.gen_salt('bf',10)),false,true);
`);
const login = (name) =>
  scalar("select public.user_login($1,'password1',false)", [name]);
const owner = (await login("owner")).token;
const joyToken = (await login("joy")).token;
const id = (name) =>
  scalar("select id from private.app_users where username=$1", [name]);
const joy = await id("joy");
const sam = await id("sam");
const me = await id("owner");

// Only the admin.
await assert.rejects(db.query("select public.admin_list_roles($1)", [joyToken]));

const roles = await scalar("select public.admin_list_roles($1)", [owner]);
assert.deepEqual(
  roles.map((r) => r.name),
  ["Data entry", "Department head", "Operations manager"],
);
const ops = roles.find((r) => r.name === "Operations manager");
assert.equal(ops.base_role, "team");
assert.equal(ops.report_access, "manager");
assert.equal(ops.members, 0);

// Giving Joy a role gives her its settings.
let u = await scalar("select public.admin_set_user_role($1,$2,$3)", [owner, joy, ops.id]);
assert.equal(u.role_id, ops.id);
assert.equal(u.report_access, "manager");
assert.deepEqual(u.cards, ["department"]);

// A new role, then given to Sam.
const entry = await scalar("select public.admin_save_role($1,$2)", [owner, {
  name: "Front desk", base_role: "admin_team", report_access: "employee",
  pages: ["home", "week", "nonsense"], cards: ["bogus"],
}]);
assert.deepEqual(entry.pages, ["home", "week"]);
assert.deepEqual(entry.cards, []);
await assert.rejects(
  db.query("select public.admin_save_role($1,$2)", [owner, { name: "front DESK" }]),
  (e) => e.message.includes("role_name_taken"),
);
await assert.rejects(
  db.query("select public.admin_save_role($1,$2)", [owner, { name: "  " }]),
  (e) => e.message.includes("bad_role_name"),
);
await db.query("select public.admin_set_user_role($1,$2,$3)", [owner, sam, entry.id]);
const samToken = (await login("sam")).token;
u = await scalar("select private.user_json($1)", [sam]);
assert.equal(u.role, "admin_team");
assert.deepEqual(u.pages, ["home", "week"]);

// Changing the role changes Sam; a new access level signs him out.
const changed = await scalar("select public.admin_save_role($1,$2)", [owner, {
  id: entry.id, name: "Front desk", base_role: "team", report_access: "head",
  pages: null, cards: ["department"],
}]);
assert.equal(changed.members, 1);
u = await scalar("select private.user_json($1)", [sam]);
assert.equal(u.role, "team");
assert.equal(u.report_access, "head");
assert.equal(u.pages, null);
assert.deepEqual(u.cards, ["department"]);
assert.equal(
  await scalar("select count(*)::int from private.admin_tokens where user_id=$1", [sam]),
  0,
);
await assert.rejects(db.query("select public.user_session($1)", [samToken]));

// An empty page list is "no pages", not "every page".
const none = await scalar("select public.admin_save_role($1,$2)", [owner, {
  name: "Nothing", base_role: "team", pages: [],
}]);
assert.deepEqual(none.pages, []);

// The admin can't give themselves a role without admin access, nor a
// role that would leave nobody as admin.
await assert.rejects(
  db.query("select public.admin_set_user_role($1,$2,$3)", [owner, me, ops.id]),
  (e) => e.message.includes("own_account"),
);
const boss = await scalar("select public.admin_save_role($1,$2)", [owner, {
  name: "Boss", base_role: "admin",
}]);
await db.query("select public.admin_set_user_role($1,$2,$3)", [owner, me, boss.id]);
await assert.rejects(
  db.query("select public.admin_save_role($1,$2)", [owner, {
    id: boss.id, name: "Boss", base_role: "director",
  }]),
  (e) => e.message.includes("own_account"),
);
assert.equal(await scalar("select role from private.app_users where id=$1", [me]), "admin");

// Taking a role away keeps the settings.
u = await scalar("select public.admin_set_user_role($1,$2,null)", [owner, joy]);
assert.equal(u.role_id, null);
assert.equal(u.report_access, "manager");

// Deleting a role keeps its people's settings.
await db.query("select public.admin_delete_role($1,$2)", [owner, entry.id]);
u = await scalar("select private.user_json($1)", [sam]);
assert.equal(u.role_id, null);
assert.equal(u.report_access, "head");
assert.equal(
  (await scalar("select public.admin_list_roles($1)", [owner]))
    .some((r) => r.name === "Front desk"),
  false,
);
console.log("account roles: ok");
