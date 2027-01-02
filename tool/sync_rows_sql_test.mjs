import { wholeDatabase } from "./whole_database.mjs";
import assert from "node:assert/strict";

// sync_read_rows, on the office's whole database made from nothing: a device
// that asks by the row, again and again, always ends up with exactly what
// sync_read gives the same sign-in, and gets no more rows than it needs.
const db = await wholeDatabase();
const rows = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await rows(q, p))[0])[0];

// (Its checks on the rows themselves are tested elsewhere.)
await db.exec(`
insert into private.app_users (username, full_name, role, hash, must_change, pages, sees_transactions) values
  ('ada', 'Ada', 'admin', 'x', false, null, false),
  ('dora', 'Dora', 'director', 'x', false, null, false),
  ('cleo', 'Cleo', 'team', 'x', false, null, false),
  ('mona', 'Mona', 'team', 'x', false, null, true),
  ('ben', 'Ben', 'team', 'x', false, '{news}', false);
insert into public.staff (id, name, active, display_order, created_at)
  select i, 'Person ' || i, 1, i, '2027-01-01' from generate_series(1, 6) i;
insert into public.weeks (id, start_date, end_date, created_at, updated_at, show_zeros)
  select i, ('2026-06-01'::date + 7 * i)::text, ('2026-06-05'::date + 7 * i)::text, 'x', 'x', 1 from generate_series(1, 20) i;
insert into public.work_days (id, week_id, date, weekday)
  select w * 10 + d, w, ('2026-06-01'::date + 7 * w + d)::text, d + 1 from generate_series(1, 20) w, generate_series(0, 4) d;
insert into public.client_counts (id, day_id, staff_id, new_clients, existing_clients, updated_at)
  select row_number() over (), d.id, s.id, 1, 2, 'x' from public.work_days d, public.staff s;
insert into public.staff_day_off (id, day_id, staff_id) select id, id, 1 from public.work_days where weekday = 2;
insert into public.day_notes (day_id, note, updated_at) select id, 'note ' || id, 'x' from public.work_days where weekday = 1;
insert into public.app_settings (key, value) values ('target', '5'), ('currency', 'KES');
insert into public.count_changes (id, day_id, staff_id, old_new, old_existing, new_new, new_existing, changed_at)
  select i, 10, 1, 0, 0, i, i, 'x' from generate_series(1, 90) i;
insert into public.revenue_entries (id, date, amount_cents, note, created_at, updated_at)
  select i, '2026-07-01', i * 100, 'pay ' || i, 'x', 'x' from generate_series(1, 300) i;
insert into public.revenue_changes (id, entry_id, action, amount_cents, date, note, device, changed_at)
  select i, i, 'added', i * 100, '2026-07-01', '', '', 'x' from generate_series(1, 300) i;
insert into public.applications (id, app_key, student, rto, country, status, assignee, todo, follow_up, position, updated_at)
  select i, 'a' || i, 'Student ' || i, '', '', 'Offer', '', '', '', i, 'x' from generate_series(1, 700) i;
insert into public.application_imports (id, imported_at, file_name, total, added, changed, removed, device)
  select i, 'x', 'f', 1, 1, 0, 0, '' from generate_series(1, 40) i;
insert into public.application_changes (id, import_id, app_key, student, field, old_value, new_value, changed_at)
  select i, 1 + i % 40, 'a' || (1 + i % 700), 'S', 'status', 'a', 'b', 'x' from generate_series(1, 5000) i;
`);
const keys = { day_notes: "day_id", app_settings: "key" };
const block = (k, n) => (typeof k === "number" ? String(k % n) : "0");

/** A device of someone's, which asks by the row. */
class Device {
  constructor(token) {
    this.token = token;
    this.mark = null;
    this.have = {};
    this.tables = {};
  }
  async pull() {
    const a = await one("select public.sync_read_rows($1, $2, $3)", [this.token, this.mark, this.have]);
    this.mark = a.mark;
    this.came = 0;
    if (a.unchanged) return a;
    for (const [t, { n, h, rows }] of Object.entries(a.tables)) {
      const was = this.have[t]?.n === n ? this.have[t].h : {};
      const pk = keys[t] ?? "id";
      const at = new Map((this.tables[t] ?? [])
        .filter((r) => was[block(r[pk], n)] !== undefined && was[block(r[pk], n)] === h[block(r[pk], n)])
        .map((r) => [r[pk], r]));
      for (const r of rows) {
        assert.ok(!at.has(r[pk]), `${t}: a row it had already`);
        at.set(r[pk], r);
      }
      this.came += rows.length;
      this.tables[t] = [...at.values()];
      this.have[t] = { n, h };
    }
    return a;
  }
  /** What it holds is what sync_read gives this sign-in. */
  async same(what) {
    const all = await one("select public.sync_read($1)", [this.token]);
    assert.deepEqual(Object.keys(this.tables).sort(), Object.keys(all).sort(), what);
    for (const [t, rows] of Object.entries(all)) {
      const pk = keys[t] ?? "id";
      const by = (a, b) => (a[pk] < b[pk] ? -1 : 1);
      assert.deepEqual([...this.tables[t]].sort(by), [...rows].sort(by), `${what}: ${t}`);
    }
  }
}
const devices = {};
for (const who of ["ada", "dora", "cleo", "mona", "ben"]) {
  const token = await one("select private.new_user_token((select id from private.app_users where username = $1), true)", [who]);
  const d = (devices[who] = new Device(token));
  const first = await d.pull();
  assert.equal(first.empty, false);
  await d.same(`${who}, the first time`);
}
assert.ok(devices.ada.tables.revenue_changes.length === 300);
assert.equal(devices.cleo.tables.revenue_entries.length, 0, "staff see no payments");
assert.equal(devices.mona.tables.revenue_entries.length, 300, "one who may see them does");
assert.equal(devices.mona.tables.revenue_changes.length, 0, "but not who changed them");
assert.equal(devices.ben.tables.applications.length, 0);

