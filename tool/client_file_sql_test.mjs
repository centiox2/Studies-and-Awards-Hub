import { wholeDatabase } from "./whole_database.mjs";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// One client file (20270218090000), on the office's whole database made from
// nothing, with made-up people: who is who, what is asked first, taking it
// apart again, the path from enquiry to departure, and who sees what.
const db = await wholeDatabase();
const rows = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await rows(q, p))[0] ?? {})[0];
const refused = (q, p, what) => assert.rejects(db.query(q, p), (e) => e.message.includes(what) || assert.fail(`${e.message}, not ${what}`));

// ---- Names ------------------------------------------------------------------------------
const words = (n) => one("select private.client_words($1)", [n]);
assert.deepEqual(await words("  ODHIAMBO, Zuri  "), ["odhiambo", "zuri"]);
assert.deepEqual(await words("Dr. Zoë N’gara (UK)"), ["ngara", "zoe"]);
for (const two of ["Zuri Odhiambo / Lito Odhiambo", "Zuri and Lito Odhiambo", "Zuri Odhiambo\nLito Odhiambo", "", "..."]) {
  assert.deepEqual(await words(two), [], `"${two}" isn't one person`);
}
const near = async (a, b) => one("select private.client_near(private.client_words($1), private.client_words($2))", [a, b]);
assert.equal(await near("Zuri Odhiambo", "odhiambo zuri"), "same");
assert.equal(await near("Zuri Odhiambo", "Zuri Odhiembo"), "spelling");
assert.equal(await near("Zuri Achieng Odhiambo", "Zuri Odhiambo"), "short");
assert.equal(await near("Zuri A. Odhiambo", "Zuri Achieng Odhiambo"), "short");
assert.equal(await near("Zuri Odhi ambo", "Zuri Odhiambo"), "spaces");
assert.equal(await near("Zuri Odhiambo", "Lito Odhiambo"), null, "a family isn't one person");
assert.equal(await near("Jane Odhiambo", "John Odhiambo"), null);
assert.equal(await near("Zuri", "Zuri Odhiambo"), null);
assert.deepEqual(await one("select private.client_phones('+254 700 111 222 or 0711-333-444, room 12')"), ["700111222", "711333444"]);

// ---- The office's tables, as they're called ------------------------------------------------
await db.exec(`insert into private.app_users (username, full_name, role, hash, must_change, report_access)
  select n, initcap(n) || ' Vale', r, extensions.crypt('a long password', extensions.gen_salt('bf', 4)), false, a
    from (values ('ada', 'admin', 'employee'), ('cleo', 'team', 'employee'), ('dan', 'team', 'employee'), ('hope', 'team', 'head')) v(n, r, a)`);
const id = Object.fromEntries((await rows("select username, id::int as id from private.app_users")).map((r) => [r.username, r.id]));
const token = {};
for (const who of Object.keys(id)) token[who] = await one("select private.new_user_token($1, true)", [id[who]]);
const dep = await one("insert into public.departments (name) values ('Counselors') returning id::int").catch(async () =>
  one("insert into public.departments (id, name) values (9001, 'Counselors') returning id::int"));
await db.query("update private.app_users set department_id = $1 where username in ('cleo', 'hope')", [dep]);

const fields = {};
const choice = (names) => ({ choices: names.map((name, i) => ({ id: `c${i}`, name })) });
async function make(name, airtable, columns) {
  const t = await one("insert into private.grid_tables (name, airtable_id) values ($1, $2) returning id::int", [name, airtable]);
  await db.query("insert into private.grid_versions (table_id) values ($1) on conflict do nothing", [t]);
  fields[t] = {};
  for (const [i, [col, type, options = {}]] of columns.entries()) {
    fields[t][col] = { options, id: await one(
      "insert into private.grid_fields (table_id, name, type, options, position) values ($1, $2, $3, $4, $5) returning id::int",
      [t, col, type, options, i]) };
  }
  return t;
}
let n = 0;
async function put(t, cells, rec) {
  const isNew = !rec;
  rec ??= `rec${String(++n).padStart(14, "0")}`;
  const json = {};
  for (const [col, v] of Object.entries(cells)) {
    const f = fields[t][col];
    json[f.id] = f.options.choices ? f.options.choices.find((c) => c.name === v)?.id ?? assert.fail(v) : v;
  }
  const version = await one("update private.grid_versions set version = version + 1 where table_id = $1 returning version::int", [t]);
  if (isNew) await db.query("insert into private.grid_rows (table_id, rec, cells, version, position) values ($1, $2, $3, $4, $5)", [t, rec, json, version, n]);
  else await db.query("update private.grid_rows set cells = cells || $3, version = $4 where table_id = $1 and rec = $2", [t, rec, json, version]);
  return rec;
}
const statuses = choice(["Ongoing", "On hold", "Visa granted", "Visa denied", "Visa relodge", "Withdrawn", "Waiting for offer letter"]);
const S = await make("STUDENT TRACKER", "tblk9FZLXnbDFImTw", [["Student Name", "text"], ["POC", "choice", choice(["Cleo", "Dan"])],
  ["Status", "choice", statuses], ["Application date", "date"], ["Offer letter received", "date"], ["Fee payment", "date"],
  ["COE date", "date"], ["Visa lodge date", "date"]]);
