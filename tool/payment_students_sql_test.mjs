import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// The student on a payment, and rows from an app that doesn't know of the
// column yet: they mustn't empty it.
const db = new PGlite();
await db.exec(`
create schema private;
create table public.revenue_entries(id bigint primary key, date text, amount_cents bigint,
  note text, purpose text, updated_at text);
`);
const run = readFileSync("supabase/migrations/20270202110000_payment_students.sql", "utf8");
await db.exec(run);
await db.exec(run); // Twice does no harm.

const send = (rows) =>
  db.query("select private.upsert_rows('revenue_entries', 'id', $1::jsonb)", [JSON.stringify(rows)]);
const row = async () => (await db.query("select * from public.revenue_entries where id = 1")).rows[0];
const at = (minute) => `2027-01-04T09:${minute}:00.000`;
const base = { id: 1, date: "2027-01-04", amount_cents: 5000, note: "Cash", purpose: "" };

await send([{ ...base, student_id: "r1", student_name: "Ellis Reed", updated_at: at("00") }]);
assert.equal((await row()).student_id, "r1");
// Edited in an older app: the amount changes, the student stays.
await send([{ ...base, amount_cents: 6000, updated_at: at("05") }]);
assert.equal(Number((await row()).amount_cents), 6000);
assert.equal((await row()).student_name, "Ellis Reed");
// Taken off in this one.
await send([{ ...base, student_id: null, student_name: null, updated_at: at("10") }]);
assert.equal((await row()).student_id, null);
// An older edit arriving late changes nothing.
await send([{ ...base, amount_cents: 1, updated_at: at("01") }]);
assert.equal(Number((await row()).amount_cents), 5000);
console.log("payment students sql: ok");