// The mark is the one sync_read_changed gives: an app that goes from one way
// to the other doesn't download what it has.
const ada = devices.ada;
const other = await one("select public.sync_read_changed($1, $2, '{}')", [ada.token, ada.mark]);
assert.equal(other.unchanged, true);

let minute = 0;
const edit = async (sql) => {
  await db.exec(sql);
  // (now() stands still inside one statement only; here it must go on.)
  await db.exec(`update public.sync_ping set at = now() + interval '${++minute} minutes' where id = 1`);
};
const all = async (what, most) => {
  for (const [who, d] of Object.entries(devices)) {
    await d.pull();
    await d.same(`${who}, ${what}`);
    assert.ok(d.came <= most, `${who}, ${what}: ${d.came} rows came`);
  }
};

assert.equal((await ada.pull()).unchanged, true);
await edit("select 1");
await all("nothing really changed", 0);
await edit(`update public.applications set todo = 'call' where id = 12;
  insert into public.application_changes (id, import_id, app_key, student, field, old_value, new_value, changed_at)
  values (9001, 1, 'a12', 'S', 'todo', '', 'call', 'x')`);
await all("one application edited", 60);
await edit("update public.client_counts set new_clients = 9 where id = 77");
await all("one number typed in", 10);
await edit("delete from public.revenue_entries where id in (5, 6); insert into public.staff_day_off values (5000, 10, 3)");
await all("a payment gone, a day off", 20);
await edit("delete from public.application_changes where id % 256 = 3");
await all("a whole block gone", 20);
await edit("delete from public.weeks where id = 4");
await all("a week gone, with its days", 200);
await edit("update public.app_settings set value = '7' where key = 'target'; delete from public.day_notes");
await all("a setting, and no notes left", 2);
// What someone may see changes.
await edit("update private.app_users set sees_transactions = not sees_transactions where username in ('mona', 'cleo')");
await all("who sees payments", 400);
assert.equal(devices.mona.tables.revenue_entries.length, 0);
assert.equal(devices.cleo.tables.revenue_entries.length, 298);
await edit("update private.app_users set pages = '{news}' where username = 'cleo'");
await all("fewer pages", 400);
assert.equal(devices.cleo.tables.applications.length, 0);

// Odd things sent as what it holds: everything comes, nothing breaks.
for (const have of [null, [], 5, "x", { staff: 1 }, { staff: { n: 1, h: 5 } }, { staff: { n: 3, h: { 0: "zz" } } }]) {
  const a = await one("select public.sync_read_rows($1, null, $2)", [ada.token, JSON.stringify(have)]);
  assert.equal(a.tables.staff.rows.length, 6);
}
await assert.rejects(db.query("select public.sync_read_rows('made up', null, '{}')"), /not_signed_in/);

// Everything cleared online.
await edit("delete from public.weeks; delete from public.staff; delete from public.applications; delete from public.application_imports; delete from public.application_changes; delete from public.revenue_entries; delete from public.revenue_changes; delete from public.app_settings");
const cleared = await ada.pull();
assert.equal(cleared.empty, true);
await ada.same("all cleared");

// Taken back (the way its file says), everything that was there still is.
await db.exec("drop function public.sync_read_rows(text, text, jsonb)");
assert.equal((await one("select public.sync_read_changed($1, null, '{}')", [ada.token])).empty, true);
console.log("sync_read_rows: ok");

// ---- The scheduler's log: what worked for 3 days, what didn't for 14 --------
await db.exec(`insert into cron.job_run_details (jobid, runid, status, start_time)
  select 1, i, case when i % 2 = 0 then 'succeeded' else 'failed' end, now() - i * interval '1 day'
    from generate_series(1, 20) i`);
await db.exec("select private.housekeeping()");
assert.deepEqual((await rows("select runid::int r from cron.job_run_details where runid between 1 and 20 order by 1")).map((r) => r.r),
  [1, 2, 3, 5, 7, 9, 11, 13]);
console.log("scheduler log: ok");
