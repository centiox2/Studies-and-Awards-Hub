import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// sync_read_changed on its own: sync_read and the sign-in checks are
// stand-ins here (what a sign-in may see is sync_read's job, tested with
// the rest of the schema); this checks the groups, fingerprints and mark.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create schema private;
create table public.sync_ping(id int primary key, at timestamptz);
insert into public.sync_ping values (1, '2027-01-03 09:00+00');
create table public.fake(name text primary key, rows jsonb);
create function private.token_role(p_token text) returns text language plpgsql as $$
begin
  if p_token <> 'good' then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return 'admin';
end $$;
create function private.token_pages(p_token text) returns text[] language sql as $$select null::text[]$$;
create function private.token_sees_money(p_token text) returns boolean language sql as $$select true$$;
create function public.sync_read(p_token text) returns jsonb language plpgsql as $$
begin
  perform private.token_role(p_token);
  return (select jsonb_object_agg(name, rows) from public.fake);
end $$;
insert into public.fake values
 ('staff', '[{"id":1,"name":"Ann"}]'), ('weeks', '[]'), ('work_days', '[]'),
 ('client_counts', '[]'), ('staff_day_off', '[]'), ('day_notes', '[]'),
 ('count_changes', '[]'), ('app_settings', '[{"key":"target","value":"5"}]'),
 ('revenue_entries', '[]'), ('revenue_changes', '[]'),
 ('applications', '[{"id":7,"student":"Brian"}]'),
 ('application_imports', '[]'),
 ('application_changes', '[{"id":1,"field":"status"},{"id":2,"field":"rto"}]');
`);
await db.exec(
  readFileSync("supabase/migrations/20270103090000_sync_read_changed.sql", "utf8"),
);

const read = async (mark, have) =>
  (await db.query("select public.sync_read_changed('good', $1, $2) as a", [
    mark,
    have,
  ])).rows[0].a;
const tables = (a) => Object.keys(a.data).sort();
const all = [
  "app_settings", "application_changes", "application_imports",
  "applications", "client_counts", "count_changes", "day_notes",
  "revenue_changes", "revenue_entries", "staff", "staff_day_off", "weeks",
  "work_days",
];

// A first download (nothing held): everything, and every group's print.
const first = await read(null, {});
assert.deepEqual(tables(first), all);
assert.deepEqual(Object.keys(first.groups).sort(),
  ["applications", "revenue", "settings", "tracker"]);
assert.equal(first.partial, false);
assert.deepEqual(first.data.application_changes.length, 2);

// Same mark: nothing at all.
const same = await read(first.mark, first.groups);
assert.equal(same.unchanged, true);

// Something changed (new mark), but in the tracker only: the tracker's
// tables come, the applications' history doesn't.
await db.exec(`
update public.sync_ping set at = '2027-01-03 09:05+00';
update public.fake set rows = '[{"id":1,"name":"Ann"},{"id":2,"name":"Ben"}]' where name = 'staff';
`);
const tracker = await read(first.mark, first.groups);
assert.notEqual(tracker.mark, first.mark);
assert.deepEqual(tables(tracker), [
  "client_counts", "count_changes", "day_notes", "staff", "staff_day_off",
  "weeks", "work_days",
]);
assert.equal(tracker.partial, true);
assert.equal(tracker.data.staff.length, 2);
assert.equal(tracker.groups.applications, first.groups.applications);
assert.notEqual(tracker.groups.tracker, first.groups.tracker);

// A history row changed in place (not only added): the group comes again.
await db.exec(`
update public.sync_ping set at = '2027-01-03 09:10+00';
update public.fake set rows = '[{"id":1,"field":"status"},{"id":2,"field":"country"}]'
 where name = 'application_changes';
`);
const apps = await read(tracker.mark, tracker.groups);
assert.deepEqual(tables(apps),
  ["application_changes", "application_imports", "applications"]);

// A print the device doesn't hold (or a made-up one): that group comes.
const odd = await read(null, { ...apps.groups, revenue: "nonsense" });
assert.deepEqual(tables(odd), ["revenue_changes", "revenue_entries"]);

// Everything emptied online: the groups that had rows come (empty), and
// the answer says the whole workspace is empty.
assert.equal(apps.empty, false);
await db.exec(`
update public.sync_ping set at = '2027-01-03 09:15+00';
update public.fake set rows = '[]';
`);
const cleared = await read(apps.mark, apps.groups);
assert.equal(cleared.empty, true);
assert.ok(tables(cleared).includes("application_changes"));
assert.ok(cleared.data.application_changes.length === 0);
assert.ok(!tables(cleared).includes("revenue_entries"), "was empty already");

// A bad sign-in is refused, as by sync_read.
await assert.rejects(
  db.query("select public.sync_read_changed('bad', null, '{}')"),
  /not_signed_in/,
);

// The publishable key may call it (the token decides the rest).
const granted = (await db.query(
  "select has_function_privilege('anon', 'public.sync_read_changed(text,text,jsonb)', 'execute') as g",
)).rows[0].g;
assert.equal(granted, true);

console.log("sync_read_changed: ok");