const A = await make("Applications Tracker", "tblApplications", [["Student name", "text"], ["Country", "choice", choice(["UK", "Australia", "newzealand "])],
  ["Status", "choice", choice(["Awaiting offer letter", "COE  ISSUED/DONE-PROCEED TO VISA", "Withdrawn"])], ["App submitted date", "date"],
  ["Offer letter received date", "date"], ["COE /CAS issue date", "date"]]);
const O = await make("Student onboarding tracker", "tblOnboarding", [["Student Name", "text"], ["Student Phone number", "phone"], ["Student email", "email"], ["Date and time", "datetime"]]);
const W = await make("BANK STATEMENT TRACKER", "tblWelfare", [["Name of Student", "text"], ["Name of Sponsor/ Parent", "text"], ["Status", "choice", choice(["Done"])]]);
// The columns are found by name, as on the day it is applied.
await db.exec(readFileSync("supabase/migrations/20270218090000_client_file.sql", "utf8"));
assert.equal(await one("select count(*)::int from private.client_columns c join private.grid_fields f on f.id = c.field_id where f.name ilike '%sponsor%'"), 0);
await db.query("insert into private.grid_access (table_id, everyone, level) values ($1, true, 2), ($2, true, 2), ($3, true, 1)", [S, A, O]);
const run = () => one("select private.clients_run()");
const clientOf = (t, rec) => one("select client_id::int from private.client_records where table_id = $1 and rec = $2", [t, rec]);
const pairs = () => rows("select a::int, b::int, state, why from private.client_pairs order by a, b");

// ---- Linked by itself, or asked ----------------------------------------------------------------
const zuri = await put(S, { "Student Name": "Zuri Odhiambo", POC: "Cleo", Status: "Ongoing" });
const zuriA = await put(A, { "Student name": "ODHIAMBO  Zuri", Country: "Australia", Status: "Awaiting offer letter", "App submitted date": "2026-03-02" });
const zuriW = await put(W, { "Name of Student": "Zuri Odhiambo", "Name of Sponsor/ Parent": "Lito Odhiambo", Status: "Done" });
const close = await put(A, { "Student name": "Zuri Odhiembo", Country: "UK" });
const family = await put(W, { "Name of Student": "Lito Odhiambo" });
const alone = await put(A, { "Student name": "Zuri" });
assert.equal(await run(), 6);
assert.equal(await run(), 0, "nothing changed: nothing is read");
const c1 = await clientOf(S, zuri);
assert.equal(await clientOf(A, zuriA), c1);
assert.equal(await clientOf(W, zuriW), c1);
assert.notEqual(await clientOf(A, close), c1);
assert.notEqual(await clientOf(W, family), c1, "the one who pays isn't the client");
assert.equal(await clientOf(A, alone), undefined, "one name is too little");
assert.deepEqual((await pairs()).map((p) => p.why), ["spelling"]);
assert.equal(await one("select contact_id::int from private.clients where id = $1", [c1]), id.cleo);

