import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Client timeline and document expiry on their own: the tables and
// helpers they use are stand-ins here (the rest of the schema is tested
// elsewhere). Checks who may list and change a client's documents, the
// "Expiring soon" list, the expiry reminders (who gets them, each step
// once, a late document only the nearest step) and the client's tasks.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create schema cron;
create table cron.job(jobname text primary key, schedule text, command text);
create function cron.schedule(n text, s text, c text) returns bigint language plpgsql as
  $$begin insert into cron.job values (n, s, c)
      on conflict (jobname) do update set schedule = s, command = c; return 1; end$$;
create function cron.unschedule(n text) returns boolean language plpgsql as
  $$begin delete from cron.job where jobname = n; return true; end$$;
create table public.departments(id bigint primary key, name text);
create table private.app_users(
  id bigint primary key, full_name text, active boolean default true,
  role text default 'team', report_access text default 'employee',
  department_id bigint, pages text[], notify_off text[] not null default '{}',
  sees_all boolean default false);
create table private.students(rec_id text primary key, name text, contact text,
  department text, done boolean default false);
-- A token is "t" and the account's id.
create function private.student_access(p_token text)
returns table (uid bigint, sees_all boolean, manages boolean) language plpgsql as $$
declare u private.app_users;
begin
  select * into u from private.app_users where id = substr(p_token, 2)::bigint and active;
  if u.id is null then raise exception 'invalid_token'; end if;
  if u.pages is not null and not ('students' = any (u.pages)) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  uid := u.id; manages := u.role = 'admin'; sees_all := u.role = 'admin' or u.sees_all;
  return next;
end $$;
create function private.student_contact_user(p_name text) returns bigint language sql as
  $$select id from private.app_users
     where lower(split_part(full_name, ' ', 1)) = lower(btrim(coalesce(p_name, '')))$$;
create function private.user_sees_all_students(p bigint) returns boolean language sql as
  $$select exists (select 1 from private.app_users
                    where id = p and active and (role = 'admin' or sees_all))$$;
create function private.may_see_student(p_uid bigint, p_rec text) returns boolean language plpgsql as
  $$begin return p_uid is not null and (private.user_sees_all_students(p_uid) or exists (
      select 1 from private.students s where s.rec_id = p_rec
        and private.student_contact_user(s.contact) = p_uid)); end$$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint, kind text, body text, dedupe text unique, student_id text);
create table public.activity_reports(id bigint primary key, user_id bigint,
  description text, reference text not null default '', status text default 'pending',
  report_date date default current_date, due_date date, visa jsonb,
  created_at timestamptz default now(), updated_at timestamptz default now());
create function private.can_see_task(p_user bigint, r public.activity_reports)
  returns boolean language sql as $$select r.user_id = p_user$$;
insert into public.departments values (1, 'Australia'), (2, 'Canada');
insert into private.app_users(id, full_name, role, report_access, department_id, pages, sees_all) values
  (1, 'Mary Wanjiru', 'team', 'employee', 1, null, false),
  (2, 'Otis Kamau', 'team', 'employee', 1, null, false),
  (3, 'Hana Head', 'team', 'head', 1, null, true),
  (4, 'Ada Admin', 'admin', 'manager', null, null, false),
  (5, 'Nell Nopage', 'team', 'employee', 1, '{dailyReports}', true),
  (6, 'Sam Seesall', 'team', 'employee', null, '{students}', true),
  -- Heads who may not see those clients: never told about them.
  (7, 'Hugh Blind', 'team', 'head', 1, null, false),
  (8, 'Carl Canhead', 'team', 'head', 2, null, false);
insert into private.students values
  ('recMary', 'Jane Client', 'Mary', 'Australia', false),
  ('recNobody', 'Ben Orphan', '', 'Australia', false),
  ('recCanada', 'Cora North', 'Unassigned', 'Canada', false),
  ('recDone', 'Old Client', 'Mary', 'Australia', true);
