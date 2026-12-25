import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Searching every table at once (only what the person may see: tables,
// sensitive columns, deleted records; what a match is; how many more there
// are; quick enough on as many records as the office has), and whose a
// record is ("My records"), worked out from names as the Student tracker
// does. All names are made up.
const db = new PGlite();
await db.exec(`
create role anon; create role authenticated; create role service_role;
create schema private; create schema extensions;
create table private.account_roles(id bigint primary key, name text);
create table public.departments(id bigint primary key, name text);
create table private.app_users(id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true, role_id bigint, department_id bigint);
create function private.token_user(p_token text) returns bigint language plpgsql as
  $$ begin if p_token is null then raise exception 'not_signed_in'; end if; return substr(p_token, 2)::bigint; end $$;
create function private.audit_row() returns trigger language plpgsql as $$ begin return null; end $$;
create table private.airtable_config(id int primary key, base_id text);
insert into private.airtable_config values (1, 'appX');
create table private.student_contacts(name text primary key, user_id bigint);
-- One letter other, missing or more, as far as these names go.
create function extensions.levenshtein(a text, b text) returns integer language sql as $$
  select case when a = b then 0
    when length(a) = length(b) and (select count(*) from generate_series(1, length(a)) i
      where substr(a, i, 1) <> substr(b, i, 1)) = 1 then 1
    when exists (select 1 from generate_series(1, greatest(length(a), length(b))) i
      where overlay(a placing '' from i for 1) = b or overlay(b placing '' from i for 1) = a) then 1
    else 9 end $$;
insert into private.app_users(id, full_name, role) values
  (1, 'Ada Kern', 'admin'), (2, 'Ellis Moss', 'team'), (3, 'Tori Lane', 'team'),
  (4, 'Devon Reed', 'director'), (5, 'Jem Hart', 'team'), (6, 'Jem Stone', 'team');
`);
// The Student tracker's own way with names.
const take = (file, name) => {
  const all = readFileSync(`supabase/migrations/${file}.sql`, "utf8");
  const at = all.indexOf(`create or replace function private.${name}`);
  const body = all.indexOf("$$", at);
  return all.slice(at, all.indexOf(";", all.indexOf("$$", body + 2)) + 1);
};
await db.exec(take("20261206150000_student_tracker", "student_contact_name"));
await db.exec(take("20270104090000_review_server_fixes", "student_contact_user"));
for (const m of ["20270108090000_grid_tables", "20270109090000_grid_practice"]) {
  await db.exec(readFileSync(`supabase/migrations/${m}.sql`, "utf8"));
}
const migration = readFileSync("supabase/migrations/20270116090000_grid_find.sql", "utf8");
await db.exec(migration);
await db.exec(migration); // Again: nothing breaks.

const scalar = async (sql, args = []) => Object.values((await db.query(sql, args)).rows[0])[0];
const call = (name, ...args) =>
  scalar(`select public.${name}(${args.map((_, i) => "$" + (i + 1)).join(", ")})`,
    args.map((a) => (a !== null && typeof a === "object" ? JSON.stringify(a) : a)));
const fails = (p, code) => assert.rejects(p, (e) => { assert.match(e.message, new RegExp(code)); return true; });
const rec = (n) => "rec" + String(n).padStart(14, "0");
const field = (table, p) => call("grid_field_save", "t1", table, p);
const nameOf = async (table) => (await call("grid_read", "t1", table)).fields[0].id;

// ---- The tables
const clients = await call("grid_table_save", "t1", { name: "Clients" });
const cName = await nameOf(clients);
const status = await field(clients, { name: "Status", type: "choice", choices: [{ name: "On hold" }, { name: "Paid" }] });
const [onHold, paid] = (await call("grid_read", "t1", clients)).fields.find((f) => f.id === status).options.choices.map((c) => c.id);
const phone = await field(clients, { name: "Phone", type: "phone" });
const email = await field(clients, { name: "Email", type: "email" });
const notes = await field(clients, { name: "Notes", type: "long_text" });
const account = await field(clients, { name: "Account number", type: "text", sensitive: true });
const day = await field(clients, { name: "Start", type: "date" });
const fee = await field(clients, { name: "Fee", type: "money" });
const poc = await field(clients, { name: "POC", type: "choice",
  choices: [{ name: "Ellis" }, { name: "Visa (Tori)" }, { name: "Jem" }, { name: "Ellis, Tori" }, { name: "Elliss" }] });
const pocs = (await call("grid_read", "t1", clients)).fields.find((f) => f.id === poc).options.choices.map((c) => c.id);
const add = (table, n, cells) => call("grid_add", "t1", table, rec(n), cells);
await add(clients, 1, { [cName]: "Quinn Vale", [status]: onHold, [phone]: "+254 712 000 001",
  [email]: "quinn@example.com", [account]: "99887766", [day]: "2026-05-04", [fee]: 125000, [poc]: pocs[0] });
await add(clients, 2, { [cName]: "Robin Quinnell", [phone]: "0712000002", [notes]: "x".repeat(300) + " asked by Quinn today " + "y".repeat(300) });
await add(clients, 3, { [cName]: "Gone Quinn" });
await call("grid_delete", "t1", clients, rec(3), true);
await add(clients, 4, { [cName]: "100% Sam_1", [status]: paid });

const loans = await call("grid_table_save", "t1", { name: "Loans" });
const lName = await nameOf(loans);
const assignee = await field(loans, { name: "Assigned to", type: "text" });
await add(loans, 11, { [lName]: "Loan of Quinn Vale", [assignee]: "Ellis Moss" });
await add(loans, 12, { [lName]: "Loan of Avery", [assignee]: "Tori / Ellis" });
await add(loans, 13, { [lName]: "Loan of Blake", [assignee]: "jem hart" });

await call("grid_access_set", "t1", clients, [{ user: 2, level: 2 }, { user: 4, level: 2 }]);

// ---- Searching
const search = async (who, q, ...more) => (await call("grid_search", who, q, ...more)).tables;
const found = async (...a) => (await search(...a)).map((t) => [t.name, t.total, t.rows.map((r) => r.name)]);
assert.deepEqual(await found("t1", "quinn"), [
  // By the name first; the deleted one isn't found.
  ["Clients", 2, ["Quinn Vale", "Robin Quinnell"]],
  ["Loans", 1, ["Loan of Quinn Vale"]],
]);
assert.deepEqual(await found("t1", "  QUINN  vale "), [
  ["Clients", 1, ["Quinn Vale"]], ["Loans", 1, ["Loan of Quinn Vale"]]]);
assert.deepEqual(await found("t2", "quinn"), [["Clients", 2, ["Quinn Vale", "Robin Quinnell"]]], "not a table that isn't theirs");
assert.deepEqual(await found("t3", "quinn"), [], "nothing without a table");
assert.deepEqual(await found("t4", "quinn"), [["Clients", 2, ["Quinn Vale", "Robin Quinnell"]]]);
await fails(search("t2", "quinn", loans), "unknown_table");
await fails(search(null, "quinn"), "not_signed_in");

// What a match is, and which field it was in.
const hits = async (who, q) => (await search(who, q)).flatMap((t) => t.rows.flatMap((r) => r.hits.map((h) => [h.name, h.text])));
assert.deepEqual(await hits("t1", "hold"), [["Status", "On hold"]]);
assert.deepEqual(await hits("t1", "quinn@"), [["Email", "quinn@example.com"]]);
for (const q of ["+254712000001", "0712000001", "254712000001"]) {
  assert.deepEqual(await hits("t2", q), [["Phone", "+254 712 000 001"]], q);
}
assert.deepEqual((await hits("t2", "0712 000 001"))[0], ["Phone", "+254 712 000 001"]);
assert.deepEqual(await hits("t2", "+254712000002"), [["Phone", "0712000002"]]);
assert.deepEqual(await hits("t2", "125,000"), [["Fee", "125000"]]);
assert.deepEqual(await hits("t2", "125000"), [["Fee", "125000"]]);
const long = (await hits("t1", "asked by"))[0][1];
assert.ok(long.length <= 162 && long.startsWith("…x") && long.endsWith("y…") && long.includes("asked by Quinn"), long);
// Two words may be in different fields.
assert.deepEqual(await hits("t1", "vale hold"), [["Name", "Quinn Vale"], ["Status", "On hold"]]);
// Not patterns, and nothing from a date, or from how cells are kept.
assert.deepEqual(await found("t1", "%"), []);
assert.deepEqual(await found("t1", "0% sam_"), [["Clients", 1, ["100% Sam_1"]]]);
assert.deepEqual(await found("t1", "2026-05"), []);
assert.deepEqual(await found("t1", onHold), []);
assert.deepEqual(await found("t1", "q"), [], "at least two letters");
assert.deepEqual(await found("t1", ""), []);
assert.deepEqual(await found("t1", null), []);

// A sensitive column: only for who manages the table.
assert.deepEqual(await hits("t1", "998877"), [["Account number", "99887766"]]);
assert.deepEqual(await hits("t2", "998877"), []);
assert.deepEqual(await hits("t2", "quinn 998877"), []);
await call("grid_access_set", "t1", clients, [{ user: 2, level: 3 }]);
assert.deepEqual(await hits("t2", "998877"), [["Account number", "99887766"]]);
await call("grid_access_set", "t1", clients, [{ user: 2, level: 2 }]);

// More of one table than of each, and a table put away.
for (let i = 20; i < 40; i++) await add(loans, i, { [lName]: `Casey ${i}` });
let [t] = await search("t1", "casey");
assert.deepEqual([t.total, t.rows.length, t.rows[0].name], [20, 5, "Casey 20"]);
[t] = await search("t1", "casey", loans, 1000);
assert.equal(t.rows.length, 20);
const copy = await call("grid_practice_make", "t1", clients);
assert.deepEqual((await found("t1", "quinn vale")).map((x) => x[0]), ["Clients", "Loans", "Practice: Clients"]);
await call("grid_practice_remove", "t1", copy);
await db.query("update private.grid_tables set archived_at = now() where id = $1", [loans]);
assert.deepEqual(await found("t1", "casey"), []);
await db.query("update private.grid_tables set archived_at = null where id = $1", [loans]);

// ---- Whose a record is
const about = (who, table) => call("grid_about", who, table);
await call("grid_access_set", "t1", clients, [2, 3, 4, 5, 6].map((user) => ({ user, level: 2 })));
await call("grid_access_set", "t1", loans, [2, 3, 5].map((user) => ({ user, level: 1 })));
const mine = async (who, table) => (await about(who, table)).mine.map((m) => [m.name, m.values.sort()]);
assert.deepEqual(await mine("t2", clients), [["POC", [pocs[0], pocs[3], pocs[4]].sort()]], "a letter out, and one of two");
assert.deepEqual(await mine("t3", clients), [["POC", [pocs[1], pocs[3]].sort()]]);
assert.deepEqual(await mine("t5", clients), [["POC", []]], "two people called Jem: neither");
assert.deepEqual(await mine("t2", loans), [["Assigned to", ["ellis moss", "tori / ellis"]]]);
assert.deepEqual(await mine("t5", loans), [["Assigned to", ["jem hart"]]], "by the whole name");
await db.query("insert into private.student_contacts values ('Jem', 6), ('Ellis', null)");
assert.deepEqual(await mine("t6", clients), [["POC", [pocs[2]]]], "matched by hand");
assert.deepEqual((await mine("t2", clients))[0][1], [pocs[4]], "by hand: nobody");
await db.query("delete from private.student_contacts");
await fails(about("t6", loans), "unknown_table");

// A people column, and one kept from the person.
const people = await db.query(`insert into private.grid_fields(table_id, name, type) values ($1, 'Team', 'people') returning id`, [loans]);
assert.deepEqual((await mine("t3", loans))[0], ["Team", ["3"]]);
await db.query("update private.grid_fields set sensitive = true where id = $1", [people.rows[0].id]);
assert.deepEqual((await mine("t3", loans)).map((m) => m[0]), ["Assigned to"]);
const says = (name, type) => scalar(
  `select private.grid_says_whose(jsonb_populate_record(null::private.grid_fields, $1))`,
  [JSON.stringify({ name, type })]);
for (const [n, type] of [["POC", "text"], ["Assignee", "choice"], ["Assigned To", "choices"], ["Contact", "text"],
  ["Counsellor", "choice"], ["Visa Officer", "text"], ["Contact Person", "text"], ["Whatever", "people"]]) {
  assert.equal(await says(n, type), true, n);
}
for (const [n, type] of [["Contact", "phone"], ["Assigned department", "choice"], ["Office", "choice"],
  ["Epoch", "text"], ["Account owner", "text"], ["Staff advance", "money"], ["Student name", "text"]]) {
  assert.equal(await says(n, type), false, n);
}
assert.deepEqual((await call("grid_about", "t1", await call("grid_table_save", "t1", { name: "Plain" }))), { mine: [], airtable: null });

// Where it is in Airtable: only while it is there.
assert.equal((await about("t2", clients)).airtable, null);
await db.query("update private.grid_tables set source = 'airtable', airtable_id = 'tblA' where id = $1", [clients]);
assert.equal((await about("t2", clients)).airtable, "appX/tblA");

// ---- As many as the office has: 33 tables, 4,500 records of 17 cells.
await db.exec(`
insert into private.grid_tables(name) select 'Big ' || i from generate_series(1, 30) i;
insert into private.grid_fields(table_id, name, type, position, options)
  select t.id, 'Field ' || i, case when i % 5 = 0 then 'choice' when i = 7 then 'long_text' else 'text' end, i,
    case when i % 5 = 0 then (select jsonb_build_object('choices', jsonb_agg(jsonb_build_object('id', 'sel' || c, 'name', 'Option ' || c)))
                                from generate_series(1, 20) c) else '{}' end
    from private.grid_tables t, generate_series(1, 17) i where t.name like 'Big %';
insert into private.grid_rows(table_id, rec, version, position, cells)
  select t.id, 'rec' || lpad(n::text, 14, '0'), 1, n,
    (select jsonb_object_agg(f.id::text, case f.type when 'choice' then 'sel' || (n % 20 + 1)
              when 'long_text' then repeat('some words about it ', 10) else 'Client ' || n || ' of ' || f.position end)
       from private.grid_fields f where f.table_id = t.id)
    from private.grid_tables t, generate_series(1, 150) n where t.name like 'Big %';
analyze private.grid_rows; analyze private.grid_fields;
`);
const cells = await scalar("select sum((select count(*) from jsonb_object_keys(cells)))::int from private.grid_rows");
assert.ok(cells > 75000, `${cells}`);
for (const q of ["client 149", "option 7", "nothing like it"]) {
  const start = performance.now();
  const all = await search("t1", q);
  const took = performance.now() - start;
  console.log(`"${q}": ${all.length} tables, ${JSON.stringify(all).length} bytes in ${took.toFixed(0)} ms`);
  assert.ok(took < 8000, `${took} ms`);
}

// A long text isn't a name, and doesn't stop the search.
assert.equal(await scalar("select private.grid_names_user(repeat('long words ', 60), 1)"), false);

// ---- Who may call what
assert.equal(await scalar(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.proname like 'grid%' and not (prosecdef and coalesce(proconfig::text, '') like '%search_path=%')`), 0);
for (const [sig, may] of [
  ["public.grid_search(text, text, bigint, int)", true], ["public.grid_about(text, bigint)", true],
  ["private.grid_person(text)", false], ["private.grid_names_user(text, bigint)", false],
  ["private.grid_mine_values(private.grid_fields, bigint)", false]]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${sig}', 'execute')`), may, sig);
}
console.log("finding records SQL test passed");
