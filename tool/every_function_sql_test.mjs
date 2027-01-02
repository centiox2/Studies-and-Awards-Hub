import { wholeDatabase } from "./whole_database.mjs";
import assert from "node:assert/strict";

// Every function the app can call, on the office's whole database made from
// nothing: without a sign-in, with a made-up one and with a staff one it
// gives nothing away and changes nothing it shouldn't; and words that try to
// be commands stay words. A new function is in this test by being there.
const db = await wholeDatabase();
const rows = async (q, p) => (await db.query(q, p)).rows;
const one = async (q, p) => Object.values((await rows(q, p))[0])[0];

// ---- The tables ------------------------------------------------------------------
assert.deepEqual(await rows(`select c.oid::regclass::text t from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('private', 'public') and c.relkind in ('r', 'p') and not c.relrowsecurity
    and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')`), [], "tables without the second lock");
assert.equal(await one("select has_schema_privilege('anon', 'private', 'usage') or has_schema_privilege('authenticated', 'private', 'usage')"), false);
// What can be read straight away: only that something changed, never what.
assert.deepEqual((await rows(`select distinct tablename::text t from pg_policies where schemaname = 'public'
  and roles && '{public,anon,authenticated}'::name[] order by 1`)).map((r) => r.t), ["inbox_ping", "sync_ping"]);

// ---- The functions ---------------------------------------------------------------
const functions = (await rows(`select p.proname::text as name, p.oid::int as oid, p.prosrc as body,
    coalesce(p.proargnames[1:p.pronargs], '{}')::text[] as names,
    array(select format_type(t, null) from unnest(p.proargtypes::oid[]) with ordinality x(t, i) order by i)::text[] as types,
    p.prosecdef as definer, coalesce(array_to_string(p.proconfig, ','), '') as config,
    has_function_privilege('anon', p.oid, 'execute') as open
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind = 'f'
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
  order by 1`));
const open = functions.filter((f) => f.open);
assert.ok(open.length > 250, `only ${open.length} functions found`);
for (const f of functions.filter((f) => f.definer)) {
  assert.match(f.config, /search_path=/, `${f.name} has no fixed search_path`);
}
// These take no sign-in, each for its reason. Anything new here is looked at.
const without = {
  admin_claim: "refuses since there are accounts", admin_login: "refuses since there are accounts",
  admin_recover: "refuses since there are accounts", profile_login: "refuses since there are accounts",
  admin_status: "only whether it was ever set", profile_status: "only which were ever set",
  profile_versions: "only when they were last set", users_status: "whether there are accounts",
  user_setup: "only while there are no accounts", user_login: "is the sign-in",
  user_sign_in: "is the sign-in", agent_news: "has its own key", sync_snapshot: "always refuses",
};
assert.deepEqual(open.filter((f) => !f.names.includes("p_token")).map((f) => f.name).sort(), Object.keys(without).sort());

await db.exec(`insert into private.app_users (username, full_name, role, hash, must_change)
  select n, initcap(n), r, extensions.crypt('a long password', extensions.gen_salt('bf', 4)), false
    from (values ('ada', 'admin'), ('cleo', 'team')) v(n, r)`);
const token = async (who) => one("select private.new_user_token((select id from private.app_users where username = $1), true)", [who]);
const ada = await token("ada");
const cleo = await token("cleo");
await db.exec("grant usage on schema private to postgres");

// What everything looks like now, to see afterwards whether it still does.
const tables = (await rows(`select c.oid::regclass::text t from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('private', 'public') and c.relkind = 'r' order by 1`)).map((r) => r.t);
const counts = async () => {
  const q = tables.map((t) => `select '${t}' t, (select count(*)::int from ${t}) n`).join(" union all ");
  return Object.fromEntries((await rows(q)).map((r) => [r.t, r.n]));
};
const before = await counts();

const valueFor = (type, text) => {
  if (type === "text") return text;
  if (type === "text[]") return [text];
  if (/^(bigint|integer|numeric|double precision|smallint|real)$/.test(type)) return 1;
  if (/^(bigint|integer)\[\]$/.test(type)) return [1];
  if (type === "boolean") return true;
  if (type === "jsonb" || type === "json") {
    return JSON.stringify({ id: 1, username: "someone", name: text, title: text, text, ids: [1], rows: [{ id: 1, name: text }], filter: { q: text }, q: text, kind: text });
  }
  if (/^timestamp|^date$/.test(type)) return "2027-01-01";
  if (/^time/.test(type)) return "10:00";
  if (type === "uuid") return "00000000-0000-4000-8000-000000000000";
  return null;
};
// Calls it as the app does (as anon), and takes it back whatever it did.
const call = async (f, sign, text) => {
  const args = f.names.map((n, i) => (n === "p_token" ? sign : valueFor(f.types[i], text)));
  const list = f.names.map((n, i) => `${n} => $${i + 1}::${f.types[i]}`).join(", ");
  await db.exec("begin; set local role anon; set local statement_timeout = '10s'");
  try {
    await db.query("select set_config('request.path', $1, true)", [`/rpc/${f.name}`]);
    const r = await db.query(`select to_jsonb(x) as v from public.${f.name}(${list}) x`, args);
    return { value: r.rows.map((x) => x.v) };
  } catch (e) {
    return { error: e.message, code: e.code };
  } finally {
    await db.exec("rollback");
  }
};
const wrong = [];
const nothing = (v) => v === null || v === false || v === "" ||
  (typeof v === "object" && Object.values(v).every(nothing));