// ---- Who is asked, and what they're shown ------------------------------------------------------
const ask = (who) => one("select public.client_questions($1)", [token[who]]);
assert.equal((await ask("cleo")).length, 1, "who looks after them");
assert.equal((await ask("hope")).length, 1, "their head");
assert.equal((await ask("ada")).length, 1, "admins");
assert.equal((await ask("dan")).length, 0);
const q = (await ask("cleo"))[0];
assert.ok(!JSON.stringify(q).includes("BANK STATEMENT"), "nothing out of a table one can't open");
assert.ok(JSON.stringify((await ask("ada"))[0]).includes("BANK STATEMENT"));
await refused("select public.client_answer($1, $2, $3, 'same')", [token.dan, q.a, q.b], "not_allowed");
await refused("select public.client_answer($1, $2, $3, 'maybe')", [token.cleo, q.a, q.b], "bad_answer");
const said = await one("select public.client_answer($1, $2, $3, 'same')", [token.cleo, q.a, q.b]);
assert.equal(said.client, c1);
assert.equal(await clientOf(A, close), c1);
assert.equal((await pairs()).length, 0);
// The other spelling is known now.
const again = await put(W, { "Name of Student": "zuri odhiembo" });
await run();
assert.equal(await clientOf(W, again), c1);
// And back.
await refused("select public.client_undo($1, $2)", [token.dan, said.merge], "not_allowed");
await one("select public.client_undo($1, $2)", [token.cleo, said.merge]);
assert.notEqual(await clientOf(A, close), c1);
assert.equal((await pairs()).length, 1, "asked again");
await refused("select public.client_undo($1, $2)", [token.cleo, said.merge], "not_allowed");
const p2 = (await pairs())[0];
await one("select public.client_answer($1, $2, $3, 'different')", [token.hope, p2.a, p2.b]);
assert.equal((await ask("ada")).length, 0, "never again");

// ---- Something speaks against it ------------------------------------------------------------------
const m1 = await put(O, { "Student Name": "Mosi Tembo", "Student Phone number": "0700 111 222", "Date and time": "2026-01-10T21:30:00.000Z" });
const m2 = await put(O, { "Student Name": "Mosi Tembo", "Student Phone number": "+254 722 333 444" });
const m3 = await put(O, { "Student Name": "Mosi Tembo", "Student Phone number": "254700111222" });
await run();
assert.notEqual(await clientOf(O, m1), await clientOf(O, m2), "the same name, another telephone");
assert.equal(await clientOf(O, m3), await clientOf(O, m1));
assert.equal((await pairs()).filter((p) => p.why === "same" && p.state === "ask").length, 1);

// ---- A record that is someone else's ---------------------------------------------------------------
await refused("select public.client_apart($1, $2, $3)", [token.dan, A, zuriA], "not_allowed");
const apart = await one("select public.client_apart($1, $2, $3)", [token.cleo, A, zuriA]);
assert.notEqual(apart.client, c1);
await put(A, { Status: "Withdrawn" }, zuriA);
await run();
assert.equal(await clientOf(A, zuriA), apart.client, "what was said stays");
await one("select public.client_answer($1, $2, $3, 'same')", [token.ada, apart.client, c1]);
assert.equal(await clientOf(A, zuriA), c1);

// ---- Renamed, and deleted ----------------------------------------------------------------------------
await put(W, { "Name of Student": "Neema Sanga" }, family);
await run();
assert.equal(await one("select name from private.clients where id = $1", [await clientOf(W, family)]), "Neema Sanga");
assert.equal(await one("select count(*)::int from private.clients where name = 'Lito Odhiambo'"), 0, "no client without a record");
await db.query("update private.grid_versions set version = version + 1 where table_id = $1", [W]);
await db.query("update private.grid_rows set deleted_at = now(), version = (select version from private.grid_versions where table_id = $1) where table_id = $1 and rec = $2", [W, family]);
await run();
assert.equal(await clientOf(W, family), undefined);

