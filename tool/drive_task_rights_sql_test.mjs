import { PGlite } from "npm:@electric-sql/pglite@0.5.16";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

// What Drive knows of the person, and whose word the students on a task
// are. The helpers, and the part of report_save around the change, are
// stand-ins here (the live function is long: the migration edits it).
const db = new PGlite();
const read = (name) => readFileSync(`supabase/migrations/${name}`, "utf8");
await db.exec(`
create role anon;
create role authenticated;
create role service_role;
create schema private;
create table private.app_users(id bigint primary key, role text, pages text[], blocked text[]);
insert into private.app_users values
  (1, 'admin', null, '{}'), (2, 'team', null, '{}'), (3, 'team', null, '{drive_folders}');
create table private.students(rec_id text, contact bigint);
create table private.drive_folders(rec_id text, folder_id text);
insert into private.students values ('recA', 2);
insert into private.drive_folders values ('recA', 'folder-a');
create function private.token_user(p text) returns bigint language sql as
  $$ select substr(p, 7)::bigint $$;
create function private.user_sees_all_students(p bigint) returns boolean language sql as
  $$ select p = 1 $$;
create function private.student_contact_user(p bigint) returns bigint language sql as
  $$ select p $$;
create function private.account_may(p_user bigint, p_action text) returns boolean language sql as
  $$ select not (p_action = any (blocked)) from private.app_users where id = p_user $$;
create table public.activity_reports(
  id bigint primary key, user_id bigint, assigned_by bigint, reference text, status text,
  more_reviewers bigint[] default '{}');
insert into public.activity_reports values
  (10, 2, 1, 'Amina', 'to_do'), (11, 2, null, 'Amina', 'to_do');
create function private.patch_function(p_function regprocedure, p_edits text[][])
returns void language plpgsql set search_path to '' as $$
declare
  src text := pg_get_functiondef(p_function);
  i int;
begin
  for i in 1 .. array_length(p_edits, 1) loop
    if position(p_edits[i][1] in src) = 0 then
      raise exception 'patch % of % no longer matches', i, p_function;
    end if;
    src := replace(src, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute src;
end $$;
create function public.report_save(p_token text, p_report jsonb)
returns text language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
  before public.activity_reports;
  v_role text;
  v_more bigint[];
  v_has_reviewers boolean := false;
  v_reference text := p_report->>'reference';
begin
  select * into before from public.activity_reports where id = (p_report->>'id')::bigint;
  v_role := case when before.assigned_by is null then 'own'
                 when before.assigned_by = me then 'assigner' else 'doer' end;
    if not v_has_reviewers then v_more := before.more_reviewers; end if;
  update public.activity_reports set reference = v_reference, status = p_report->>'status'
   where id = before.id;
  return v_reference;
end $$;
`);
for (const name of ["20270113090100_drive_who_may_link.sql", "20270113090200_task_students_kept.sql"]) {
  await db.exec(read(name));
  await db.exec(read(name)); // twice: nothing changes
}
const scalar = async (sql, args = []) =>
  Object.values((await db.query(sql, args)).rows[0])[0];
const who = (id) => scalar("select public.drive_who($1)", [`token-${id}`]);
assert.deepEqual(await who(1), {
  uid: 1, admin: true, students: true, reports: true, sees_all: true, may_link: true, folders: [],
});
assert.equal((await who(2)).may_link, true);
assert.deepEqual((await who(2)).folders, ["folder-a"]);
assert.equal((await who(3)).may_link, false);
assert.equal(
  await scalar("select has_function_privilege('anon', 'public.drive_who(text)', 'execute')"),
  false,
);

const save = (token, id, reference, status) =>
  scalar("select public.report_save($1, $2)", [
    token, JSON.stringify({ id, reference, status }),
  ]);
// Whoever does it: their status is saved, the students stay.
assert.equal(await save("token-2", 10, "Brian", "in_progress"), "Amina");
assert.equal(await scalar("select status from public.activity_reports where id = 10"), "in_progress");
// Whoever gave it, and someone's own task: changed.
assert.equal(await save("token-1", 10, "Brian", "to_do"), "Brian");
assert.equal(await save("token-2", 11, "Brian", "to_do"), "Brian");
console.log("Drive and task rights: ok");
