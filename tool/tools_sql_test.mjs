import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// 3.50's 20270207090000_tools.sql: template groups, forms and cost sheets;
// who sees and changes them, older apps, and that it runs twice.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated;
create schema private;
create table private.audit_seen(op text, tbl text, row_text text);
create function private.audit_row() returns trigger language plpgsql as $$
begin insert into private.audit_seen values (tg_op, tg_table_name, coalesce(to_jsonb(new), to_jsonb(old))::text); return null; end $$;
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
await db.exec(readFileSync("supabase/migrations/20270113090300_file_types.sql", "utf8").split("revoke all")[0]);
await db.exec(readFileSync("supabase/migrations/20270206090000_message_templates.sql", "utf8"));
const sql = readFileSync("supabase/migrations/20270207090000_tools.sql", "utf8");
await db.exec(sql);
const scalar = async (q, p) => Object.values((await db.query(q, p)).rows[0])[0];
const fails = (p, why) => assert.rejects(p, (e) => e.message.includes(why) || assert.fail(`${e.message} ≠ ${why}`));
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => `$${i + 1}`).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));

// ---- Templates: groups.
const list = (t) => call("message_templates", t);
const find = (l, name) => l.templates.find((t) => t.name === name);
let l = await list("t2");
assert.equal(find(l, "Visa approved").topic, "Visa");
assert.ok(l.templates.every((t) => t.topic && !t.may_edit));
assert.ok((await list("t3")).templates.every((t) => t.may_edit), "a head changes the office's");
await fails(call("message_template_save", "t2", find(l, "Visa approved").id, "x", "y", true, "Visa"), "not_allowed");
// An older app: five named parts, and the group stays.
const old = await scalar(`select public.message_template_save(p_token => 't3', p_id => $1, p_name => 'Visa approved',
  p_body => 'Well done', p_office => true)`, [find(l, "Visa approved").id]);
assert.deepEqual([find(old, "Visa approved").topic, find(old, "Visa approved").body], ["Visa", "Well done"]);
l = await call("message_template_save", "t2", null, "Mine", "x".repeat(4000), false, "  My   own ");
assert.deepEqual([find(l, "Mine").topic, find(l, "Mine").may_edit], ["My own", true]);
await fails(call("message_template_save", "t2", null, "Long", "x".repeat(4001), false, ""), "template_too_long");
await fails(call("message_template_save", "t2", null, "Group", "x", false, "g".repeat(41)), "topic_too_long");
for (const t of ["t1", "t3", "t5"]) assert.equal(find(await list(t), "Mine"), undefined);

// Several at once: all or none.
const two = [{ name: "One", body: "a", topic: "Fees" }, { name: "Two", body: "b" }];
await fails(call("message_templates_add", "t2", two, true), "not_allowed");
await fails(call("message_templates_add", "t3", [...two, { name: "Three", body: " " }], true), "template_words_required");
assert.equal(find(await list("t3"), "One"), undefined);
l = await call("message_templates_add", "t3", two, true);
assert.deepEqual([find(l, "One").topic, find(l, "Two").topic, find(l, "Two").office], ["Fees", "", true]);
await fails(call("message_templates_add", "t3", [], true), "too_many_templates");
await fails(call("message_templates_add", "t3", { a: 1 }, true), "too_many_templates");

// ---- Forms.
const b64 = (s) => Buffer.from(s).toString("base64");
const form = (t, o) => call("office_form_save", t, o.id ?? null, o.name ?? "Client details", o.topic ?? "", o.note ?? "",
  o.link ?? null, o.file ?? null, o.mime ?? null, o.data ?? null);
