import { wholeDatabase } from "./whole_database.mjs";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Home by job (20270219090000), on the office's whole database made from
// nothing, with made-up people: clients by step, and what waits in the
// tables, each only for who may see it.
const db = await wholeDatabase();
const rows = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await rows(q, p))[0] ?? {})[0];
const refused = (q, p, what) => assert.rejects(db.query(q, p), (e) => e.message.includes(what) || assert.fail(`${e.message}, not ${what}`));

const dep = async (name) => (await one("select id::int from public.departments where lower(name) = lower($1)", [name]))
  ?? one("insert into public.departments (name) values ($1) returning id::int", [name]);
const care = await dep("Compliance Department");
const money = await dep("Sacco & Welfare");
await db.query(`insert into private.app_users (username, full_name, role, hash, must_change, report_access, department_id)
  select n, initcap(n) || ' Vale', r, extensions.crypt('a long password', extensions.gen_salt('bf', 4)), false, a, d
    from (values ('ada', 'admin', 'employee', null), ('cleo', 'team', 'employee', $1::bigint), ('hope', 'team', 'head', $1),
      ('dan', 'team', 'employee', $2)) v(n, r, a, d)`, [care, money]);
const token = {};
for (const r of await rows("select username, id from private.app_users")) token[r.username] = await one("select private.new_user_token($1, true)", [r.id]);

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
async function put(t, cells) {
  const rec = `rec${String(++n).padStart(14, "0")}`;
  const json = {};
  for (const [col, v] of Object.entries(cells)) {
    const f = fields[t][col];
    json[f.id] = f.options.choices ? f.options.choices.find((c) => c.name === v)?.id ?? assert.fail(v) : v;
  }
  const version = await one("update private.grid_versions set version = version + 1 where table_id = $1 returning version::int", [t]);
  await db.query("insert into private.grid_rows (table_id, rec, cells, version, position) values ($1, $2, $3, $4, $5)", [t, rec, json, version, n]);
  return rec;
}
const S = await make("STUDENT TRACKER", "tblk9FZLXnbDFImTw", [["Student Name", "text"], ["POC", "choice", choice(["Cleo", "Dan"])],
  ["Status", "choice", choice(["Ongoing", "On hold", "Visa denied", "Withdrawn"])], ["Application date", "date"], ["Offer letter received", "date"]]);
const V = await make("Compliance and Verification Tracker", "tblVerify", [["Student Name", "text"],
  ["Verification status", "choice", choice(["Pending", "In Progress", "Verified", "Issue Arising"])]]);
const B = await make("COMBINED BANK STATEMENT TRACKER", "tblCombined", [["Student's Name", "text"],
  ["Status", "choice", choice(["Todo", "Funds Returned", "Refund in progress"])], ["Date of Maturity", "date"]]);
for (const m of ["20270218090000_client_file", "20270219090000_home_by_job"]) {
  await db.exec(readFileSync("supabase/migrations/" + m + ".sql", "utf8"));
}
await db.query("insert into private.grid_access (table_id, everyone, level) values ($1, true, 2), ($2, true, 2), ($3, true, 1)", [V, B, S]);

const day = async (k) => one("select to_char((now() at time zone 'Africa/Nairobi')::date + $1::int, 'YYYY-MM-DD')", [k]);
await put(S, { "Student Name": "Zuri Odhiambo", POC: "Cleo", "Application date": "2026-03-02" });
await put(S, { "Student Name": "Mosi Tembo", POC: "Cleo", "Application date": "2026-01-05" });
await put(S, { "Student Name": "Lulu Adede", POC: "Cleo", "Application date": "2026-01-02", "Offer letter received": "2026-02-02" });
await put(S, { "Student Name": "Tara Bello", POC: "Cleo", Status: "Withdrawn", "Application date": "2026-01-02" });
await put(S, { "Student Name": "Neema Sanga", POC: "Dan", Status: "Visa denied" });
await put(V, { "Student Name": "Zuri Odhiambo", "Verification status": "Pending" });
await put(V, { "Student Name": "Mosi Tembo", "Verification status": "Issue Arising" });
await put(V, { "Student Name": "Lulu Adede", "Verification status": "Verified" });
await put(V, { "Student Name": "Kofi Anan Mba" });
await put(B, { "Student's Name": "Zuri Odhiambo", "Date of Maturity": await day(0) });
await put(B, { "Student's Name": "Mosi Tembo", "Date of Maturity": await day(30), Status: "Todo" });
await put(B, { "Student's Name": "Lulu Adede", "Date of Maturity": await day(31) });
await put(B, { "Student's Name": "Tara Bello", "Date of Maturity": await day(-3), Status: "Funds Returned" });
await put(B, { "Student's Name": "Neema Sanga", "Date of Maturity": await day(-3) });
await put(B, { "Student's Name": "Kofi Anan Mba", Status: "Refund in progress", "Date of Maturity": await day(5) });
await one("select private.clients_run()");