`);
await db.exec(
  readFileSync("supabase/migrations/20270105100000_client_timeline_expiry.sql", "utf8"),
);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = async (sql, args, code) => {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.match(e.message, new RegExp(code));
    return true;
  });
};
const today = await scalar("select ((now() at time zone 'Africa/Nairobi')::date)::text");
const day = async (n) =>
  scalar("select (($1::date) + $2::int)::text", [today, n]);
const save = (token, rec, id, kind, label, expires, note = "") =>
  scalar(
    "select public.student_document_save($1, $2, $3, $4, $5, $6::date, $7)",
    [token, rec, id, kind, label, expires, note],
  );

// The contact person adds a passport; it comes back in the list.
let list = await save("t1", "recMary", null, "passport", "ignored", await day(14), " Renew soon ");
assert.equal(list.length, 1);
assert.equal(list[0].kind, "passport");
assert.equal(list[0].label, "", "only Other keeps a name");
assert.equal(list[0].note, "Renew soon");
assert.equal(list[0].updated_by_name, "Mary Wanjiru");
const passport = list[0].id;

// Others who may not see the client can't read or change it.
await fails("select public.student_documents('t2', 'recMary')", [], "no_access");
await fails(
  "select public.student_document_save('t2', 'recMary', null, 'visa', '', current_date, '')",
  [], "no_access");
await fails("select public.student_document_delete('t2', $1)", [passport], "no_access");
// Without Student tracker among their pages: not even someone who sees all.
await fails("select public.student_documents('t5', 'recMary')", [], "no_access");
// Someone who sees every client may.
assert.equal((await scalar("select public.student_documents('t6', 'recMary')")).length, 1);
// A document of another client can't be changed through this one.
await save("t4", "recNobody", null, "visa", "", await day(5));
await fails(
  "select public.student_document_save('t4', 'recNobody', $1, 'visa', '', current_date, '')",
  [passport], "not_found");
await fails("select public.student_documents('t4', 'recMissing')", [], "not_found");

// Checks on what's saved.
await fails("select public.student_document_save('t1', 'recMary', null, 'bogus', '', current_date, '')", [], "bad_kind");
await fails("select public.student_document_save('t1', 'recMary', null, 'other', '  ', current_date, '')", [], "label_needed");
await fails("select public.student_document_save('t1', 'recMary', null, 'other', repeat('x', 61), current_date, '')", [], "label_too_long");
await fails("select public.student_document_save('t1', 'recMary', null, 'visa', '', current_date, repeat('x', 301))", [], "note_too_long");
await fails("select public.student_document_save('t1', 'recMary', null, 'visa', '', '1999-01-01', '')", [], "bad_date");
await fails("select public.student_document_save('t1', 'recMary', null, 'visa', '', null, '')", [], "bad_date");
list = await save("t1", "recMary", null, "other", "  Police   clearance ", await day(40));
assert.equal(list[1].label, "Police clearance");
assert.deepEqual(list.map((d) => d.kind), ["passport", "other"], "soonest first");

// Expiring soon: within 30 days (and expired in the last 30), for the
// clients each person may see.
await save("t1", "recMary", null, "coe", "", await day(-40));
await save("t1", "recMary", null, "offer_letter", "", await day(-3));
const mine = await scalar("select public.students_expiring('t1', 30)");
assert.deepEqual(mine.map((d) => d.kind), ["offer_letter", "passport"]);
assert.equal((await scalar("select public.students_expiring('t2', 30)")).length, 0);
assert.deepEqual(
  (await scalar("select public.students_expiring('t4', 30)")).map((d) => d.rec),
  ["recMary", "recNobody", "recMary"],
);
assert.equal((await scalar("select public.students_expiring('t1', 60)")).length, 3);
await fails("select public.students_expiring('t5', 30)", [], "no_access");

// The reminders. Mary hears about her client (14 days: the 14-day step,
// not the 30 one as well); the client with no contact person goes to the
// head of their department.
await save("t4", "recCanada", null, "visa", "", await day(0));
await save("t4", "recDone", null, "visa", "", await day(7));
assert.equal(await scalar("select private.student_documents_alert_run()"), 3);
const sent = (await db.query(
  "select user_id::int, body, student_id from public.report_notifications order by id",
)).rows;
assert.deepEqual(sent.map((n) => [n.user_id, n.student_id]), [
  [4, "recCanada"], // no contact; Canada's head may not see her: the admin
  [3, "recNobody"], // no contact: the Australia head who may see him
  [1, "recMary"],
]);
assert.match(sent[0].body, /^Visa for Cora North expires today \(/);
assert.match(sent[1].body, /^Visa for Ben Orphan expires in 5 days \(/);
assert.match(sent[2].body, /^Passport for Jane Client expires in 14 days \(/);
assert.equal(
  await scalar("select count(*)::int from public.report_notifications where kind <> 'doc_expiry'"),
  0,
);
// Run again the same day (or the next): nothing new.
assert.equal(await scalar("select private.student_documents_alert_run()"), 0);
// The earlier steps were marked done with it, not sent late.
assert.deepEqual(
  (await db.query(
    "select days from private.student_document_alerts where document_id = $1 order by days",
    [passport],
  )).rows.map((r) => r.days),
  [14, 30],
);
// A new expiry date starts again.
await save("t1", "recMary", passport, "passport", "", await day(6));
assert.equal(await scalar("select private.student_documents_alert_run()"), 1);
assert.match(
  await scalar("select body from public.report_notifications order by id desc limit 1"),
  /expires in 6 days/,
);
// Someone who turned Student tracker notifications off isn't sent them.
await db.exec("update private.app_users set notify_off = '{doc_expiry}' where id = 1");
await save("t1", "recMary", passport, "passport", "", await day(1));
assert.equal(await scalar("select private.student_documents_alert_run()"), 0);
await db.exec("update private.app_users set notify_off = '{}' where id = 1");

// Deleting: by those who may see the client; the list comes back.
list = await scalar("select public.student_document_delete('t1', $1)", [passport]);
assert.equal(list.some((d) => d.id === passport), false);
await fails("select public.student_document_delete('t1', $1)", [passport], "not_found");
assert.equal(
  await scalar("select count(*)::int from private.student_document_alerts where document_id = $1", [passport]),
  0,
  "its reminders go with it",
);

// The daily job, at 8:15 Kenya time.
assert.equal(
  await scalar("select schedule from cron.job where jobname = 'student-documents-expiry'"),
  "15 5 * * *",
);

// Tasks naming the client, that the caller can see.
await db.exec(`
insert into public.activity_reports(id, user_id, description, reference, visa, created_at) values
  (1, 1, 'Call Jane', 'Student tracker: Jane Client', null, now() - interval '2 days'),
  (2, 1, 'Visa docs', '', '{"rec": "recMary"}', now() - interval '1 day'),
  (3, 1, 'Two clients', 'Applications: Someone Else · Student tracker: Jane Client', null, now()),
  (4, 1, 'Not her', 'Student tracker: Jane Clientson', null, now()),
  (5, 2, 'Otis task', 'Student tracker: Jane Client', null, now());
