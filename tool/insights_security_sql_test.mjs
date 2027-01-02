import { wholeDatabase } from "./whole_database.mjs";
import assert from "node:assert/strict";

// Insights and security (20270217090000), on the office's whole database made
// from nothing: alerts, who opened what, how much is read, devices, the
// check-up, someone leaving and the Monday summary. Admins only.
const db = await wholeDatabase();
const rows = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await rows(q, p))[0] ?? {})[0];
const refused = (q, p, what) => assert.rejects(db.query(q, p), (e) => e.message.includes(what) || assert.fail(`${e.message}, not ${what}`));

await db.exec(`insert into private.app_users (username, full_name, role, hash, must_change)
  select n, initcap(n), r, extensions.crypt('a long password', extensions.gen_salt('bf', 4)), false
    from (values ('ada', 'admin'), ('ben', 'admin'), ('cleo', 'team'), ('dan', 'team')) v(n, r)`);
const id = Object.fromEntries((await rows("select username, id::int as id from private.app_users")).map((r) => [r.username, r.id]));
const device = (key) => db.query("select set_config('request.headers', $1, false)",
  [JSON.stringify({ "x-sahub-device": key.padEnd(40, "x"), "x-sahub-version": "4.0.0" })]);
const signIn = async (who) => {
  await device(who);
  const t = await one("select private.new_user_token($1, true)", [id[who]]);
  await db.query("insert into private.sign_in_log (user_id, ok) values ($1, true)", [id[who]]);
  await db.query("select public.user_session_touch($1, $2)", [t, `Windows PC · ${who.toUpperCase()}-PC`]);
  return t;
};
const told = async (kind) => (await rows(
  "select user_id::int as u, title from public.report_notifications where kind = $1 order by id", [kind]));

// ---- Alerts -------------------------------------------------------------------------
// The two admins above are new ones: each was told of the other.
assert.deepEqual((await told("security_alert")).map((r) => r.title).sort(), ["Ada is an admin now", "Ben is an admin now"].sort());
await db.exec("delete from public.report_notifications; delete from private.security_events");
const cleo = await signIn("cleo");
const dan = await signIn("dan");
await device("ada");
const ada = await signIn("ada");
assert.equal((await told("security_alert")).length, 0, "a first device is nothing unusual");
await device("cleo2");
const cleo2 = await one("select private.new_user_token($1, true)", [id.cleo]);
await db.query("insert into private.sign_in_log (user_id, ok) values ($1, true)", [id.cleo]);
await db.query("select public.user_session_touch($1, 'Android phone · NEW')", [cleo2]);
assert.deepEqual((await told("security_alert")).map((r) => [r.u, r.title]),
  [[id.ada, "Cleo signed in on a new device"], [id.ben, "Cleo signed in on a new device"]]);
for (let i = 0; i < 7; i++) await db.query("insert into private.sign_in_log (user_id, ok) values ($1, false)", [id.dan]);
assert.equal((await told("security_alert")).filter((r) => r.title === "Many wrong passwords for Dan").length, 2, "once for each admin");
await db.query(`insert into private.user_codes (user_id, on_at, secret) values ($1, now(), '\\x00')`, [id.ben]);
await db.query("update private.user_codes set locked_until = now() + interval '1 minute' where user_id = $1", [id.ben]);
assert.deepEqual((await told("security_alert")).filter((r) => r.title.startsWith("Wrong codes")).map((r) => r.u), [id.ada],
  "the one it is about isn't told");

// ---- Who opened what ------------------------------------------------------------------
await device("cleo");
const table = await one("insert into private.grid_tables (name) values ('Visas') returning id::int");
await refused("select public.grid_read($1, $2)", [cleo, table], "");
const note = (t, kind, what, lines = 0) => db.query("select public.opened_note($1, $2, $3, $4)", [t, kind, what, lines]);
await note(cleo, "table", `${table}`);
assert.equal(await one("select count(*)::int from private.opened_log"), 0, "a table one can't see isn't opened");
await db.query("insert into private.grid_access (table_id, user_id, level) values ($1, $2, 1)", [table, id.cleo]);
await note(cleo, "table", `${table}`);
await note(cleo, "table", `${table}`);
await note(cleo, "client", "recNOBODY");
await note(cleo, "anything", "x");
await note(cleo, "table", "1; drop table private.students");
await note(cleo, "export", "Revenue\n December", 1200);
await refused("select public.opened_list($1)", [cleo], "not_allowed");
await device("ada");
const list = async (...p) => (await one("select public.opened_list($1, $2, $3, $4)", [ada, ...p, null, null, null].slice(0, 4))).rows;
const all = await list();
assert.deepEqual(all.map((r) => [r.who, r.kind, r.name, r.times, r.lines]).sort(),
  [["Cleo", "export", "Revenue December", 1, 1200], ["Cleo", "table", "Visas", 2, 0]]);
assert.equal(all[0].device, "Windows PC · CLEO-PC");
assert.deepEqual((await list(id.dan)).length, 0);
assert.deepEqual((await list(id.cleo, "table")).map((r) => r.name), ["Visas"]);
assert.deepEqual((await list(null, null, "REVEN")).map((r) => r.kind), ["export"]);
assert.ok((await told("security_alert")).some((r) => r.title === "Cleo saved a very large list"));

