import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The leave calendar on its own: the accounts, notifications and the
// rights check it uses are stand-ins here (the rest of the schema is
// tested elsewhere). Checks asking for leave (the dates it takes), who
// approves it, what the team calendar shows to whom, cancelling, the
// yearly balances and allowances, the notifications, and that someone on
// leave isn't sent due-time alerts or the morning summary.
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
  perform case tg_table_name when 'day_notes' then 'day_id' else 'id' end;
  return null;
end $$;
create function private.patch_function(p_function regprocedure, p_edits text[])
returns void language plpgsql set search_path to '' as $$
declare src text := pg_get_functiondef(p_function); i int;
begin
  for i in 1 .. array_length(p_edits, 1) loop
    if position(p_edits[i][1] in src) = 0 then raise exception 'patch % of % no longer matches', i, p_function; end if;
    src := replace(src, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute src;
end $$;
create table private.app_users(
  id bigint primary key, full_name text, active boolean default true,
  role text default 'team', report_access text default 'employee',
  department_id bigint, staff_id bigint, notify_off text[] not null default '{}',
  digest_minute int);
-- A token is "t" and the account's id.
create function private.token_user(p_token text) returns bigint language plpgsql as $$
declare v bigint;
begin
  select id into v from private.app_users
   where id = substr(coalesce(p_token, 'x'), 2)::bigint and active;
  if v is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  return v;
end $$;
-- Stand-in for 20270106090000_action_rights.sql: admins always; others
-- unless the right was taken from them.
create table private.rights_off(user_id bigint, action text);
create function private.account_may(p_user bigint, p_action text) returns boolean
language sql as $$
  select exists (select 1 from private.app_users where id = p_user and active)
     and (exists (select 1 from private.app_users where id = p_user and role = 'admin')
          or not exists (select 1 from private.rights_off
                          where user_id = p_user and action = p_action))
$$;
create table public.report_notifications(id bigint generated always as identity primary key,
  user_id bigint, kind text, report_id bigint, actor_id bigint, body text,
  dedupe text unique, student_id text, read_at timestamptz,
  created_at timestamptz default now(),
  constraint report_notifications_kind_check check (kind in ('overdue', 'digest')));
create function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint,
  p_body text default '', p_dedupe text default null) returns void language sql as $$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body, dedupe)
  select p_user, p_kind, p_report, p_actor, left(coalesce(p_body, ''), 300), p_dedupe
  where p_user is not null and p_user is distinct from p_actor
    and exists (select 1 from private.app_users
                 where id = p_user and active and not (p_kind = any(notify_off)))
  on conflict (dedupe) do nothing;
$$;
create function private.today() returns date language sql as
  $$select (now() at time zone 'Africa/Nairobi')::date$$;
create table public.activity_reports(id bigint primary key, user_id bigint,
  assigned_by bigint, description text, due_date date, review text default 'none',
  status text default 'pending', snoozed_until date);
create function private.due_at(r public.activity_reports) returns timestamptz
  language sql as $$select now() - interval '1 hour'$$;
create function private.digest_line(p_user bigint) returns text
  language sql as $$select '1 due today'$$;
insert into private.app_users(id, full_name, role, report_access, department_id, staff_id) values
  (1, 'Mary Wanjiru', 'team', 'employee', 1, 11),
  (2, 'Otis Kamau', 'team', 'employee', 1, 12),
  (3, 'Hana Head', 'team', 'head', 1, 13),
  (4, 'Ada Admin', 'admin', 'manager', null, null),
  (5, 'Carl Canhead', 'team', 'head', 2, 15),
  (6, 'Nadia Nodept', 'team', 'employee', null, 16),
  (7, 'Ben Bigboss', 'admin', 'manager', null, null),
  (8, 'Tess Team', 'team', 'employee', 3, null),
  (9, 'Ida Idlehead', 'team', 'head', 3, null);
