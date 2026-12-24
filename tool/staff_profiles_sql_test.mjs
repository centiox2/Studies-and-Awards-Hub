import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Staff profiles and the welcome checklist on their own: the tables and
// helpers they use are stand-ins here (the rest of the schema is tested
// elsewhere). Checks who may read and change a profile, what's refused,
// photos (size and kind), that the activity summary only has tasks the
// viewer may see, and the checklist (started by choosing a password,
// ticked, put away, and the admin's view of it).
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
-- The activity log's trigger (20261112090000): notes which rows changed.
create table private.audit_seen(table_name text, op text);
create function private.audit_row() returns trigger language plpgsql as $$
begin
  insert into private.audit_seen values (tg_table_name, tg_op);
  return null;
end $$;
create table public.departments(id bigint primary key, name text);
create table private.app_users(
  id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true,
  must_change boolean not null default false,
  report_access text default 'employee', department_id bigint,
  pages text[], last_sign_in timestamptz,
  created_at timestamptz not null default now());
create table private.admin_tokens(user_id bigint, last_seen timestamptz);
-- A token is "t" and the account's id; a temporary password's sign-in or a
-- switched-off account is refused, as by the real one.
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare uid bigint;
begin
  select id into uid from private.app_users
   where id = substr(p_token, 2)::bigint and active and not must_change;
  if uid is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return uid;
end $$;
create function private.check_token(p_token text) returns void language plpgsql as $$
begin
  if not exists (select 1 from private.app_users
                  where id = substr(p_token, 2)::bigint and active and role = 'admin') then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
end $$;
create table public.activity_reports(id bigint primary key, user_id bigint,
  department_id bigint, description text, status text default 'to_do',
  due_date date, updated_at timestamptz default now());
-- Stand-in: your own tasks, an admin's all, a head's their department's.
create function private.can_see_task(p_user bigint, r public.activity_reports)
returns boolean language sql as $$
  select r.user_id = p_user or exists (
    select 1 from private.app_users u where u.id = p_user
       and (u.role = 'admin'
            or (u.report_access = 'head' and u.department_id = r.department_id)))
$$;
insert into public.departments values (1, 'Australia'), (2, 'Canada');
insert into private.app_users(id, username, full_name, role, report_access, department_id, pages, must_change, last_sign_in) values
  (1, 'mary', 'Mary Wanjiru', 'team', 'employee', 1, null, false, now() - interval '2 days'),
  (2, 'otis', 'Otis Kamau', 'team', 'employee', 2, null, false, null),
  (3, 'hana', 'Hana Head', 'team', 'head', 1, null, false, null),
  (4, 'ada', 'Ada Admin', 'admin', 'manager', null, null, false, null),
  (5, 'nell', 'Nell Nopage', 'team', 'employee', 1, '{students}', false, null),
  (6, 'newbie', 'Nia New', 'team', 'employee', 1, null, true, null);
insert into private.admin_tokens values (1, now() - interval '1 hour'), (1, null);
insert into public.activity_reports(id, user_id, department_id, description, status, updated_at) values
  (1, 1, 1, 'Call Jane', 'to_do', now() - interval '3 days'),
  (2, 1, 1, 'Visa docs', 'in_progress', now() - interval '1 day'),
  (3, 1, 1, 'Finished one', 'done', now()),
  (4, 1, 2, 'Canada help', 'blocked', now() - interval '2 hours');