`);
const tasks = await scalar("select public.student_tasks('t1', 'recMary')");
assert.deepEqual(tasks.map((t) => t.id), [3, 2, 1]);
assert.equal(tasks[1].visa, true);
assert.equal(tasks[0].user_name, "Mary Wanjiru");
await fails("select public.student_tasks('t2', 'recMary')", [], "no_access");
// Another client with the same name: only the visa task made for this
// record, not the tasks that only name her.
await db.exec("insert into private.students values ('recJane2', ' jane client ', 'Mary', 'Australia', false)");
assert.deepEqual((await scalar("select public.student_tasks('t1', 'recMary')")).map((t) => t.id), [2]);
assert.deepEqual(await scalar("select public.student_tasks('t1', 'recJane2')"), []);
await db.exec("delete from private.students where rec_id = 'recJane2'");
assert.deepEqual((await scalar("select public.student_tasks('t1', 'recMary')")).map((t) => t.id), [3, 2, 1]);
// Without Daily reports among their pages: no tasks, not an error.
await db.exec("update private.app_users set pages = '{students}' where id = 1");
assert.deepEqual(await scalar("select public.student_tasks('t1', 'recMary')"), []);

// Only the app's own calls reach them.
for (const [fn, args] of [
  ["public.student_documents", "text, text"],
  ["public.student_document_save", "text, text, bigint, text, text, date, text"],
  ["public.student_document_delete", "text, bigint"],
  ["public.students_expiring", "text, integer"],
  ["public.student_tasks", "text, text"],
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}(${args})', 'execute')`), true, fn);
}
for (const fn of [
  "private.student_documents_alert_run()",
  "private.student_document_recipients(text)",
  "private.student_documents_caller(text, text)",
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}', 'execute')`), false, fn);
}

console.log("client timeline SQL test passed");