// ---- Clients by step --------------------------------------------------------------------------
const clients = (who, scope = null) => one("select public.home_clients($1, $2)", [token[who], scope]);
assert.deepEqual(await clients("cleo"), { scope: "mine", scopes: ["mine"], steps: { applied: 2, offer: 1 }, refused: 0 }, "a withdrawn one isn't on the way");
assert.deepEqual((await clients("dan")), { scope: "mine", scopes: ["mine"], steps: { decision: 0 }, refused: 1 });
assert.deepEqual((await clients("hope")).scope, "team", "a head without clients of their own");
assert.equal((await clients("hope")).steps.applied, 2);
const all = await clients("ada");
assert.deepEqual([all.scope, all.scopes, all.refused], ["all", ["mine", "all"], 1]);
await refused("select public.home_clients($1, 'all')", [token.cleo], "not_allowed");
await refused("select public.home_clients($1, 'team')", [token.dan], "not_allowed");
await refused("select public.home_clients_at($1, 'all', 'applied')", [token.cleo], "not_allowed");
await refused("select public.home_clients_at($1, null, 'applied')", [token.cleo], "not_allowed");
const at = (who, scope, step) => one("select public.home_clients_at($1, $2, $3)", [token[who], scope, step]);
const waiting = await at("cleo", "mine", "applied");
assert.deepEqual(waiting.map((w) => w.name), ["Mosi Tembo", "Zuri Odhiambo"], "the longest waiting first");
assert.ok(waiting.every((w) => w.student && w.contact === null));
assert.equal((await at("hope", "team", "applied"))[0].contact, "Cleo Vale");
assert.deepEqual((await at("ada", "all", "refused")).map((w) => w.name), ["Neema Sanga"]);

// ---- What waits in the tables -------------------------------------------------------------------
const work = async (who) => Object.fromEntries((await one("select public.home_work($1)", [token[who]])).map((j) => [j.key, j.n]));
assert.deepEqual(await work("cleo"), { checks: 1, issues: 1 }, "only the tables there are");
assert.deepEqual(await work("dan"), { maturing: 2, returns: 1, refunds: 1 });
assert.deepEqual(Object.keys(await work("ada")).sort(), ["checks", "issues", "maturing", "refunds", "returns"]);
const list = await one("select public.home_work_list($1, 'maturing')", [token.dan]);
assert.deepEqual(list.map((r) => r.name), ["Zuri Odhiambo", "Mosi Tembo"]);
assert.ok(list[0].cells.some((c) => c[0] === "Date of Maturity"));
assert.deepEqual(await one("select public.home_work_list($1, 'maturing')", [token.cleo]), [], "another department's");
// A renamed choice, and a renamed column, still count.
await db.query("update private.grid_fields set name = 'State', options = replace(options::text, 'Pending', 'To be checked')::jsonb where table_id = $1 and name = 'Verification status'", [V]);
assert.deepEqual(await work("cleo"), { checks: 1, issues: 1 });
// A column they may not see isn't counted by; nor a table they can't open.
await db.query("update private.grid_fields set sensitive = true where table_id = $1 and name = 'State'", [V]);
assert.deepEqual(await work("cleo"), {});
await db.query("delete from private.grid_access where table_id = $1", [B]);
assert.deepEqual(await work("dan"), {});
assert.equal((await work("ada")).refunds, 1);
// ---- Late offers ------------------------------------------------------------------------------------
const told = async () => (await rows("select u.username, n.title, n.body, n.link from public.report_notifications n join private.app_users u on u.id = n.user_id where n.kind = 'offer_wait' order by n.id")).map((r) => Object.values(r));
await one("select private.offers_wait_run('2026-01-12')");
await one("select private.offers_wait_run('2026-01-12')");
assert.deepEqual(await told(), [], "a week is not yet late");
await one("select private.offers_wait_run('2026-01-13')");
await one("select private.offers_wait_run('2026-01-14')");
assert.deepEqual(await told(), [["cleo", "An offer letter is late", "Mosi Tembo applied over 7 days ago.", "sahub://page/applications"]], "said once");
await one("select private.offers_wait_run('2026-03-16')");
assert.deepEqual((await told())[1].slice(1, 3), ["2 offer letters are late", "Mosi Tembo and Zuri Odhiambo applied over 7 days ago."], "all of them on Mondays");
console.log("home by job: ok");