`);
await db.exec(
  readFileSync("supabase/migrations/20270106110000_staff_profiles.sql", "utf8"),
);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = async (sql, args, code) => {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.match(e.message, new RegExp(code));
    return true;
  });
};
const save = (token, user, title, phone, email, start = null) =>
  scalar(
    "select public.staff_profile_save($1, $2, $3, $4, $5, $6::date)",
    [token, user, title, phone, email, start],
  );

// An empty profile reads fine: name and department from the account.
let p = await scalar("select public.staff_profile('t2', 1)");
assert.equal(p.full_name, "Mary Wanjiru");
assert.equal(p.department, "Australia");
assert.equal(p.job_title, "");
assert.equal(p.photo_version, null);
assert.equal(p.can_edit, false);
assert.equal(p.can_edit_start, false);
assert.ok(p.last_active, "a device of hers checked in");
assert.ok(new Date(p.last_active) > new Date(Date.now() - 2 * 3600e3), "the later of sign-in and check-in");
assert.equal((await scalar("select public.staff_profile('t1', 2)")).last_active, null);

// The person changes their own work basics; they come back cleaned.
p = await save("t1", 1, "  Senior   counsellor ", " +254 712 345 678 ", " Mary@Example.COM ");
assert.equal(p.job_title, "Senior counsellor");
assert.equal(p.phone, "+254 712 345 678");
assert.equal(p.work_email, "mary@example.com");
assert.equal(p.can_edit, true);
// Someone else can't; an admin can, the start date too.
await fails("select public.staff_profile_save('t2', 1, 'x', '', '', null)", [], "not_allowed");
await fails("select public.staff_profile_save('t3', 1, 'x', '', '', null)", [], "not_allowed");
p = await save("t4", 1, "Senior counsellor", "+254 712 345 678", "mary@example.com", "2024-03-01");
assert.equal(p.start_date, "2024-03-01");
assert.equal(p.can_edit_start, true);
// Only an admin changes the start date; leaving it as it is is fine.
await fails(
  "select public.staff_profile_save('t1', 1, 'x', '', '', '2025-01-01')", [], "start_date_admin_only");
await fails(
  "select public.staff_profile_save('t1', 1, 'x', '', '', null)", [], "start_date_admin_only");
p = await save("t1", 1, "Counsellor", "0712 345678", "", "2024-03-01");
assert.equal(p.job_title, "Counsellor");
assert.equal(p.start_date, "2024-03-01");
await fails("select public.staff_profile_save('t1', 99, 'x', '', '', null)", [], "not_found");

// What's refused.
await fails("select public.staff_profile_save('t2', 2, repeat('x', 81), '', '', null)", [], "title_too_long");
for (const bad of ["12345", "call me", "+254 712 345 678 999 999 9", "07-12-ab"]) {
  await fails("select public.staff_profile_save('t2', 2, '', $1, '', null)", [bad], "bad_phone");
}
for (const bad of ["mary", "mary@", "@x.com", "a b@x.com", "mary@example", "mary@x.c"]) {
  await fails("select public.staff_profile_save('t2', 2, '', '', $1, null)", [bad], "bad_email");
}
await fails("select public.staff_profile_save('t4', 2, '', '', '', '1970-01-01')", [], "bad_start_date");
await fails("select public.staff_profile_save('t4', 2, '', '', '', current_date + 400)", [], "bad_start_date");
// A temporary password's sign-in, a switched-off account: refused.
await fails("select public.staff_profile('t6', 1)", [], "not_signed_in");
await fails("select public.staff_directory('t6')", [], "not_signed_in");

// Photos: a small JPEG, their own or by an admin.
const jpeg = (size) => {
  const b = Buffer.alloc(size, 0x42);
  b[0] = 0xff; b[1] = 0xd8; b[2] = 0xff;
  b[size - 2] = 0xff; b[size - 1] = 0xd9;
  return b.toString("base64");
};
let v = await scalar("select public.staff_photo_set('t1', 1, $1)", [jpeg(4000)]);
assert.equal(v.version, 1);
v = await scalar("select public.staff_photo_set('t4', 1, $1)", [jpeg(5000)]);
assert.equal(v.version, 2, "a new photo is a new version");
await fails("select public.staff_photo_set('t2', 1, $1)", [jpeg(4000)], "not_allowed");
await fails("select public.staff_photo_set('t1', 1, $1)", [jpeg(65537)], "photo_too_big");
await fails("select public.staff_photo_set('t1', 1, repeat('A', 90001))", [], "photo_too_big");
await fails("select public.staff_photo_set('t1', 1, 'not base64!!')", [], "bad_photo");
await fails(
  "select public.staff_photo_set('t1', 1, $1)",
  [Buffer.from("\x89PNG" + "x".repeat(200)).toString("base64")], "bad_photo");
await fails("select public.staff_photo_set('t1', 1, $1)", [jpeg(50)], "bad_photo");
// Anyone signed in reads it, whole.
const photo = await scalar("select public.staff_photo('t2', 1)");
assert.equal(photo.version, 2);
assert.equal(Buffer.from(photo.photo, "base64").length, 5000);
assert.equal(await scalar("select public.staff_photo('t2', 2)"), null);
// The largest allowed goes in.
assert.equal((await scalar("select public.staff_photo_set('t2', 2, $1)", [jpeg(65536)])).version, 1);
// Removed: no version.
assert.deepEqual(await scalar("select public.staff_photo_set('t2', 2, null)"), { version: null });
assert.equal(await scalar("select public.staff_photo('t1', 2)"), null);

// The directory: everyone active, by name, with their photo's version.
await db.exec("update private.app_users set active = false where id = 2");
const dir = await scalar("select public.staff_directory('t1')");
assert.deepEqual(dir.map((d) => d.id), [4, 3, 1, 5, 6]);
const mary = dir.find((d) => d.id === 1);
assert.equal(mary.photo_version, 2);
assert.equal(mary.job_title, "Counsellor");
assert.equal(dir.find((d) => d.id === 3).head, true);
assert.equal(dir.find((d) => d.id === 4).department, null);
await db.exec("update private.app_users set active = true where id = 2");

// The activity summary: only the tasks the viewer may see.
p = await scalar("select public.staff_profile('t1', 1)");
assert.equal(p.open_tasks, 3);
assert.deepEqual(p.recent_tasks.map((t) => t.id), [3, 4, 2, 1]);
p = await scalar("select public.staff_profile('t3', 1)"); // Australia's head
assert.equal(p.open_tasks, 2, "not the Canada one");
assert.deepEqual(p.recent_tasks.map((t) => t.id), [3, 2, 1]);
p = await scalar("select public.staff_profile('t2', 1)"); // a colleague
assert.equal(p.open_tasks, 0);
assert.deepEqual(p.recent_tasks, []);
p = await scalar("select public.staff_profile('t5', 1)"); // no Daily reports
assert.equal(p.open_tasks, null);
assert.equal(p.recent_tasks, null);
p = await scalar("select public.staff_profile('t4', 1)"); // the admin
assert.equal(p.open_tasks, 3);
// The latest five at most.
await db.exec(`insert into public.activity_reports(id, user_id, department_id, description)
  select g, 1, 1, 'Task ' || g from generate_series(10, 16) g`);
assert.equal((await scalar("select public.staff_profile('t1', 1)")).recent_tasks.length, 5);

// The welcome checklist starts when a new person chooses their password.
let o = await scalar("select public.onboarding_status('t1')");
assert.equal(o.started, false);
await db.exec("update private.app_users set must_change = false where id = 6");
o = await scalar("select public.onboarding_status('t6')");
assert.equal(o.started, true);
assert.equal(o.done, 0);
assert.equal(o.total, 4);
// A password reset and a new choice don't start it afresh.
await db.exec("update private.app_users set must_change = true where id = 6");
await db.exec("update private.app_users set must_change = false where id = 6");
assert.equal(await scalar("select count(*)::int from private.staff_onboarding where user_id = 6"), 1);
// Someone long here whose password was reset gets no welcome.
await db.exec("update private.app_users set created_at = now() - interval '2 years', must_change = true where id = 5");
await db.exec("update private.app_users set must_change = false where id = 5");
assert.equal(await scalar("select count(*)::int from private.staff_onboarding where user_id = 5"), 0);
// Steps tick; marking one twice keeps the first time.
o = await scalar("select public.onboarding_mark('t6', 'tour')");
assert.equal(o.tour, true);
const first = await scalar("select tour_at::text from private.staff_onboarding where user_id = 6");
await scalar("select public.onboarding_mark('t6', 'tour')");
assert.equal(await scalar("select tour_at::text from private.staff_onboarding where user_id = 6"), first);
o = await scalar("select public.onboarding_mark('t6', 'notifications')");
assert.equal(o.done, 2);
// The profile step: a photo and a phone number.
await save("t6", 6, "", "0712 000111", "");
assert.equal((await scalar("select public.onboarding_status('t6')")).profile, false);
await scalar("select public.staff_photo_set('t6', 6, $1)", [jpeg(3000)]);
o = await scalar("select public.onboarding_status('t6')");
assert.equal(o.profile, true);
assert.equal(o.done, 3);
await fails("select public.onboarding_mark('t6', 'profile')", [], "bad_step");
await fails("select public.onboarding_mark('t6', null)", [], "bad_step");
// "Finish later" puts it away.
o = await scalar("select public.onboarding_mark('t6', 'dismiss')");
assert.equal(o.dismissed, true);
// Someone who opens it themselves starts it.
o = await scalar("select public.onboarding_mark('t1', 'start')");
assert.equal(o.started, true);
assert.equal(o.dismissed, false);

// Admins see everyone's progress; nobody else does.
const all = await scalar("select public.admin_onboarding_progress('t4')");
assert.deepEqual(all.map((x) => x.user_id), [1, 2, 3, 4, 5, 6]);
assert.equal(all.find((x) => x.user_id === 6).done, 3);
assert.equal(all.find((x) => x.user_id === 2).started, false);
await fails("select public.admin_onboarding_progress('t3')", [], "not_signed_in");

// Only the app's own calls reach them; the tables stay private.
for (const [fn, args] of [
  ["public.staff_directory", "text"],
  ["public.staff_profile", "text, bigint"],
  ["public.staff_profile_save", "text, bigint, text, text, text, date"],
  ["public.staff_photo", "text, bigint"],
  ["public.staff_photo_set", "text, bigint, text"],
  ["public.onboarding_status", "text"],
  ["public.onboarding_mark", "text, text"],
  ["public.admin_onboarding_progress", "text"],
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}(${args})', 'execute')`), true, fn);
}
for (const fn of [
  "private.staff_is_admin(bigint)",
  "private.staff_sees_tasks(bigint)",
  "private.staff_editor(text, bigint)",
  "private.staff_profile_json(bigint, bigint)",
  "private.staff_onboarding_json(bigint)",
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}', 'execute')`), false, fn);
}
for (const t of ["staff_profiles", "staff_photos", "staff_onboarding"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', 'private.${t}', 'select')`), false, t);
  assert.equal(await scalar(`select relrowsecurity from pg_class where oid = 'private.${t}'::regclass`), true, t);
}

// The activity log saw the changes.
const logged = (await db.query("select distinct table_name from private.audit_seen")).rows.map((r) => r.table_name);
assert.ok(logged.includes("staff_profiles"), "staff_profiles is logged");
assert.ok(!logged.includes("staff_photos"), "photos are not logged");

// Removed and added again: never a version a device may still have kept.
await db.exec(
  readFileSync("supabase/migrations/20270113090400_staff_photo_version.sql", "utf8"),
);
v = await scalar("select public.staff_photo_set('t1', 1, $1)", [jpeg(4000)]);
const before = v.version;
assert.ok(before > 2, "a photo already there goes on from its version");
v = await scalar("select public.staff_photo_set('t1', 1, $1)", [jpeg(4100)]);
assert.ok(v.version > before);
await scalar("select public.staff_photo_set('t2', 2, $1)", [jpeg(4000)]);
await scalar("select public.staff_photo_set('t2', 2, null)");
v = await scalar("select public.staff_photo_set('t2', 2, $1)", [jpeg(5000)]);
assert.ok(v.version > 1000, "not 1 again");
assert.equal(await scalar("select has_function_privilege('anon', 'public.staff_photo_set(text, bigint, text)', 'execute')"), true);

console.log("staff profiles SQL test passed");
