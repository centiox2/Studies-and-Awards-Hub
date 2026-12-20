import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The visa board and receipt numbers: the helpers they use are stand-ins
// here (tested with their own migrations); this checks who sees which visa
// tasks, that a payment keeps its receipt number, that numbers run in
// order and that refunds, unknown payments and people without access to
// transactions are refused.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.app_users(id bigint primary key, full_name text, pages text[], money boolean);
insert into private.app_users values
  (1, 'Mary Wanjiru', null, true),
  (2, 'Kevin Otieno', null, false),
  (3, 'No Reports', array['home'], true);
create function private.token_user(p text) returns bigint language plpgsql as
  $$begin
    if coalesce(p, '') !~ '^token-[0-9]+$' then
      raise exception 'not_signed_in' using errcode = '28000';
    end if;
    return substr(p, 7)::bigint;
  end$$;
create function private.require_page(p text, page text) returns void language plpgsql as
  $$begin
    if exists (select 1 from private.app_users
               where id = private.token_user(p) and pages is not null
                 and not (page = any(pages))) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
  end$$;
create function private.token_sees_money(p text) returns boolean language plpgsql as
  $$begin
    return coalesce((select money from private.app_users
                      where id = private.token_user(p)), false);
  end$$;
create table public.activity_reports(
  id bigint primary key, user_id bigint, assigned_by bigint,
  status text not null default 'to_do', review text not null default 'none',
  due_date date, visa jsonb);
insert into public.activity_reports values
  (10, 1, null, 'to_do', 'none', '2027-01-20', '{"type": "Student", "client": "Amina"}'),
  (11, 2, null, 'in_progress', 'none', '2027-01-10', '{"type": "Visitor"}'),
  (12, 1, null, 'done', 'approved', '2027-01-05', '{"type": "Student"}'),
  (13, 1, null, 'done', 'returned', null, '{"type": "Work"}'),
  (14, 1, null, 'to_do', 'none', '2027-01-02', null),
  (15, 1, null, 'to_do', 'none', '2027-01-03', '{}'),
  (16, 2, 1, 'blocked', 'none', '2027-01-08', '{"type": "Student"}');
create function private.can_see_task(me bigint, r public.activity_reports) returns boolean
  language plpgsql as $$begin return coalesce(r.user_id = me or r.assigned_by = me, false); end$$;
create function private.report_json(r public.activity_reports) returns jsonb
  language plpgsql as $$begin return jsonb_build_object('id', r.id, 'visa', r.visa); end$$;
create table public.revenue_entries(id bigint primary key, amount_cents bigint not null);
insert into public.revenue_entries values (100, 150000), (101, 2500), (102, -5000), (103, 99);
`);
await db.exec(
  readFileSync("supabase/migrations/20270105110000_visa_board_receipts.sql", "utf8"),
);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const refused = async (sql, args, code) => {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.equal(e.message, code, sql);
    return true;
  });
};

// Mary sees her open visa tasks and the one she gave Kevin: not done
// ones (a returned one counts as open), not ones without a visa, soonest
// due first with no due day last.
const board = (who) => scalar("select public.visa_board($1)", [who]);
assert.deepEqual((await board("token-1")).map((r) => r.id), [16, 10, 13]);
// Kevin sees his own only.
assert.deepEqual((await board("token-2")).map((r) => r.id), [16, 11]);
// No Daily reports page: refused; no token: refused.
await refused("select public.visa_board($1)", ["token-3"], "not_allowed");
await refused("select public.visa_board($1)", ["nope"], "not_signed_in");

// Receipts: numbered 1, 2, 3… with the amount the app shows; the same
// number every time while the amount is the same.
const amounts = { 100: 150000, 101: 2500, 102: -5000, 103: 99, 999: 1 };
const issue = (who, id, cents = amounts[id], currency = "KSh") =>
  scalar("select public.receipt_issue($1, $2, $3, $4)", [who, id, cents, currency]);
const call = "select public.receipt_issue($1, $2, $3, $4)";
const first = await issue("token-1", 100);
assert.equal(first.no, 1, "the first receipt is number 1");
assert.equal(first.currency, "KSh");
assert.equal(first.amount_cents, 150000);
assert.equal(first.replaces, null);
const second = await issue("token-1", 101, 2500, "USD");
assert.equal(second.no, 2, "numbers run in order");
assert.equal(second.currency, "USD");
assert.equal(first.issued_by_name, "Mary Wanjiru");
assert.equal(typeof first.issued_at, "string");
const again = await issue("token-3", 100, 150000, "EUR");
assert.equal(again.no, first.no, "a payment keeps its number");
assert.equal(again.currency, "KSh", "and the currency it was made in");
assert.equal(again.issued_by_name, "Mary Wanjiru", "and who first made it");
assert.equal(await scalar("select count(*)::int from private.payment_receipts"), 2);

// Refunds, unknown payments, an amount the database doesn't have yet,
// and people who don't see transactions: refused, and no number used up.
await refused(call, ["token-1", 102, -5000, "KSh"], "refund_no_receipt");
await refused(call, ["token-1", 999, 1, "KSh"], "unknown_payment");
await refused(call, ["token-1", 103, 100, "KSh"], "not_synced");
await refused(call, ["token-1", 103, null, "KSh"], "not_synced");
await refused(call, ["token-2", 103, 99, "KSh"], "not_allowed");
await refused(call, ["nope", 103, 99, "KSh"], "not_signed_in");
const third = await issue("token-1", 103);
assert.equal(third.no, 3, "no gaps from refusals");
assert.equal(await scalar("select n::int from private.receipt_counter"), 3);

// The amount changed after the receipt: a new number, replacing the old.
await db.exec("update public.revenue_entries set amount_cents = 160000 where id = 100");
await refused(call, ["token-1", 100, 150000, "KSh"], "not_synced");
const changed = await issue("token-1", 100, 160000);
assert.equal(changed.no, 4);
assert.equal(changed.replaces, first.no);
assert.equal(changed.amount_cents, 160000);
assert.equal((await issue("token-1", 100, 160000)).no, 4, "and keeps that one");

// A removed payment keeps its receipts (a printed one stays traceable).
await db.exec("delete from public.revenue_entries where id = 100");
await db.exec("insert into public.revenue_entries values (100, 160000)");
assert.equal((await issue("token-1", 100, 160000)).no, 4);

// The currency label is cut to what the app allows.
await db.exec("insert into public.revenue_entries values (104, 500)");
assert.equal((await issue("token-1", 104, 500, "  Shillings!!  ")).currency, "Shilling");

// The tables can't be read or written directly.
for (const t of ["private.payment_receipts", "private.receipt_counter"]) {
  assert.equal(await scalar(`select has_table_privilege('anon', '${t}', 'select')`), false, t);
}
for (const fn of ["public.visa_board(text)", "public.receipt_issue(text, bigint, bigint, text)"]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}', 'execute')`), true, fn);
  assert.equal(
    await scalar(`select prosecdef from pg_proc where oid = '${fn}'::regprocedure`),
    true,
    `${fn} runs as its owner`,
  );
}
assert.equal(
  await scalar("select has_function_privilege('public', 'public.receipt_issue(text, bigint, bigint, text)', 'execute')"),
  false,
);

console.log("visa board and receipt SQL tests passed");