// ---- The path ---------------------------------------------------------------------------------------------
const path = async (t, rec, who = "ada") => (await one("select public.client_file($1, $2, $3)", [token[who], t, rec])).path;
const short = (p, k = -1) => p.attempts.at(k).steps.map((s) => `${s.step}:${s.state}${s.on ? `:${s.on}` : ""}`).join(" ");
await put(A, { Status: "Awaiting offer letter" }, zuriA);
await put(S, { "Application date": "2026-03-05" }, zuri);
await run();
let p = await path(S, zuri);
assert.equal(short(p), "enquiry:done applied:done:2026-03-02 offer:now fees:next coe:next lodged:next decision:next departed:next");
assert.equal(p.country, "Australia");
assert.equal(p.attempts[0].steps[1].from.length, 2, "two tables, two dates: both are said");
await put(S, { "Offer letter received": "2026-04-01", "COE date": "2026-06-10", "Visa lodge date": "2026-07-01" }, zuri);
await run();
p = await path(S, zuri);
assert.match(short(p), /fees:done coe:done:2026-06-10 lodged:done:2026-07-01 decision:now/, "a later step: the one before is done, without a date");
await put(S, { Status: "Visa denied" }, zuri);
await run();
p = await path(S, zuri);
assert.equal(p.outcome, "refused");
assert.match(short(p), /decision:done departed:next/);
await put(S, { Status: "Visa relodge" }, zuri);
await run();
p = await path(S, zuri);
assert.equal(p.attempts.length, 2);
assert.equal(p.attempts[0].outcome, "refused");
assert.match(short(p, 0), /coe:done:2026-06-10 lodged:done:2026-07-01 decision:done/);
assert.equal(short(p), "lodged:now decision:next departed:next");
await put(S, { Status: "Visa granted" }, zuri);
await run();
p = await path(S, zuri);
assert.equal(p.outcome, "granted");
assert.match(short(p), /decision:done departed:now/);
assert.equal(await one("select step || ':' || outcome from private.clients where id = $1", [c1]), "decision:granted");
await put(S, { Status: "On hold" }, zuri);
await run();
assert.equal((await path(S, zuri)).beside, "hold");
// An evening in London is the next day in Nairobi.
assert.equal((await path(O, m1)).attempts[0].steps[0].on, "2026-01-11");
// Another country is another path.
const lulu = await put(S, { "Student Name": "Lulu Adede", POC: "Dan", Status: "Ongoing" });
await put(A, { "Student name": "Lulu Adede", Country: "UK", "App submitted date": "2026-02-01", "Offer letter received date": "2026-03-01" });
await put(A, { "Student name": "Lulu Adede", Country: "newzealand ", "App submitted date": "2026-01-01" });
await run();
p = await path(S, lulu);
assert.equal(p.country, "UK");
assert.deepEqual(p.others, ["New Zealand"]);
assert.match(short(p), /applied:done:2026-02-01 offer:done:2026-03-01 fees:now/);
// Nothing on the way: no path.
const tara = await put(S, { "Student Name": "Tara Bello", Status: "Ongoing" });
await run();
assert.equal(await path(S, tara), null);

// ---- Put together for who asks -------------------------------------------------------------------------
await refused("select public.client_file($1, $2, $3)", [token.cleo, W, zuriW], "not_allowed");
const seen = await one("select public.client_of_student($1, $2)", [token.cleo, zuri]);
assert.equal(seen.client, c1);
assert.ok(seen.mine);
assert.ok(!JSON.stringify(seen).includes("BANK"), "no table one can't open");
await db.query("update private.grid_fields set sensitive = true where table_id = $1 and name = 'COE date'", [S]);
assert.ok(!JSON.stringify(await one("select public.client_of_student($1, $2)", [token.cleo, zuri])).includes("2026-06-10"), "nor a column");
assert.ok(JSON.stringify(await one("select public.client_of_student($1, $2)", [token.ada, zuri])).includes("2026-06-10"));
assert.equal((await one("select public.client_of_student($1, $2)", [token.dan, zuri])).mine, false);

// ---- Which column means what ------------------------------------------------------------------------------
await refused("select public.client_columns_list($1)", [token.cleo], "");
await refused("select public.client_column_set($1, $2, 'name')", [token.cleo, fields[W]["Name of Sponsor/ Parent"].id], "");
const list = await one("select public.client_columns_list($1)", [token.ada]);
assert.equal(list.find((t) => t.t === S).columns.find((c) => c.name === "COE date").means, "coe");
await db.query("select public.client_column_set($1, $2, null)", [token.ada, fields[S]["COE date"].id]);
await run();
assert.match(short((await path(S, zuri)), 0), /coe:done lodged/);

// ---- Quick enough -----------------------------------------------------------------------------------------------
const first = ["Aba", "Bem", "Cira", "Deka", "Elu", "Fara", "Gano", "Hela", "Imka", "Jora", "Kesi", "Lumo", "Mera", "Nilo", "Oba", "Pira"];
for (let i = 0; i < 1500; i++) await put(A, { "Student name": `${first[i % 16]}${String.fromCharCode(97 + (i % 23))} ${first[(i * 7) % 16]}${String.fromCharCode(97 + (i % 19))}wa` });
const began = Date.now();
await run();
const took = Date.now() - began;
console.log(`1500 new records in ${took} ms`);
assert.ok(took < 30000);
console.log("client file: ok");
