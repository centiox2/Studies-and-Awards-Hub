import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync, readdirSync } from "node:fs";
import assert from "node:assert/strict";

// Rights per action: roles and people carry the actions taken away, admins
// keep every action, the server functions refuse what was taken away, and
// the activity log can be searched.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create schema private;
create table private.app_users(id bigint primary key, username text, full_name text,
  role text, active boolean default true, must_change boolean default false,
  last_sign_in timestamptz, locked_until timestamptz, staff_id bigint,
  department_id bigint, report_access text default 'employee', pages text[],
  cards text[] not null default '{}', role_id bigint, sees_transactions boolean default false,
  updated_at timestamptz default now());
create table private.account_roles(id bigint generated always as identity primary key,
  name text not null, base_role text not null, report_access text not null default 'employee',
  pages text[], cards text[] not null default '{}', created_at timestamptz default now(),
  updated_at timestamptz default now());
create table private.admin_tokens(user_id bigint);
create table private.student_documents(id bigint generated always as identity primary key,
  rec_id text, label text);
create table private.payment_receipts(receipt_no bigint primary key, amount_cents bigint);
create table private.audit_log(id bigserial primary key, at timestamptz not null default now(),
  actor text not null default '', actor_id bigint, action text not null,
  table_name text not null, record_id text, changed text[] not null default '{}',
  old_row jsonb, new_row jsonb);
create function private.audit_clean(p jsonb) returns jsonb language sql as $$select p$$;
-- A token is "t" and the account's id.
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare uid bigint;
begin
  select id into uid from private.app_users where id = substr(p_token, 2)::bigint and active;
  if uid is null then raise exception 'not_signed_in'; end if;
  perform set_config('app.actor', (select full_name from private.app_users where id = uid), true);
  perform set_config('app.actor_id', uid::text, true);
  return uid;
end $$;
create function private.token_role(p_token text) returns text language sql as
  $$select role from private.app_users where id = private.token_user(p_token)$$;
create function private.check_token(p_token text) returns void language plpgsql as $$
begin
  if private.token_role(p_token) <> 'admin' then raise exception 'not_allowed'; end if;
end $$;
create function private.clean_pages(p text[]) returns text[] language sql as $$select p$$;
create function private.clean_cards(p text[]) returns text[] language sql as
  $$select coalesce(p, '{}')$$;

-- The guarded functions, with their real signatures.
create schema if not exists public;
create function public.receipt_issue(p_token text, p_revenue bigint, p_amount_cents bigint, p_currency text)
  returns jsonb language plpgsql as $$
begin
  return '{"ok":true}';
end $$;
create function public.report_review(p_token text, p_report bigint, p_decision text, p_comment text)
  returns jsonb language plpgsql as $$
begin
  return '{"ok":true}';
end $$;
create function public.report_delete(p_token text, p_report bigint)
  returns void language plpgsql as $$
begin
end $$;
create function public.students_reassign(p_token text, p_ids text[], p_contact text)
  returns jsonb language plpgsql as $$
begin
  return '{"ok":true}';
end $$;
create function public.student_link_set(p_token text, p_app text, p_rec text, p_clear boolean default false)
  returns jsonb language plpgsql as $$
begin
  return '{"ok":true}';
end $$;
create function public.students_update(p_token text, p_id text, p_note text default null,
  p_status text default null, p_steps jsonb default null, p_contact text default null)
  returns jsonb language plpgsql as $$
declare
  x int := 1;
begin
  return '{"ok":true}';
end $$;
create function public.student_document_save(p_token text, p_rec text, p_id bigint,
  p_kind text, p_label text, p_expires date, p_note text)
  returns jsonb language plpgsql as $$
begin
  insert into private.student_documents(rec_id, label) values (p_rec, p_label);
  return '{"ok":true}';
end $$;
create function public.student_document_delete(p_token text, p_id bigint)
  returns jsonb language plpgsql as $$
begin
  return '{"ok":true}';
end $$;
create function public.drive_student_link(p_token text, p_rec text, p_folder text,
  p_name text default '', p_destination text default '')
  returns void language plpgsql as $$
begin
end $$;
create function public.team_activity(p_token text, p_day date default null)
  returns jsonb language plpgsql set "TimeZone" to 'Africa/Nairobi' as $$
begin
  return '[]';
end $$;