for (const t of ["t2", "t5"]) await fails(form(t, { link: "https://example.com" }), "not_allowed");
await fails(call("office_forms", "t4"), "not_signed_in");
await fails(form("t1", {}), "form_empty");
await fails(form("t1", { name: " " }), "form_name_required");
await fails(form("t1", { link: "javascript:alert(1)" }), "bad_link");
await fails(form("t1", { link: "https://a b" }), "bad_link");
await fails(form("t1", { file: "run.exe", data: b64("x") }), "blocked_file_type");
await fails(form("t1", { file: "a.pdf", data: "%%%" }), "bad_file");
await fails(form("t1", { file: "a.pdf", data: "" }), "bad_file");
let f = await form("t3", { name: " Client   details ", topic: "New clients", note: "Both sides\r\n", file: "details.pdf", mime: "application/pdf", data: b64("%PDF secret") });
const a = f.forms[0];
assert.deepEqual([a.name, a.topic, a.note, a.file_name, a.size, a.link, f.may_edit], ["Client details", "New clients", "Both sides", "details.pdf", 11, null, true]);
const seen = await call("office_forms", "t2");
assert.deepEqual([seen.may_edit, seen.forms.length, "data" in seen.forms[0]], [false, 1, false]);
assert.equal(Buffer.from((await call("office_form_get", "t2", a.id)).data, "base64").toString(), "%PDF secret");
// Its words changed: the file stays. A link in its place: the file goes.
f = await form("t1", { id: a.id, name: "Details" });
assert.deepEqual([f.forms[0].name, f.forms[0].file_name, f.forms[0].size], ["Details", "details.pdf", 11]);
f = await form("t1", { id: a.id, name: "Details", link: "https://example.com/form" });
assert.deepEqual([f.forms[0].link, f.forms[0].file_name, f.forms[0].size, f.forms[0].mime], ["https://example.com/form", null, null, null]);
assert.equal(Number(await scalar("select count(*) from private.office_form_files")), 0);
await fails(call("office_form_get", "t2", a.id), "unknown_form");
f = await form("t1", { id: a.id, name: "Details", file: "new.docx", data: b64("new") });
assert.deepEqual([f.forms[0].link, f.forms[0].file_name, f.forms[0].mime], [null, "new.docx", "application/octet-stream"]);
await fails(form("t1", { id: 999, name: "x" }), "unknown_form");
await fails(call("office_form_delete", "t2", a.id), "not_allowed");
// The log hears of forms, never of what's in them.
assert.equal(Number(await scalar("select count(*) from private.audit_seen where tbl = 'office_form_files' or row_text like '%secret%'")), 0);
await db.exec("update private.office_forms set size = 100 * 1024 * 1024");
await fails(form("t1", { name: "More", file: "b.pdf", data: b64("x") }), "forms_full");
await form("t1", { id: a.id, name: "Details", file: "c.pdf", data: b64("smaller") });
assert.equal((await call("office_form_delete", "t1", a.id)).forms.length, 0);
assert.equal(Number(await scalar("select count(*) from private.office_form_files")), 0);

// ---- Costs.
const lines = [
  { n: " Tuition,  one semester ", to: "University", g: "school", a: 10000.004, c: "AUD", t: true, x: "no" },
  { n: "Air ticket", a: 190000, c: "KES", off: true },
];
const cost = (t, o = {}) => call("cost_sheet_save", t, o.id ?? null, o.name ?? "Diploma", o.place ?? "College, Sydney",
  o.client ?? "", o.money ?? "AUD", o.lines ?? lines, o.office ?? false);
await fails(cost("t2", { office: true }), "not_allowed");
await fails(cost("t2", { name: "" }), "course_required");
await fails(cost("t2", { money: "aud" }), "bad_costs");
for (const bad of [{}, [{ n: "", a: 1, c: "KES" }], [{ n: "x", a: -1, c: "KES" }], [{ n: "x", a: "1", c: "KES" }], [{ n: "x", a: 1 }], [1],
  Array(61).fill({ n: "x", a: 1, c: "KES" })]) await fails(cost("t2", { lines: bad }), "bad_costs");
let c = await cost("t3", { office: true, client: "Wren Hale" });
const office = c.sheets[0];
assert.equal(c.saved, office.id);
assert.deepEqual(office, { id: office.id, name: "Diploma", place: "College, Sydney", money: "AUD", office: true, may_edit: true,
  lines: [{ n: "Tuition, one semester", to: "University", g: "school", a: 10000, c: "AUD", t: true }, { n: "Air ticket", a: 190000, c: "KES", off: true }] });
c = await cost("t2", { client: "Wren Hale" });
assert.deepEqual([c.sheets.length, c.may_share, c.sheets.find((s) => s.id === office.id).may_edit, c.sheets.find((s) => s.id === c.saved).client],
  [2, false, false, "Wren Hale"]);
