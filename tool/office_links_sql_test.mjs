import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// 20270211100000_office_links.sql: who adds and changes the office's links,
// what isn't a link, and that it runs twice.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated;
create schema private;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create table private.app_users(id bigint primary key, full_name text, keeps boolean);
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from private.app_users where id = substr(p_token, 2)::bigint;
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
create function private.keeps_office(p bigint) returns boolean language sql stable as $$
  select coalesce((select keeps from private.app_users where id = p), false) $$;
create function private.tidy_line(p_text text) returns text language sql immutable as $$
  select btrim(regexp_replace(coalesce(p_text, ''), '\\s+', ' ', 'g')) $$;
insert into private.app_users values (1, 'Amina Wanjiku', true), (2, 'Wren Hale', false), (3, 'Ellis Ndegwa', false);
`);
const sql = readFileSync("supabase/migrations/20270211100000_office_links.sql", "utf8");
await db.exec(sql);
const call = async (name, ...args) =>
  Object.values((await db.query(`select public.${name}(${args.map((_, i) => `$${i + 1}`).join(", ")})`, args)).rows[0])[0];
const fails = (p, why) => assert.rejects(p, (e) => e.message.includes(why) || assert.fail(`${e.message} ≠ ${why}`));
const save = (t, link, o = {}) =>
  call("office_link_save", t, o.id ?? null, o.name ?? "Visa portal", o.topic ?? "", o.note ?? "", link);

await fails(call("office_links", "t9"), "not_signed_in");
await fails(save("t9", "https://example.com"), "not_signed_in");
for (const bad of ["", "example.com", "javascript:alert(1)", "https://", "https://a b", "https://bank.example@elsewhere.example",
  "https://example.com/" + "x".repeat(1000)]) await fails(save("t2", bad), "bad_link");
await fails(save("t2", "https://example.com", { name: " " }), "link_name_required");
await fails(save("t2", "https://example.com", { name: "x".repeat(81) }), "link_name_too_long");
await fails(save("t2", "https://example.com", { topic: "x".repeat(41) }), "topic_too_long");
await fails(save("t2", "https://example.com", { note: "x".repeat(301) }), "link_note_too_long");

// Anyone adds one, for everyone.
let l = await save("t2", " https://example.com/visa?to=a@b ", { name: " Visa   portal ", topic: " Germany ", note: "Needs a passport\r\n" });
const id = l.links[0].id;
assert.deepEqual(l.links, [{ id, name: "Visa portal", topic: "Germany", note: "Needs a passport",
  link: "https://example.com/visa?to=a@b", by: "Wren Hale", may_edit: true }]);
assert.equal((await call("office_links", "t3")).links[0].may_edit, false);
assert.equal((await call("office_links", "t1")).links[0].may_edit, true);
// Not twice.
await save("t3", "https://example.com/book/", { name: "Biometrics" });
await fails(save("t2", "https://example.com/book"), "link_there");
await fails(save("t2", "https://example.com/book", { id }), "link_there");

// Changed and deleted by whoever added it, or who keeps the office's.
await fails(save("t3", "https://example.com/other", { id }), "not_allowed");
await fails(call("office_link_delete", "t3", id), "not_allowed");
await fails(save("t1", "https://example.com/z", { id: 999 }), "unknown_link");
l = await save("t2", "https://example.com/visa?to=a@b", { id, name: "The portal" });
assert.deepEqual([l.links.length, l.links[1].name, l.links[1].topic], [2, "The portal", ""]);
l = await save("t1", "https://example.com/new", { id, name: "The portal" });
assert.deepEqual([l.links[1].link, l.links[1].by], ["https://example.com/new", "Wren Hale"]);
// Whoever added it left: it stays, and nobody takes it for their own.
await db.exec("delete from private.app_users where id = 2");
l = await call("office_links", "t3");
assert.deepEqual([l.links[1].by, l.links[1].may_edit], [null, false]);
await fails(call("office_link_delete", "t3", id), "not_allowed");
assert.equal((await call("office_link_delete", "t1", id)).links.length, 1);
assert.equal((await call("office_link_delete", "t3", id)).links.length, 1, "deleted already");

await db.exec(sql);
assert.equal((await call("office_links", "t3")).links.length, 1);
const rights = (await db.query(`select has_table_privilege('anon', 'private.office_links', 'select') t,
  has_function_privilege('anon', 'private.office_links_json(bigint)', 'execute') p,
  has_function_privilege('anon', 'public.office_links(text)', 'execute') o`)).rows[0];
assert.deepEqual(rights, { t: false, p: false, o: true });
console.log("office links: ok");