insert into private.app_users(id, username, full_name, role) values
  (1, 'ada', 'Ada Admin', 'admin'),
  (2, 'joy', 'Joy Team', 'team'),
  (3, 'sam', 'Sam Team', 'team'),
  (4, 'dee', 'Dee Director', 'director');
`);
const migration = readFileSync(
  "supabase/migrations/20270106090000_action_rights.sql",
  "utf8",
);
await db.exec(migration);
// Run again: nothing is guarded twice and nothing breaks.
await db.exec(migration);

const one = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const may = (user, action) =>
  one("select private.account_may($1, $2)", [user, action]);

// Each function was guarded once.
for (const f of [
  "receipt_issue(text,bigint,bigint,text)",
  "students_update(text,text,text,text,jsonb,text)",
  "team_activity(text,date)",
]) {
  const def = await one(
    `select pg_get_functiondef('public.${f}'::regprocedure)`,
  );
  assert.equal(def.split("private.require_action(").length, 2, f);
}

// Only known actions are kept.
assert.deepEqual(
  await one("select private.clean_actions(array['review','nope','review','assign'])"),
  ["assign", "review"],
);

// Nobody has anything taken away to start with.
assert.equal(await may(2, "review"), true);
assert.equal(await may(99, "review"), false);

// Roles carry the actions taken away; giving the role gives them.
const role = await one("select public.admin_save_role('t1', $1)", [
  { name: "Junior", base_role: "team", blocked: ["review", "receipts", "bad"] },
]);
assert.deepEqual(role.blocked, ["receipts", "review"]);
await assert.rejects(
  db.query("select public.admin_save_role('t2', $1)", [{ name: "X" }]),
  /not_allowed/,
);
await db.query("select private.apply_role('t1', $1, array[2::bigint])", [
  role.id,
]);
let joy = await one("select private.user_json(2)");
assert.deepEqual(joy.blocked, ["receipts", "review"]);
assert.equal(joy.role_id, role.id);
assert.equal(await may(2, "review"), false);
assert.equal(await may(2, "assign"), true);

// Changing the role without a list keeps its actions; with one, its people
// change with it.
let again = await one("select public.admin_save_role('t1', $1)", [
  { id: role.id, name: "Junior", base_role: "team" },
]);
assert.deepEqual(again.blocked, ["receipts", "review"]);
again = await one("select public.admin_save_role('t1', $1)", [
  { id: role.id, name: "Junior", base_role: "team", blocked: ["assign"] },
]);
assert.deepEqual(again.blocked, ["assign"]);
joy = await one("select private.user_json(2)");
assert.deepEqual(joy.blocked, ["assign"]);

// An admin role never takes anything away.
const boss = await one("select public.admin_save_role('t1', $1)", [
  { name: "Boss", base_role: "admin", blocked: ["review"] },
]);
assert.deepEqual(boss.blocked, []);

// One person: admin only; admins keep everything.
let sam = await one("select public.admin_set_user_actions('t1', 3, $1)", [
  ["team_activity", "student_docs", "drive_folders", "edit_students",
   "delete_tasks", "receipts", "review"],
]);
assert.equal(sam.blocked.length, 7);
await assert.rejects(
  db.query("select public.admin_set_user_actions('t2', 3, '{}')"),
  /not_allowed/,
);
const ada = await one("select public.admin_set_user_actions('t1', 1, '{review}')");
assert.deepEqual(ada.blocked, []);
await assert.rejects(
  db.query("select public.admin_set_user_actions('t1', 42, '{}')"),
  /unknown_user/,
);
// Made an admin: everything comes back.
await db.exec("update private.app_users set blocked = '{review}' where id = 4");
assert.equal(await may(4, "review"), false);
await db.exec("update private.app_users set role = 'admin' where id = 4");
assert.equal(await may(4, "review"), true);

// The checks.
const refused = (sql) => assert.rejects(db.query(sql), /not_allowed/, sql);
await refused("select public.receipt_issue('t3', 1, 100, 'KES')");
await refused("select public.report_review('t3', 1, 'approve', '')");
await refused("select public.report_delete('t3', 1)");
await refused("select public.students_reassign('t3', '{a}', 'Joy')");
await refused("select public.student_link_set('t3', 'a', 'r')");
await refused("select public.students_update('t3', 'r', null, 'done')");
await refused("select public.students_update('t3', 'r', null, null, '[]')");
await refused("select public.students_update('t3', 'r', null, null, null, 'Joy')");
await refused(
  "select public.student_document_save('t3', 'r', null, 'passport', 'P', null, '')",
);
await refused("select public.student_document_delete('t3', 1)");
await refused("select public.drive_student_link('t3', 'r', 'f')");
await refused("select public.team_activity('t3')");
// A note alone is still fine.
assert.deepEqual(
  await one("select public.students_update('t3', 'r', 'Called them')"),
  { ok: true },
);
// Others are unaffected.
assert.deepEqual(await one("select public.receipt_issue('t2', 1, 100, 'KES')"), {
  ok: true,
});
assert.deepEqual(await one("select public.team_activity('t2')"), []);
// Giving tasks to others.
assert.equal(await one("select private.can_assign(3)"), true);
assert.equal(await one("select private.can_assign(2)"), false);
assert.equal(await one("select private.can_assign(1)"), true);
await db.exec("update private.app_users set active = false where id = 3");
assert.equal(await one("select private.can_assign(3)"), false);
await db.exec("update private.app_users set active = true where id = 3");

// The activity log notes roles, client documents and receipts.
await db.query(
  "select public.student_document_save('t2', 'recJane', null, 'visa', 'Visa 100%', null, '')",
);
await db.exec("insert into private.payment_receipts values (7, 500)");
const kinds = (
  await db.query("select distinct table_name from private.audit_log order by 1")
).rows.map((r) => r.table_name);
assert.deepEqual(kinds, ["account_roles", "payment_receipts", "student_documents"]);
assert.equal(
  await one(
    "select record_id from private.audit_log where table_name = 'payment_receipts'",
  ),
  "7",
);

// Searching it: admins only.
await assert.rejects(
  db.query("select public.audit_search('t2', '{}')"),
  /not_allowed/,
);
const search = (f) => one("select public.audit_search('t1', $1)", [f]);
let page = await search({});
const total = Number(await one("select count(*) from private.audit_log"));
assert.equal(page.entries.length, total);
assert.equal(page.more, false);
// Newest first, a page at a time.
page = await search({ limit: 2 });
assert.equal(page.entries.length, 2);
assert.equal(page.more, true);
assert.ok(page.entries[0].id > page.entries[1].id);
const next = await search({ limit: 2, before: page.entries[1].id });
assert.ok(next.entries[0].id < page.entries[1].id);
// By area, person, action and words (taken as typed: % is just %).
page = await search({ tables: ["student_documents"] });
assert.ok(page.entries.every((e) => e.table_name === "student_documents"));
assert.equal(page.entries.length, 1);
page = await search({ actor_id: 2 });
assert.deepEqual(
  page.entries.map((e) => e.table_name),
  ["student_documents"],
);
page = await search({ action: "added", tables: ["account_roles"] });
assert.equal(page.entries.length, 2);
page = await search({ q: "100%" });
assert.equal(page.entries.length, 1);
page = await search({ q: "1_0" });
assert.equal(page.entries.length, 0);
page = await search({ q: "joy" });
assert.equal(page.entries.length, 1); // the actor's name
// By day.
page = await search({ from: "2000-01-01", to: "2000-01-02" });
assert.equal(page.entries.length, 0);
await assert.rejects(search({ action: "nuked" }), /bad_request/);

// A later migration that redefines a guarded function must keep its
// check: the checks were added to the live definitions, so "create or
// replace" from an older copy would silently drop them.
const guarded = [
  "receipt_issue", "report_review", "report_delete", "students_reassign",
  "student_link_set", "students_update", "student_document_save",
  "student_document_delete", "drive_student_link", "team_activity",
];
for (const file of readdirSync("supabase/migrations").sort()) {
  if (file <= "20270106090000_action_rights.sql") continue;
  const sql = readFileSync(`supabase/migrations/${file}`, "utf8");
  for (const name of guarded) {
    const re = new RegExp(
      `create\\s+or\\s+replace\\s+function\\s+public\\.${name}\\s*\\(` +
        "[\\s\\S]*?\\$\\$([\\s\\S]*?)\\$\\$",
      "gi",
    );
    for (const m of sql.matchAll(re)) {
      assert.ok(
        m[1].includes("private.require_action("),
        `${file} redefines public.${name} without its action check`,
      );
    }
  }
}

console.log("action rights SQL tests passed");
