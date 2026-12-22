import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Favourites on their own: the accounts table and the token check are
// stand-ins here (the rest of the schema is tested elsewhere). Checks that
// each person sees only their own, the kinds and length limits, the 500
// limit, that starring twice or unstarring nothing is fine, that the
// migration runs twice, and that only the app's own calls reach them.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.app_users(
  id bigint primary key, username text, full_name text,
  role text default 'team', active boolean default true,
  must_change boolean not null default false);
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
insert into private.app_users(id, username, full_name, active, must_change) values
  (1, 'mary', 'Mary Wanjiru', true, false),
  (2, 'otis', 'Otis Kamau', true, false),
  (3, 'gone', 'Gone Person', false, false),
  (4, 'newbie', 'Nia New', true, true);
`);
const migration = readFileSync(
  "supabase/migrations/20270107100000_favourites.sql",
  "utf8",
);
await db.exec(migration);
// Run again (a re-applied migration changes nothing and doesn't fail).
await db.exec(migration);

const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const fails = async (sql, args, code) => {
  await assert.rejects(db.query(sql, args), (e) => {
    assert.match(e.message, new RegExp(code));
    return true;
  });
};
const set = (token, kind, ref, on) =>
  scalar("select public.favourite_set($1, $2, $3, $4)", [token, kind, ref, on]);
const list = (token) => scalar("select public.favourites_list($1)", [token]);

// Nothing yet.
assert.deepEqual(await list("t1"), []);

// Every kind can be starred; they come back oldest first.
assert.deepEqual(await set("t1", "client", "recA1", true), { on: true, count: 1 });
assert.deepEqual(await set("t1", "application", "amina test · waifs · australia", true), { on: true, count: 2 });
assert.deepEqual(await set("t1", "page", "students", true), { on: true, count: 3 });
assert.deepEqual(await set("t1", "report", "Weekly money", true), { on: true, count: 4 });
assert.deepEqual((await list("t1")).map((f) => `${f.kind}:${f.ref}`), [
  "client:recA1",
  "application:amina test · waifs · australia",
  "page:students",
  "report:Weekly money",
]);

// Starring again, or unstarring something not starred: nothing changes.
assert.deepEqual(await set("t1", "client", "recA1", true), { on: true, count: 4 });
assert.deepEqual(await set("t1", "client", "recNOPE", false), { on: false, count: 4 });
// Spaces around the ref don't make a second one.
assert.deepEqual(await set("t1", "client", "  recA1 ", true), { on: true, count: 4 });

// Unstarring.
assert.deepEqual(await set("t1", "page", "students", false), { on: false, count: 3 });
assert.ok(!(await list("t1")).some((f) => f.kind === "page"));

// The same ref under another kind is its own.
await set("t1", "page", "recA1", true);
assert.equal((await list("t1")).filter((f) => f.ref === "recA1").length, 2);

// Each person sees and changes only their own.
assert.deepEqual(await list("t2"), []);
await set("t2", "client", "recA1", true);
assert.deepEqual(await list("t2"), [{ kind: "client", ref: "recA1" }]);
await set("t2", "client", "recA1", false);
assert.equal((await list("t1")).filter((f) => f.ref === "recA1").length, 2, "Mary's stay");
assert.deepEqual(await list("t2"), []);

// What's refused.
await fails("select public.favourite_set('t1', 'student', 'x', true)", [], "bad_kind");
await fails("select public.favourite_set('t1', null, 'x', true)", [], "bad_kind");
await fails("select public.favourite_set('t1', 'CLIENT', 'x', true)", [], "bad_kind");
await fails("select public.favourite_set('t1', 'client', '', true)", [], "bad_ref");
await fails("select public.favourite_set('t1', 'client', '   ', true)", [], "bad_ref");
await fails("select public.favourite_set('t1', 'client', null, true)", [], "bad_ref");
await fails("select public.favourite_set('t1', 'client', repeat('x', 257), true)", [], "bad_ref");
await fails("select public.favourite_set('t1', 'client', 'x', null)", [], "bad_value");
// The longest allowed goes in.
assert.equal((await set("t1", "client", "y".repeat(256), true)).on, true);
// Signed out, switched off, or a temporary password: refused.
await fails("select public.favourites_list('t3')", [], "not_signed_in");
await fails("select public.favourite_set('t3', 'client', 'x', true)", [], "not_signed_in");
await fails("select public.favourite_set('t4', 'client', 'x', true)", [], "not_signed_in");
await fails("select public.favourites_list('t99')", [], "not_signed_in");
// The table itself refuses a bad kind or ref too.
await fails("insert into private.favourites(user_id, kind, ref) values (1, 'thing', 'x')", [], "check");
await fails("insert into private.favourites(user_id, kind, ref) values (1, 'client', '')", [], "check");

// Up to 500 each.
const before = (await list("t2")).length;
assert.equal(before, 0);
await db.exec(`insert into private.favourites(user_id, kind, ref)
  select 2, 'client', 'rec' || g from generate_series(1, 499) g`);
assert.deepEqual(await set("t2", "application", "the 500th", true), { on: true, count: 500 });
await fails("select public.favourite_set('t2', 'client', 'one more', true)", [], "too_many");
// Starring one already starred at the limit is still fine; unstarring
// makes room again.
assert.deepEqual(await set("t2", "client", "rec7", true), { on: true, count: 500 });
assert.deepEqual(await set("t2", "client", "rec7", false), { on: false, count: 499 });
assert.deepEqual(await set("t2", "client", "one more", true), { on: true, count: 500 });
// Mary's own limit is her own.
assert.equal((await set("t1", "client", "recB", true)).on, true);

// An account removed: their favourites go with it.
await db.exec("delete from private.app_users where id = 2");
assert.equal(await scalar("select count(*)::int from private.favourites where user_id = 2"), 0);

// Only the app's own calls reach them; the table stays private.
for (const [fn, args] of [
  ["public.favourites_list", "text"],
  ["public.favourite_set", "text, text, text, boolean"],
]) {
  assert.equal(await scalar(`select has_function_privilege('anon', '${fn}(${args})', 'execute')`), true, fn);
  assert.equal(await scalar(`select has_function_privilege('authenticated', '${fn}(${args})', 'execute')`), true, fn);
}
for (const role of ["anon", "authenticated"]) {
  for (const priv of ["select", "insert", "update", "delete"]) {
    assert.equal(
      await scalar(`select has_table_privilege('${role}', 'private.favourites', '${priv}')`),
      false,
      `${role} ${priv}`,
    );
  }
}
assert.equal(await scalar("select relrowsecurity from pg_class where oid = 'private.favourites'::regclass"), true);

console.log("favourites SQL test passed");
