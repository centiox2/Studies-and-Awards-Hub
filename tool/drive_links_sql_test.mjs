import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// Drive files linked to a task (nothing uploaded): the helpers they use
// are stand-ins here; this checks who may link, what's refused, that the
// same file isn't linked twice and that only the server may call it.
const db = new PGlite();
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.app_users(id bigint primary key, full_name text);
insert into private.app_users values (1, 'Mary Wanjiru'), (2, 'Kevin Otieno'), (3, 'No Reports');
create function private.token_user(p text) returns bigint language plpgsql as
  $$begin return nullif(regexp_replace(coalesce(p, ''), '\\D', '', 'g'), '')::bigint; end$$;
create function private.require_page(p text, page text) returns void language plpgsql as
  $$begin if p = 'token-3' then raise exception 'no_access' using errcode = '42501'; end if; end$$;
create table public.activity_reports(id bigint primary key, user_id bigint, assigned_by bigint);
insert into public.activity_reports values (10, 1, null), (11, 2, null);
create function private.can_see_task(me bigint, r public.activity_reports) returns boolean
  language plpgsql as $$begin return coalesce(r.user_id = me or r.assigned_by = me, false); end$$;
create function private.risky_file_name(n text) returns boolean language plpgsql as
  $$begin return coalesce(lower(n) like '%.exe', false); end$$;
create table public.report_files(
  id bigint generated always as identity primary key,
  report_id bigint not null, user_id bigint, name text not null,
  mime text not null, size int not null, data bytea, drive_id text,
  created_at timestamptz not null default now(),
  constraint report_files_has_data check (data is not null or drive_id is not null));
`);
await db.exec(
  readFileSync("supabase/migrations/20270105090000_drive_task_links.sql", "utf8"),
);

const call = async (token, report, name, id, size = 1234) =>
  (await db.query(
    "select public.drive_task_file_link($1, $2, $3, 'application/pdf', $4, $5) as f",
    [token, report, name, size, id],
  )).rows[0].f;
const refused = async (promise, code) => {
  await assert.rejects(promise, (e) => {
    assert.match(String(e.message), new RegExp(code));
    return true;
  });
};

const id = "1AbCdEfGhIjKlMnOpQrStUv";
const f = await call("token-1", 10, "  Passport scan.pdf ", id);
assert.equal(f.name, "Passport scan.pdf");
assert.equal(f.linked, true);
assert.equal(f.drive, true);
assert.equal(f.drive_id, id);
assert.equal(f.user_name, "Mary Wanjiru");
assert.equal(f.size, 1234);

// The same file again on the same task: the one already there.
const again = await call("token-1", 10, "Passport scan.pdf", id);
assert.equal(again.id, f.id);
assert.equal(
  Number((await db.query("select count(*) as n from public.report_files")).rows[0].n),
  1,
);

// Someone else's task, no page, a risky name, a bad id, no name.
await refused(call("token-2", 10, "a.pdf", id), "not_allowed");
await refused(call("token-1", 99, "a.pdf", id), "not_allowed");
await refused(call("token-3", 10, "a.pdf", id), "no_access");
await refused(call("token-1", 10, "setup.exe", "2AbCdEfGhIjKlMnOpQr"), "blocked_file_type");
await refused(call("token-1", 10, "a.pdf", "../etc"), "bad_file");
await refused(call("token-1", 10, "   ", "2AbCdEfGhIjKlMnOpQr"), "file_name_required");

// A huge size is capped rather than failing.
const big = await call("token-1", 10, "big.mov", "3AbCdEfGhIjKlMnOpQr", 9e12);
assert.equal(big.size, 2147483647);

// At most 20 files on a task.
for (let i = 0; i < 18; i++) {
  await call("token-1", 10, `f${i}.pdf`, `4AbCdEfGhIjKlMn${String(i).padStart(4, "0")}`);
}
await refused(call("token-1", 10, "one-more.pdf", "5AbCdEfGhIjKlMnOpQr"), "too_many_files");
// ...but a file already there is still found.
assert.equal((await call("token-1", 10, "x.pdf", id)).id, f.id);

// Uploaded files still read as not linked.
await db.exec(`insert into public.report_files (report_id, user_id, name, mime, size, data)
  values (11, 2, 'note.txt', 'text/plain', 2, 'hi')`);
const up = (await db.query(
  "select private.report_file_json(f) as j from public.report_files f where name = 'note.txt'",
)).rows[0].j;
assert.equal(up.linked, false);
assert.equal(up.drive, false);
assert.equal(up.drive_id, null);

// Only the server (the google-drive function) may call it.
const may = async (role) =>
  (await db.query(
    "select has_function_privilege($1, 'public.drive_task_file_link(text, bigint, text, text, bigint, text)', 'execute') as ok",
    [role],
  )).rows[0].ok;
assert.equal(await may("anon"), false);
assert.equal(await may("authenticated"), false);
assert.equal(await may("service_role"), true);

console.log("drive task links: ok");