-- Ida heads department 3 but may not approve leave.
insert into private.rights_off values (9, 'approve_leave');
`);
await db.exec(
  readFileSync("supabase/migrations/20270106100000_leave_calendar.sql", "utf8"),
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
const day = (n) => scalar("select (($1::date) + $2::int)::text", [today, n]);
// The next Monday at least [weeks] weeks on.
const monday = async (weeks) =>
  scalar(
    "select (($1::date) + (8 - extract(isodow from $1::date)::int) + 7 * $2::int)::text",
    [today, weeks],
  );
const plus = (d, n) => scalar("select (($1::date) + $2::int)::text", [d, n]);
const ask = (token, type, from, to, note = "") =>
  scalar("select public.leave_request($1, $2, $3::date, $4::date, $5)",
    [token, type, from, to, note]);
const list = (token, from = null, to = null) =>
  scalar("select public.leave_list($1, $2::date, $3::date)", [token, from, to]);
const decide = (token, id, ok, note = "") =>
  scalar("select public.leave_decide($1, $2, $3, $4)", [token, id, ok, note]);
const notes = async () =>
  (await db.query(
    "select user_id::int, kind, actor_id::int, body from public.report_notifications order by id",
  )).rows;

// Working days: Monday to Friday only.
assert.equal(await scalar("select private.leave_working_days('2027-01-04', '2027-01-10')"), 5);
assert.equal(await scalar("select private.leave_working_days('2027-01-09', '2027-01-10')"), 0);
assert.equal(await scalar("select private.leave_working_days('2027-01-08', '2027-01-11')"), 2);
assert.equal(await scalar("select private.leave_dates_text('2027-01-04', '2027-01-08')"), "4 Jan – 8 Jan 2027");
assert.equal(await scalar("select private.leave_dates_text('2027-01-04', '2027-01-04')"), "4 Jan 2027");

// Who approves whom.
const ok = (a, u) => scalar("select private.leave_approver_ok($1, $2)", [a, u]);
assert.equal(await ok(3, 1), true, "the head of Mary's department");
assert.equal(await ok(4, 1), true, "admins always");
assert.equal(await ok(5, 1), false, "another department's head");
assert.equal(await ok(2, 1), false, "a colleague");
assert.equal(await ok(1, 1), false, "not one's own");
assert.equal(await ok(3, 3), false, "a head doesn't approve their own");
assert.equal(await ok(4, 4), false, "nor an admin, with another admin there");
assert.equal(await ok(7, 4), true);
assert.equal(await ok(9, 8), false, "a head without the right");
assert.equal(await ok(3, 6), false, "no department: admins");
// Who hears: the department's head; else the admins.
const approvers = async (u) =>
  (await db.query("select x::int as id from private.leave_approvers($1) x", [u])).rows.map((r) => r.id);
assert.deepEqual(await approvers(1), [3]);
assert.deepEqual(await approvers(3), [4, 7], "the head asks: the admins");
assert.deepEqual(await approvers(6), [4, 7], "no department: the admins");
assert.deepEqual(await approvers(8), [4, 7], "the head may not approve: the admins");
assert.deepEqual(await approvers(4), [7]);

// Mary asks for a week of annual leave.
const m1 = await monday(2);
const f1 = await plus(m1, 4);
const req = await ask("t1", "annual", m1, f1, "  Family wedding ");
assert.equal(req.status, "pending");
assert.equal(req.days, 5);
assert.equal(req.note, "Family wedding");
assert.equal(req.name, "Mary Wanjiru");
assert.equal(req.staff_id, 11);
let sent = await notes();
assert.deepEqual(sent.map((n) => [n.user_id, n.kind, n.actor_id]), [[3, "leave_request", 1]]);
assert.match(sent[0].body, /^Annual leave, .+ \(5 working days\): Family wedding$/);

// Checks on what's asked.
await fails("select public.leave_request('t1', 'holiday', current_date + 30, current_date + 31, '')", [], "bad_type");
await fails("select public.leave_request('t1', 'annual', current_date + 31, current_date + 30, '')", [], "bad_dates");
await fails("select public.leave_request('t1', 'annual', null, current_date + 30, '')", [], "bad_dates");
await fails("select public.leave_request('t1', 'annual', current_date + 100, current_date + 160, '')", [], "too_long");
await fails("select public.leave_request('t1', 'annual', current_date + 400, current_date + 401, '')", [], "too_far");
await fails("select public.leave_request('t1', 'sick', current_date - 90, current_date - 89, '')", [], "too_old");
await fails("select public.leave_request('t1', 'annual', current_date + 30, current_date + 30, repeat('x', 501))", [], "note_too_long");
const sat = await plus(m1, 12);
await fails("select public.leave_request('t1', 'annual', $1::date, $2::date, '')", [sat, await plus(sat, 1)], "no_working_days");
// Overlapping her own waiting leave.
await fails("select public.leave_request('t1', 'sick', $1::date, $2::date, '')", [f1, await plus(f1, 3)], "overlaps");
await fails("select public.leave_request('t999', 'annual', current_date + 30, current_date + 31, '')", [], "not_signed_in");
// 60 days, both ends counted, is the most.
const long = await ask("t2", "other", await monday(10), await plus(await monday(10), 59));
assert.equal(long.status, "pending");

// What each person sees.
let mary = await list("t1");
assert.equal(mary.me.approver, false);
assert.equal(mary.me.admin, false);
assert.deepEqual(mary.mine.map((r) => r.id), [req.id]);
assert.deepEqual(mary.to_approve, [], "nothing to approve");
let hana = await list("t3");
assert.equal(hana.me.approver, true);
assert.deepEqual(hana.to_approve.map((r) => r.id), [req.id, long.id], "soonest first");
assert.deepEqual(new Set(hana.to_approve.map((r) => r.user_id)), new Set([1, 2]));
assert.equal(hana.to_approve.find((r) => r.id === req.id).left, 21, "her annual days left");
assert.deepEqual((await list("t5")).to_approve, [], "another department's head");
assert.equal((await list("t4")).to_approve.length, 2, "an admin sees them too");
assert.equal((await list("t9")).me.approver, false, "a head without the right");

// Decided only by an approver, once.
await fails("select public.leave_decide('t2', $1, true, '')", [req.id], "no_access");
await fails("select public.leave_decide('t5', $1, true, '')", [req.id], "no_access");
await fails("select public.leave_decide('t1', $1, true, '')", [req.id], "no_access");
await fails("select public.leave_decide('t3', $1, true, repeat('x', 501))", [req.id], "note_too_long");
await fails("select public.leave_decide('t3', 99999, true, '')", [], "not_found");
const approved = await decide("t3", req.id, true, "Enjoy");
assert.equal(approved.status, "approved");
assert.equal(approved.decided_by_name, "Hana Head");
assert.equal(approved.decision_note, "Enjoy");
await fails("select public.leave_decide('t4', $1, false, '')", [req.id], "already_decided");
sent = await notes();
assert.deepEqual(sent.at(-1).user_id, 1);
assert.equal(sent.at(-1).kind, "leave_decision");
assert.equal(sent.at(-1).actor_id, 3);
assert.match(sent.at(-1).body, /^Approved: Annual leave, .+ – Enjoy$/);
const declined = await decide("t4", long.id, false, "");
assert.equal(declined.status, "declined");
assert.match((await notes()).at(-1).body, /^Declined: Other leave, .+\.$/);

// The team calendar: approved leave, names and days for everyone; the type
// and note only for the person, their approver and admins.
const from = await day(0);
const to = await day(120);
for (const [token, details] of [["t1", true], ["t3", true], ["t4", true], ["t2", false], ["t5", false], ["t6", false]]) {
  const team = (await list(token, from, to)).team;
  assert.equal(team.length, 1, token);
  assert.equal(team[0].name, "Mary Wanjiru");
  assert.equal(team[0].staff_id, 11);
  assert.equal(team[0].start_date, m1);
  assert.equal("type" in team[0], details, `${token} sees the type: ${details}`);
  assert.equal("note" in team[0], details, `${token} sees the note: ${details}`);
}
await fails("select public.leave_list('t1', current_date, current_date - 1)", [], "bad_dates");
await fails("select public.leave_list('t1', current_date, current_date + 500)", [], "bad_dates");

// Now overlapping her approved leave.
await fails("select public.leave_request('t1', 'sick', $1::date, $1::date, '')", [await plus(m1, 2)], "overlaps");
// Others' leave doesn't stop her; declined leave doesn't either.
const otis = await ask("t2", "annual", m1, m1);
assert.equal(otis.days, 1);

// Balances: used counts approved working days in the year, waiting ones
// separately.
const year = Number(m1.slice(0, 4));
const bal = await scalar("select public.leave_balances('t1', null, $1)", [year]);
assert.equal(bal.name, "Mary Wanjiru");
assert.deepEqual(bal.types.map((t) => t.type), ["annual", "sick", "other"]);
const annual = bal.types[0];
assert.deepEqual([annual.allowance, annual.used, annual.pending, annual.left], [21, 5, 0, 16]);
assert.equal((await scalar("select public.leave_balances('t2', null, $1)", [year])).types[0].pending, 1);
// Others' balances: their approver and admins only.
assert.equal((await scalar("select public.leave_balances('t3', 1, $1)", [year])).types[0].used, 5);
assert.equal((await scalar("select public.leave_balances('t4', 1, $1)", [year])).types[0].used, 5);
await fails("select public.leave_balances('t2', 1, null)", [], "no_access");
await fails("select public.leave_balances('t5', 1, null)", [], "no_access");
await fails("select public.leave_balances('t1', 1, 1900)", [], "bad_year");
// Leave across the new year counts in each year for its own days.
await db.exec(`insert into private.leave_requests (user_id, type, start_date, end_date, status)
  values (6, 'sick', '2026-12-30', '2027-01-05', 'approved')`);
assert.equal((await scalar("select public.leave_balances('t6', null, 2026)")).types[1].used, 2);
assert.equal((await scalar("select public.leave_balances('t6', null, 2027)")).types[1].used, 3);

// Allowances: admins only; defaults and per-person numbers.
await fails("select public.leave_allowances('t3')", [], "no_access");
await fails("select public.leave_allowances_save('t3', '{\"annual\": 30}', null)", [], "no_access");
let allow = await scalar("select public.leave_allowances('t4')");
assert.deepEqual(allow.defaults, { annual: 21, sick: 10, other: 5 });
assert.equal(allow.people.length, 9);
assert.equal(allow.people.find((p) => p.user_id === 1).annual, null);
allow = await scalar(
  "select public.leave_allowances_save('t4', $1::jsonb, $2::jsonb)",
  [JSON.stringify({ annual: 24 }), JSON.stringify([{ user_id: 1, annual: 30, sick: 12 }])],
);
assert.deepEqual(allow.defaults, { annual: 24, sick: 10, other: 5 });
assert.equal(allow.people.find((p) => p.user_id === 1).annual, 30);
assert.equal((await scalar("select public.leave_balances('t1', null, $1)", [year])).types[0].left, 25);
assert.equal((await scalar("select public.leave_balances('t2', null, $1)", [year])).types[0].allowance, 24);
// Null goes back to the default; types left out stay.
allow = await scalar(
  "select public.leave_allowances_save('t4', null, $1::jsonb)",
  [JSON.stringify([{ user_id: 1, annual: null }])],
);
assert.equal(allow.people.find((p) => p.user_id === 1).annual, null);
assert.equal(allow.people.find((p) => p.user_id === 1).sick, 12);
for (const bad of [{ annual: -1 }, { annual: 367 }, { annual: 2.5 }, { annual: "20" }]) {
  await fails("select public.leave_allowances_save('t4', $1::jsonb, null)", [JSON.stringify(bad)], "bad_allowance");
}
await fails("select public.leave_allowances_save('t4', null, $1::jsonb)", [JSON.stringify([{ user_id: 1, sick: 400 }])], "bad_allowance");
await fails("select public.leave_allowances_save('t4', null, $1::jsonb)", [JSON.stringify([{ user_id: 999, sick: 4 }])], "not_found");
await fails("select public.leave_allowances_save('t4', null, '{}'::jsonb)", [], "bad_allowance");

// Cancelling: one's own, waiting or approved and not begun.
await fails("select public.leave_cancel('t2', $1)", [req.id], "not_found");
await fails("select public.leave_cancel('t2', $1)", [long.id], "cannot_cancel");
let cancelled = await scalar("select public.leave_cancel('t2', $1)", [otis.id]);
assert.equal(cancelled.status, "cancelled");
await fails("select public.leave_cancel('t2', $1)", [otis.id], "cannot_cancel");
cancelled = await scalar("select public.leave_cancel('t1', $1)", [req.id]);
assert.equal(cancelled.status, "cancelled");
sent = await notes();
assert.deepEqual([sent.at(-1).user_id, sent.at(-1).kind, sent.at(-1).actor_id], [3, "leave_request", 1]);
assert.match(sent.at(-1).body, /^Cancelled: Annual leave, /);
assert.equal((await list("t2", from, to)).team.some((t) => t.user_id === 1), false);
// Leave already begun can't be cancelled.
await db.exec(`insert into private.leave_requests (user_id, type, start_date, end_date, status)
  values (1, 'sick', current_date - 1, current_date + 1, 'approved')`);
const begun = await scalar("select id from private.leave_requests where user_id = 1 and status = 'approved'");
await fails("select public.leave_cancel('t1', $1)", [begun], "cannot_cancel");

// The only admin decides their own leave; with another admin, they can't.
const adaReq = await ask("t4", "annual", await monday(20), await plus(await monday(20), 1));
await fails("select public.leave_decide('t4', $1, true, '')", [adaReq.id], "no_access");
assert.deepEqual((await list("t7")).to_approve.map((r) => r.id).includes(adaReq.id), true);
await db.exec("update private.app_users set active = false where id = 7");
assert.equal((await list("t4")).to_approve.some((r) => r.id === adaReq.id), true);
assert.equal((await decide("t4", adaReq.id, true)).status, "approved");
await db.exec("update private.app_users set active = true where id = 7");

// Someone switched off leave notifications isn't sent them.
await db.exec("update private.app_users set notify_off = '{leave_request}' where id = 3");
const before = (await notes()).length;
await ask("t2", "sick", await monday(30), await monday(30));
assert.equal((await notes()).length, before);
await db.exec("update private.app_users set notify_off = '{}' where id = 3");

// On leave today: no due-time alerts and no morning summary. Mary (1) is
// away today; Otis (2) isn't.
assert.equal(await scalar("select private.on_leave(1, current_date)"), true);
assert.equal(await scalar("select private.on_leave(2, current_date)"), false);
await db.exec(`
delete from public.report_notifications;
insert into public.activity_reports(id, user_id, assigned_by, description, due_date) values
  (1, 1, 2, 'Mary''s task', current_date),
  (2, 2, 1, 'Otis''s task', current_date);