// ---- How much is read ---------------------------------------------------------------------
await device("cleo");
await db.query("insert into private.grid_versions (table_id, version) values ($1, 3) on conflict do nothing", [table]);
const read = (since, stamp) => one("select public.grid_read($1, $2, $3, $4)", [cleo, table, since ?? null, stamp ?? null]);
const got = await read();
assert.equal(got.full, true);
await read(got.version, got.stamp);
const counted = () => one("select coalesce(sum(n), 0)::int from private.read_counts where user_id = $1", [id.cleo]);
assert.equal(await counted(), 1, "only the changes isn't the whole table");
await db.exec("update private.read_counts set n = 149");
await read();
assert.ok((await told("security_alert")).some((r) => r.title === "Cleo is fetching an unusual amount"));
await db.exec("update private.read_counts set n = 600");
await refused("select public.grid_read($1, $2)", [cleo, table], "too_much_read");
await db.exec("update private.read_counts set hour = hour - interval '1 hour'");
await read();

// ---- Devices ---------------------------------------------------------------------------------
await db.query("select public.device_facts($1, $2)", [cleo, JSON.stringify({
  platform: "windows", system: "Windows 11 Pro", model: "<b>Desk</b>", processor: "Some CPU @ 2.40GHz", cores: 4,
  memory_mb: 8123, screen: "1920 × 1080", version: "4.0.0", start_ms: 9000, app_mb: 210, app_peak_mb: 300, late_frames: "x" })]);
await refused("select public.devices_list($1)", [cleo], "not_allowed");
await device("ada");
const devices = await one("select public.devices_list($1)", [ada]);
const hers = devices.find((d) => d.who === "Cleo" && d.platform);
assert.deepEqual([hers.memory_mb, hers.cores, hers.start_ms, hers.late_frames, hers.model, hers.signed_in, hers.screen],
  [8123, 4, 9000, null, "bDesk/b", true, "1920 × 1080"]);

// ---- The check-up --------------------------------------------------------------------------------
await db.query(`insert into private.grid_fields (table_id, name, type, sensitive)
  values ($1, 'Passport number', 'text', false), ($1, 'Bank', 'text', true), ($1, 'Spinning', 'text', false)`, [table]);
await refused("select public.security_overview($1)", [dan], "");
const look = await one("select public.security_overview($1)", [ada]);
const check = Object.fromEntries(look.checks.map((c) => [c.key, c]));
assert.deepEqual([check.authenticator.state, check.authenticator.n, check.authenticator.names], ["bad", 1, ["Ada"]]);
assert.deepEqual([check.recovery.names, check.admins.state, check.activity_log.state, check.backup.state],
  [["Ben"], "good", "good", "bad"]);
assert.deepEqual(check.private_columns.names, ["Visas › Passport number"]);
assert.equal(look.unseen, look.events.length);
await db.query("select public.security_seen($1, $2)", [ada, look.events[0].id]);
assert.equal(await one("select public.security_unseen($1)", [ada]), look.unseen - 1);
await db.query("select public.security_seen($1, $2, true)", [ada, look.events[0].id]);
assert.equal(await one("select public.security_unseen($1)", [ada]), 0);

// ---- Someone leaves --------------------------------------------------------------------------------
// (The password is asked again for it: safer_sign_in tests how.)
assert.equal(await one("select count(*)::int from private.confirm_actions where name = 'admin_leaver'"), 1);
await refused("select public.admin_leaver($1, $2)", [ada, id.ada], "own_account");
await refused("select public.admin_leaver($1, 9999)", [ada], "unknown_user");
assert.deepEqual(await one("select public.admin_leaver($1, $2)", [ada, id.cleo]), { sign_ins: 2, devices: 2 });
await device("cleo");
await refused("select public.user_notify_prefs($1)", [cleo], "not_signed_in");
assert.equal(await one("select count(*)::int from private.opened_log where user_id = $1", [id.cleo]), 2, "what they did is kept");
assert.equal(await one("select count(*)::int from private.device_facts"), 0);

// ---- The figures and Mondays ---------------------------------------------------------------------------
await device("ada");
await db.exec(`update private.usage_settings set on_since = now() - interval '60 days';
  insert into private.usage_daily (day, who, role, platform, kind, name, uses, seconds)
    select private.usage_today() - d, w, r, p, k, case k when 'page' then 'tasks' else '' end, 2, case k when 'page' then 600 else 0 end
      from (values ('a', 'Adviser', 'windows'), ('b', 'Adviser', 'android')) v(w, r, p), (values ('open'), ('page')) z(k),
           generate_series(0, 9) d where w = 'a' or d < 3`);
const more = await one("select public.usage_more($1, 30)", [ada]);
assert.deepEqual(more.roles, [["Adviser", 2, 26, 7800]]);
assert.deepEqual(more.platforms, [["windows", 1, 20, 6000], ["android", 1, 6, 1800]]);
assert.deepEqual(more.regular, [[3, 1], [10, 1]]);
assert.deepEqual([more.now, more.versions], [0, []]);
assert.equal((await one("select public.usage_more($1, 30, null, 'android')", [ada])).roles[0][1], 1);
await db.exec("select private.week_summary_run(); select private.week_summary_run()");
const weeks = await one("select public.week_summaries($1)", [ada]);
assert.equal(weeks.length, 1);
assert.ok(weeks[0].body.people >= 1);
assert.equal((await told("app_week")).length, 2, "each admin once");
await db.exec("select private.insights_tidy()");
await device("dan");
for (const f of ["devices_list", "security_overview", "security_unseen", "usage_more", "week_summaries"]) {
  await refused(`select public.${f}($1)`, [dan], "not_allowed");
}
console.log("insights and security: ok");