const mine = c.saved;
for (const t of ["t1", "t3", "t5"]) {
  assert.equal((await call("cost_sheets", t)).sheets.length, 1, "a client's sheet is only its maker's");
  await fails(cost(t, { id: mine }), "unknown_cost_sheet");
  await fails(call("cost_sheet_delete", t, mine), "unknown_cost_sheet");
}
await fails(cost("t2", { id: office.id }), "not_allowed");
await fails(call("cost_sheet_delete", "t2", office.id), "not_allowed");
c = await cost("t1", { id: office.id, name: "Diploma of IT", office: true });
assert.equal(c.sheets[0].name, "Diploma of IT");
await fails(call("cost_figures_save", "t2", { rates: { AUD: 90 } }), "not_allowed");
await fails(call("cost_figures_save", "t1", { rates: { AUD: 0 } }), "bad_costs");
await fails(call("cost_figures_save", "t1", { rates: { AUD: "9" } }), "bad_costs");
await fails(call("cost_figures_save", "t1", { bank: [] }), "bad_costs");
c = await call("cost_figures_save", "t1", { rates: { AUD: 90.5 }, bank: { living: 0 }, more: 1 });
assert.deepEqual(c.figures, { rates: { AUD: 90.5 }, bank: { living: 0 } });
assert.deepEqual((await call("cost_sheets", "t5")).figures, c.figures);
assert.equal((await call("cost_sheet_delete", "t2", mine)).sheets.length, 1);

// ---- What else is kept with a client's costs (20270209100000).
const extras = readFileSync("supabase/migrations/20270209100000_cost_sheet_extras.sql", "utf8");
await db.exec(extras);
await db.exec(extras);
const extra = { rate: 88.5, years: 1.5, show: true, bank: { living: 30000, paid: 0, other: 5 }, more: 1 };
const withExtra = (t, o) => scalar(`select public.cost_sheet_save(p_token => $1, p_id => $2, p_name => 'Diploma', p_place => '',
  p_client => $3, p_money => 'AUD', p_lines => $4, p_office => $5${"extra" in o ? ", p_extra => $6" : ""})`,
  [t, o.id ?? null, o.client ?? "Wren Hale", JSON.stringify(lines), o.office ?? false, ...("extra" in o ? [JSON.stringify(o.extra)] : [])]);
const sheet = (r) => r.sheets.find((s) => s.id === r.saved);
c = await withExtra("t2", { extra });
const own = c.saved;
assert.deepEqual(sheet(c).extra, { rate: 88.5, years: 1.5, show: true, bank: { living: 30000, paid: 0 } });
// An older app saves over it without them: they stay. Cleared, they go.
assert.equal(sheet(await withExtra("t2", { id: own })).extra.rate, 88.5);
assert.equal(sheet(await withExtra("t2", { id: own, extra: {} })).extra, undefined);
for (const bad of [[], { rate: 0 }, { rate: "9" }, { years: -1 }, { bank: { living: -5 } }]) {
  await fails(withExtra("t2", { extra: bad }), "bad_costs");
}
// A course for everyone: its length, not one client's rate.
c = await withExtra("t3", { office: true, extra });
assert.deepEqual(sheet(c).extra, { years: 1.5 });
await call("cost_sheet_delete", "t3", c.saved);
await call("cost_sheet_delete", "t2", own);

// ---- Run again; and nobody reads any of it straight.
await db.exec(sql);
// (Its older save comes back beside the new one: the newer file goes last.)
await db.exec(extras);
assert.deepEqual((await call("cost_sheets", "t5")).figures, c.figures);
assert.equal((await call("cost_sheets", "t5")).sheets.length, 1);
for (const t of ["office_forms", "office_form_files", "cost_sheets", "cost_figures", "message_templates"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', 'private.${t}', 'select')`), false, t);
  assert.equal(await scalar("select relrowsecurity from pg_class where oid = $1::regclass", [`private.${t}`]), true, t);
}
const open = (await db.query(`select n.nspname || '.' || p.proname as f, has_function_privilege('anon', p.oid, 'execute') as may
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' or p.proname ~ '^(keeps|tidy|office|cost|message)'`)).rows;
for (const { f, may } of open) assert.equal(may, f.startsWith("public."), f);
for (const f of ["public.message_template_save", "public.cost_sheet_save"]) {
  assert.equal(open.filter((o) => o.f === f).length, 1, "one, with older apps' parts");
}
console.log("tools: ok");