`);
await db.exec("select private.due_alerts()");
assert.deepEqual(
  (await db.query("select user_id::int, body from public.report_notifications order by id")).rows
    .map((n) => [n.user_id, n.body.startsWith("Not sent") ? "own" : "given"]),
  [[2, "given"], [2, "own"]],
  "Mary is told nothing; Otis hears about his own and the one he gave",
);
const minute = await scalar(
  "select (extract(hour from now() at time zone 'Africa/Nairobi') * 60 + extract(minute from now() at time zone 'Africa/Nairobi'))::int",
);
await db.exec(`delete from public.report_notifications;
  update private.app_users set digest_minute = ${minute} where id in (1, 2)`);
const weekend = await scalar("select extract(isodow from now() at time zone 'Africa/Nairobi') >= 6");
const summaries = await scalar("select private.digest_run()");
assert.equal(summaries, weekend ? 0 : 1, "only Otis gets his summary");
if (!weekend) {
  assert.equal(await scalar("select user_id::int from public.report_notifications where kind = 'digest'"), 2);
}

// The new kinds are allowed, switchable and pop up.
assert.equal(
  await scalar("select private.notify_kinds() @> array['leave_request', 'leave_decision', 'digest', 'doc_expiry']"),
  true,
);
await db.exec("insert into public.report_notifications (user_id, kind, body) values (1, 'leave_decision', 'x'), (1, 'doc_expiry', 'y'), (1, 'digest', 'z')");
await fails("insert into public.report_notifications (user_id, kind, body) values (1, 'leave_bogus', 'x')", [], "report_notifications_kind_check");
for (const fn of ["private.push_wake", "public.push_claim"]) {
  const src = await scalar("select prosrc from pg_proc where oid = $1::regproc", [fn]);
  assert.match(src, /'doc_expiry', 'digest',\s+'leave_request', 'leave_decision'/, fn);
}

// Only the app's own calls reach them.
for (const [fn, args] of [
  ["public.leave_list", "text, date, date"],
  ["public.leave_request", "text, text, date, date, text"],
  ["public.leave_cancel", "text, bigint"],
  ["public.leave_decide", "text, bigint, boolean, text"],
  ["public.leave_balances", "text, bigint, integer"],
  ["public.leave_allowances", "text"],
  ["public.leave_allowances_save", "text, jsonb, jsonb"],
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}(${args})', 'execute')`), true, fn);
}
for (const fn of [
  "private.leave_approver_ok(bigint, bigint)",
  "private.leave_approvers(bigint)",
  "private.on_leave(bigint, date)",
  "private.leave_balance_json(bigint, integer)",
  "private.leave_allowances_json()",
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}', 'execute')`), false, fn);
}
for (const t of ["private.leave_requests", "private.leave_allowances", "private.leave_allowance_defaults"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', '${t}', 'select')`), false, t);
  assert.equal(await scalar("select relrowsecurity from pg_class where oid = $1::regclass", [t]), true, t);
}

// The activity log saw the changes.
const logged = (await db.query("select distinct table_name from private.audit_seen")).rows.map((r) => r.table_name);
assert.ok(logged.includes("leave_requests"), "leave_requests is logged");
assert.ok(logged.includes("leave_allowance_defaults"), "leave_allowance_defaults is logged");

{
// ---------------------------------------------- holidays and half days ---
await db.exec("delete from private.leave_requests; delete from public.report_notifications");
await db.exec(
  readFileSync("supabase/migrations/20270202090000_holidays_half_days.sql", "utf8"),
);
const holiday = (d) => scalar("select (select name from private.holidays where day = $1::date)", [d]);
for (const [y, e] of [[2026, "2026-04-05"], [2027, "2027-03-28"], [2028, "2028-04-16"], [2030, "2030-04-21"]]) {
  assert.equal(await scalar("select private.easter($1)::text", [y]), e);
}
assert.equal(await holiday("2027-01-01"), "New Year's Day");
assert.equal(await holiday("2027-03-26"), "Good Friday");
assert.equal(await holiday("2027-03-29"), "Easter Monday");
// On a Sunday: kept on the next day that isn't a holiday.
assert.equal(await holiday("2027-10-11"), "Mazingira Day (observed)");
assert.equal(await holiday("2027-12-27"), "Boxing Day (observed)");
assert.equal(await holiday("2033-12-27"), "Christmas Day (observed)");
assert.equal(await holiday("2027-01-04"), null);

const days = (a, b, h = null) => scalar("select private.leave_days($1::date, $2::date, $3)::float", [a, b, h]);
assert.equal(await days("2026-12-28", "2027-01-01"), 4);
assert.equal(await days("2027-01-04", "2027-01-04", "am"), 0.5);
assert.equal(await days("2027-01-01", "2027-01-01", "pm"), 0);

// Admins look after them; everyone reads them.
const mon = await monday(6), tue = await plus(mon, 1), wed = await plus(mon, 2);
await db.exec(`delete from private.holidays where day between '${mon}' and '${mon}'::date + 6`);
await fails("select public.holiday_save('t1', $1::date, 'Mine')", [mon], "no_access");
await fails("select public.holiday_save('t4', $1::date, '  ')", [mon], "bad_name");
await fails("select public.holiday_remove('t3', $1::date)", [mon], "no_access");
await db.query("select public.holiday_save('t4', $1::date, 'Idd')", [mon]);
await db.query("select public.holiday_save('t4', $1::date, ' Idd-ul-Fitr ')", [mon]);
assert.deepEqual(await scalar("select public.holidays('t1', $1::date, $2::date)", [mon, wed]),
  [{ day: mon, name: "Idd-ul-Fitr" }]);

const askHalf = (token, type, d, half, to = d) =>
  scalar("select public.leave_request($1, $2, $3::date, $4::date, '', $5)", [token, type, d, to, half]);
await fails("select public.leave_request('t1', 'annual', $1::date, $1::date, '')", [mon], "no_working_days");
await fails("select public.leave_request('t1', 'annual', $1::date, $2::date, '', 'am')", [tue, wed], "bad_half");
await fails("select public.leave_request('t1', 'annual', $1::date, $1::date, '', 'noon')", [tue], "bad_half");
// As an older app asks: over the holiday, which isn't counted.
const across = await ask("t2", "annual", mon, wed);
assert.equal(across.days, 2);
assert.equal(across.half, null);
const am = await askHalf("t1", "annual", tue, "am");
assert.equal(am.days, 0.5);
assert.equal(am.half, "am");
await fails("select public.leave_request('t1', 'annual', $1::date, $1::date, '', 'am')", [tue], "overlaps");
await fails("select public.leave_request('t1', 'annual', $1::date, $1::date, '')", [tue], "overlaps");
const pm = await askHalf("t1", "sick", tue, "pm");
assert.equal(pm.half, "pm");
assert.ok((await notes()).some((n) => n.body.includes("(the morning)")));
await decide("t3", am.id, true);
const year = Number(tue.slice(0, 4));
const mine = (await scalar("select public.leave_balances('t1', null, $1)", [year])).types;
assert.equal(mine.find((t) => t.type === "annual").used, 0.5);
assert.equal(mine.find((t) => t.type === "annual").left, mine.find((t) => t.type === "annual").allowance - 0.5);
assert.equal(mine.find((t) => t.type === "sick").pending, 0.5);
// Half a day away isn't away: reminders still come.
assert.equal(await scalar("select private.on_leave(1, $1::date)", [tue]), false);
const seen = await list("t2", mon, wed);
assert.equal(seen.team.find((r) => r.user_id === 1).half, "am");
assert.deepEqual(seen.holidays.map((h) => h.name), ["Idd-ul-Fitr"]);
await db.query("select public.holiday_remove('t4', $1::date)", [mon]);
assert.equal(await holiday(mon), null);

// No morning summary on a holiday.
await db.exec("update private.app_users set digest_minute = extract(hour from now() at time zone 'Africa/Nairobi')::int * 60 + extract(minute from now() at time zone 'Africa/Nairobi')::int where id = 1");
await db.query("insert into private.holidays values ($1::date, 'Today') on conflict (day) do nothing", [today]);
assert.equal(await scalar("select private.digest_run()"), 0);
}

{
// ------------------------------------------ a request taken back is told ---
await db.exec("delete from private.leave_requests; delete from public.report_notifications; update private.app_users set notify_off = '{}'");
await db.exec(
  readFileSync("supabase/migrations/20270210090000_news_date_leave_told.sql", "utf8").split("create or replace function public.leave_cancel")[1]
    .replace(/^/, "create or replace function public.leave_cancel")
    .replace(/revoke all on function public.news[^;]*;/, "").replace(/grant execute on function public.news[^;]*;/, ""),
);
const from = await monday(8);
const one = await ask("t1", "annual", from, from);
await scalar("select public.leave_cancel('t1', $1)", [one.id]);
let told = (await notes()).filter((n) => n.body.startsWith("Cancelled: "));
assert.deepEqual(told.map((n) => [n.user_id, n.kind, n.actor_id]), [[3, "leave_request", 1]]);
// Once approved: the one who approved it, once.
const two = await ask("t1", "annual", from, from);
await decide("t3", two.id, true);
await scalar("select public.leave_cancel('t1', $1)", [two.id]);
told = (await notes()).filter((n) => n.body.startsWith("Cancelled: "));
assert.deepEqual(told.map((n) => n.user_id), [3, 3]);
// Declined: nothing to take back, nobody told.
const three = await ask("t1", "annual", from, from);
await decide("t3", three.id, false);
await fails("select public.leave_cancel('t1', $1)", [three.id], "cannot_cancel");
assert.equal((await notes()).filter((n) => n.body.startsWith("Cancelled: ")).length, 2);
}

console.log("leave calendar SQL test passed");