// ---- No sign-in, and a made-up one -------------------------------------------------
// Ending one that isn't there is fine; so is reporting a crash before
// anyone signed in, which only writes.
const quiet = new Set(["admin_logout", "user_logout", "report_error"]);
for (const f of open.filter((f) => f.names.includes("p_token"))) {
  for (const sign of [null, "", "0".repeat(64)]) {
    const r = await call(f, sign, "someone");
    if (r.error === "not_signed_in" || quiet.has(f.name)) continue;
    wrong.push(`${f.name} with ${sign === null ? "no" : sign ? "a made-up" : "an empty"} sign-in: ${r.error ?? JSON.stringify(r.value).slice(0, 120)}`);
  }
}

// ---- Staff, where only admins may ---------------------------------------------------
for (const f of open.filter((f) => f.name.startsWith("admin_") && f.names.includes("p_token"))) {
  if (f.name === "admin_logout") continue;
  const r = await call(f, cleo, "someone");
  if (!/^(not_allowed|not_signed_in|admin_only)$/.test(r.error ?? "")) {
    wrong.push(`${f.name} as staff: ${r.error ?? JSON.stringify(r.value).slice(0, 120)}`);
  }
}

// ---- Words that try to be commands ---------------------------------------------------
// An admin gets furthest. A mistake in the command itself (42xxx) would mean
// that words became part of it.
for (const text of [
  "'; drop table private.app_users; --", "\"; select 1; --", "$$; select 1; $$", "%I %s %L", "\\'); --",
  "x' or '1'='1", "{\"a\":1}", "a\\", "*:*&|!", "{}", "[", "(((", "0", "__proto__",
]) {
  for (const f of open) {
    if (/^(user_login|user_sign_in|user_setup)$/.test(f.name) && text.length > 20) continue;
    const r = await call(f, ada, text);
    if (r.code && /^42(601|703|P01|883|P02|804|P18)|^(0A|XX|22025|2201B)/.test(r.code)) {
      wrong.push(`${f.name} given ${JSON.stringify(text)}: ${r.code} ${r.error}`);
    }
  }
}
assert.deepEqual(wrong, [], `\n${wrong.join("\n")}`);
const after = await counts();
for (const t of tables) if (!/login_|sign_in_log/.test(t)) assert.equal(after[t], before[t], `${t} changed`);

// ---- The activity log's seals ----------------------------------------------------------
await db.exec(`update private.audit_log set at = now() - interval '4 hours';
  insert into private.audit_log (at, actor, action, table_name, record_id)
  select now() - interval '3 hours' + i * interval '1 minute', 'Ada', 'changed', 'staff', i::text from generate_series(1, 90) i`);
await db.exec("select private.audit_seal()");
await db.exec(`insert into private.audit_log (at, actor, action, table_name, record_id)
  select now() - interval '30 minutes', 'Ben', 'changed', 'staff', i::text from generate_series(1, 5) i;
  insert into private.audit_log (actor, action, table_name) values ('Ben', 'changed', 'staff')`);
await db.exec("select private.audit_seal(); select private.audit_seal()");
const ok = await one("select private.audit_check()");
assert.equal(ok.ok, true);
assert.equal(ok.seals, 2);
await db.exec("set timezone = 'Africa/Nairobi'");
assert.equal((await one("select private.audit_check()")).ok, true);
for (const harm of [
  "update private.audit_log set actor = 'Someone else' where record_id = '40'",
  "delete from private.audit_log where record_id = '40'",
  "delete from private.audit_seals where id = (select min(id) + 1 from private.audit_seals); insert into private.audit_seals(from_id, to_id, rows, first_at, last_at, hash) select to_id + 1, to_id + 2, 1, now(), now(), 'x' from private.audit_seals limit 1",
]) {
  await db.exec("begin");
  await db.exec(harm);
  assert.equal((await one("select private.audit_check()")).ok, false, harm);
  await db.exec("select private.audit_check_run()");
  await db.exec("rollback");
}
console.log(`Every function: ${open.length} looked at, all good.`);
