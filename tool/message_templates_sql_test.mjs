import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// 3.49's 20270206090000_message_templates.sql: who sees, adds, changes and
// deletes which message templates, and that it runs twice.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated;
create schema private;
create table private.audit_seen(op text);
create function private.audit_row() returns trigger language plpgsql as $$ begin insert into private.audit_seen values (tg_op); return null; end $$;
create table private.app_users(id bigint primary key, role text default 'team', active boolean default true,
  report_access text default 'employee', department_id bigint);
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from private.app_users where id = substr(p_token, 2)::bigint and active;
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
create function private.template_is_admin(p bigint) returns boolean language sql stable as $$
  select coalesce((select role = 'admin' and active from private.app_users where id = p), false) $$;
create function private.template_is_head(p bigint) returns boolean language sql stable as $$
  select coalesce((select active and report_access = 'head' and department_id is not null from private.app_users where id = p), false) $$;
insert into private.app_users values (1, 'admin', true, 'employee', 1), (2, 'team', true, 'employee', 1),
  (3, 'team', true, 'head', 1), (4, 'team', false, 'employee', 1), (5, 'team', true, 'employee', 2);
`);
const sql = readFileSync("supabase/migrations/20270206090000_message_templates.sql", "utf8");
await db.exec(sql);
const scalar = async (q, p) => Object.values((await db.query(q, p)).rows[0])[0];
const list = (t) => scalar("select public.message_templates($1)", [t]);
const save = (t, id, name, body, office = false) =>
  scalar("select public.message_template_save($1, $2, $3, $4, $5)", [t, id, name, body, office]);
const drop = (t, id) => scalar("select public.message_template_delete($1, $2)", [t, id]);
const fails = (p, why) => assert.rejects(p, (e) => e.message.includes(why) || assert.fail(`${e.message} ≠ ${why}`));
const names = (l) => l.templates.map((t) => t.name);
const find = (l, name) => l.templates.find((t) => t.name === name);

// The four to begin with: everyone's to use, an admin's to change.
let l = await list("t2");
assert.deepEqual(names(l), ["Documents we still need", "Fee reminder", "Visa approved", "We have your documents"]);
assert.equal(l.may_share, false);
assert.ok(l.templates.every((t) => t.office && !t.may_edit && t.body.includes("[first name]") && t.body.length <= 1000));
assert.ok((await list("t1")).templates.every((t) => t.may_edit));
assert.deepEqual([(await list("t1")).may_share, (await list("t3")).may_share], [true, true]);
const fee = find(l, "Fee reminder").id;
await fails(save("t2", fee, "Fee", "x"), "not_allowed");
await fails(drop("t3", fee), "not_allowed");
await fails(list("t4"), "not_signed_in");

// One's own: nobody else's to see, change or even hear of.
l = await save("t2", null, "  My   greeting ", " Hello\r\n[first name] \n");
const mine = find(l, "My greeting");
assert.deepEqual([mine.body, mine.office, mine.may_edit], ["Hello\n[first name]", false, true]);
for (const t of ["t1", "t3", "t5"]) {
  assert.equal(find(await list(t), "My greeting"), undefined);
  await fails(save(t, mine.id, "Mine now", "x"), "unknown_template");
  await fails(drop(t, mine.id), "unknown_template");
}
await fails(drop("t2", 999), "unknown_template");
await fails(save("t2", null, "Shared", "x", true), "not_allowed");
await fails(save("t2", mine.id, "Shared", "x", true), "not_allowed");
await fails(save("t2", null, "  ", "x"), "template_name_required");
await fails(save("t2", null, "n".repeat(61), "x"), "template_name_too_long");
await fails(save("t2", null, "Empty", " \n "), "template_words_required");
await fails(save("t2", null, "Long", "x".repeat(1001)), "template_too_long");

// A head keeps the office's, only theirs; an admin changes any of them.
l = await save("t3", null, "Interview", "On [day]", true);
const talk = find(l, "Interview").id;
assert.equal(find(await list("t5"), "Interview").may_edit, false);
l = await save("t1", talk, "Interview day", "On [day] at [time]", true);
assert.equal(find(await list("t3"), "Interview day").may_edit, true, "still the head's");
await db.exec("update private.app_users set report_access = 'employee' where id = 3");
await save("t3", talk, "Interview day", "Come on [day]", true);
await save("t3", talk, "Interview day", "Come on [day]", false);
await fails(save("t3", talk, "Interview day", "x", true), "not_allowed");
assert.equal(find(await list("t1"), "Interview day"), undefined);
// Taken from the office's by an admin: it's the admin's own.
l = await save("t1", fee, "Fee reminder", "Pay [amount]", false);
assert.ok(find(l, "Fee reminder").may_edit && !find(l, "Fee reminder").office);
assert.equal(find(await list("t2"), "Fee reminder"), undefined);
assert.equal(find(await drop("t1", fee), "Fee reminder"), undefined);

// No more than 100 each; the office's own don't count.
await db.exec("insert into private.message_templates (owner_id, name, body) select 5, 'n' || g, 'x' from generate_series(1, 100) g");
await fails(save("t5", null, "One more", "x"), "too_many_templates");
await save("t5", find(await list("t5"), "n7").id, "Seven", "x");

// Run again: nothing comes back that was deleted. Nobody reads it straight.
await db.exec(sql);
assert.equal(find(await list("t1"), "Fee reminder"), undefined);
for (const f of ["private.message_templates_json(bigint)", "private.message_template_held(bigint,bigint)"]) {
  assert.equal(await scalar("select has_function_privilege('anon', $1, 'execute')", [f]), false, f);
}
for (const f of ["public.message_templates(text)", "public.message_template_save(text,bigint,text,text,boolean)", "public.message_template_delete(text,bigint)"]) {
  assert.equal(await scalar("select has_function_privilege('anon', $1, 'execute')", [f]), true, f);
}
assert.equal(await scalar("select has_table_privilege('anon', 'private.message_templates', 'select')"), false);
assert.equal(await scalar("select relrowsecurity from pg_class where oid = 'private.message_templates'::regclass"), true);
assert.equal(Number(await scalar("select count(distinct op) from private.audit_seen")), 3);
console.log("message templates: ok");
