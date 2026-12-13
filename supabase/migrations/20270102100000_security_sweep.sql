-- Security sweep (2026-12-13). Three holes for someone with a staff login,
-- plus guessing passwords from outside:
--
-- 1. Google Drive only checked that someone could open Student tracker,
--    not that they may see that client. Student tracker itself shows a
--    client's details only to managers, directors, "sees every client"
--    people and the client's own contact; Drive now follows the same rule.
--    A task shows a client's folder when the person may see that client,
--    or when someone else who may gave them the task.
-- 2. Program and script files (.exe, .bat, .lnk, .hta, …) could be
--    attached to a task and opened on a colleague's computer. They're now
--    refused.
-- 3. Sign-in only limited wrong passwords per account. Each internet
--    address now gets 20 wrong passwords in 15 minutes, then waits 15
--    minutes (the office shares one address, so the limit stays generous).

-- Who sees every client: the same rule as private.student_access.
create or replace function private.user_sees_all_students(p_uid bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select u.role in ('admin', 'director') or u.report_access = 'manager'
           or coalesce(u.sees_all_students, false)
      from private.app_users u where u.id = p_uid and u.active), false);
$$;

-- May this person see this client's details (and so their Drive folder)?
create or replace function private.may_see_student(p_uid bigint, p_rec text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_uid is not null and (
    private.user_sees_all_students(p_uid)
    or exists (select 1 from private.students s
                where s.rec_id = p_rec
                  and private.student_contact_user(s.contact) = p_uid));
$$;

-- A file name Windows would run instead of open. Trailing dots and spaces
-- are dropped first, as Windows does ("x.exe." runs as x.exe).
create or replace function private.risky_file_name(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select lower(substring(rtrim(coalesce(p_name, ''), '. ') from '\.([^.]+)$'))
    = any (array[
      'exe','com','scr','pif','cpl','msi','msp','mst','msc','dll','sys','drv',
      'bat','cmd','ps1','ps1xml','ps2','psc1','psm1','psd1','vb','vbs','vbe',
      'js','jse','ws','wsf','wsc','wsh','hta','lnk','url','scf','inf','reg',
      'jar','application','appref-ms','appx','appxbundle','msix','msixbundle',
      'gadget','chm','iso','img','vhd','vhdx','apk','sh','settingcontent-ms',
      'library-ms','search-ms','xll','xlam','ppam'
    ]);
$$;

-- Drive's view of the person: adds whether they see every client and,
-- when they don't, the folders of the clients they're the contact for.
create or replace function public.drive_who(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.app_users;
  v_all boolean;
begin
  select * into u from private.app_users where id = private.token_user(p_token);
  v_all := private.user_sees_all_students(u.id);
  return jsonb_build_object(
    'uid', u.id,
    'admin', u.role = 'admin',
    'students', u.pages is null or 'students' = any (u.pages),
    'reports', u.pages is null or 'dailyReports' = any (u.pages),
    'sees_all', v_all,
    'folders', case when v_all then '[]'::jsonb else coalesce((
      select jsonb_agg(f.folder_id)
        from private.drive_folders f
        join private.students s on s.rec_id = f.rec_id
       where private.student_contact_user(s.contact) = u.id), '[]'::jsonb) end);
end $$;

create or replace function public.drive_student(p_token text, p_rec text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  a record;
  st private.students;
  f private.drive_folders;
begin
  select * into a from private.student_access(p_token);
  select * into st from private.students where rec_id = p_rec;
  if st.rec_id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (a.sees_all or private.student_contact_user(st.contact) = a.uid) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  select * into f from private.drive_folders where rec_id = p_rec;
  return jsonb_build_object(
    'rec', st.rec_id, 'name', coalesce(st.name, ''),
    'department', coalesce(st.department, ''),
    'folder_id', f.folder_id, 'folder_name', f.folder_name,
    'destination', f.destination);
end $$;

create or replace function public.drive_student_link(
  p_token text, p_rec text, p_folder text, p_name text default '',
  p_destination text default '')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a record;
  st private.students;
begin
  select * into a from private.student_access(p_token);
  select * into st from private.students where rec_id = p_rec;
  if st.rec_id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (a.sees_all or private.student_contact_user(st.contact) = a.uid) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if p_folder is null then
    delete from private.drive_folders where rec_id = p_rec;
    return;
  end if;
  -- Someone who doesn't see every client can't take another client's
  -- folder for their own (it would open that client's files to them).
  if not a.sees_all and exists (
      select 1 from private.drive_folders d
       where d.folder_id = p_folder and d.rec_id <> p_rec) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  insert into private.drive_folders
      (rec_id, folder_id, folder_name, destination, linked_by)
    values (p_rec, p_folder, left(coalesce(p_name, ''), 200),
            left(coalesce(p_destination, ''), 200), a.uid)
  on conflict (rec_id) do update set
    folder_id = excluded.folder_id, folder_name = excluded.folder_name,
    destination = excluded.destination, linked_by = excluded.linked_by,
    linked_at = now();
end $$;

-- The clients a task names. "allowed": the person may see that client, or
-- someone else who may gave them the task. Only allowed ones carry a
-- folder; the edge function never looks one up for the others.
create or replace function public.drive_task_students(p_token text, p_report bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'rec', s.rec_id, 'name', s.name, 'allowed', ok.allowed,
             'folder_id', case when ok.allowed then f.folder_id end,
             'folder_name', case when ok.allowed then f.folder_name end)
           order by n.ord)
      from (
        select distinct on (lower(trim(regexp_replace(
                   x.part, '^(Applications:|Student tracker:)\s*', ''))))
               trim(regexp_replace(
                 x.part, '^(Applications:|Student tracker:)\s*', '')) as name,
               x.ord
          from unnest(string_to_array(coalesce(r.reference, ''), ' · '))
               with ordinality as x (part, ord)
         order by lower(trim(regexp_replace(
                    x.part, '^(Applications:|Student tracker:)\s*', ''))),
                  x.ord
      ) n
      join lateral (
        select * from private.students s
         where lower(s.name) = lower(n.name) and n.name <> ''
         order by (exists (select 1 from private.drive_folders d
                            where d.rec_id = s.rec_id)) desc, s.rec_id
         limit 1
      ) s on true
      cross join lateral (
        select private.may_see_student(me, s.rec_id)
               or (r.assigned_by is not null and r.assigned_by <> me
                   and private.may_see_student(r.assigned_by, s.rec_id))
               as allowed
      ) ok
      left join private.drive_folders f on f.rec_id = s.rec_id),
    '[]'::jsonb);
end $$;

create or replace function public.report_file_add(
  p_token text, p_report bigint, p_name text, p_mime text, p_data text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_data bytea;
  v_name text := left(trim(coalesce(p_name, '')), 200);
  f public.report_files;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_name) = 0 then
    raise exception 'file_name_required' using errcode = '22023';
  end if;
  if private.risky_file_name(v_name) then
    raise exception 'blocked_file_type' using errcode = '22023';
  end if;
  begin
    v_data := decode(coalesce(p_data, ''), 'base64');
  exception when others then
    raise exception 'bad_file' using errcode = '22023';
  end;
  if length(v_data) = 0 then
    raise exception 'bad_file' using errcode = '22023';
  end if;
  if length(v_data) > 10 * 1024 * 1024 then
    raise exception 'file_too_big' using errcode = '22023';
  end if;
  if (select count(*) from public.report_files where report_id = p_report) >= 20 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  insert into public.report_files (report_id, user_id, name, mime, size, data)
    values (p_report, me, v_name,
            coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''),
                     'application/octet-stream'),
            length(v_data), v_data)
    returning * into f;
  return private.report_file_json(f);
end $$;

create or replace function public.drive_task_file_add(
  p_token text, p_report bigint, p_name text, p_mime text, p_size integer,
  p_drive_id text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_name text := left(trim(coalesce(p_name, '')), 200);
  f public.report_files;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_name) = 0 then
    raise exception 'file_name_required' using errcode = '22023';
  end if;
  if private.risky_file_name(v_name) then
    raise exception 'blocked_file_type' using errcode = '22023';
  end if;
  if coalesce(p_drive_id, '') !~ '^[A-Za-z0-9_-]{10,200}$' then
    raise exception 'bad_file' using errcode = '22023';
  end if;
  if (select count(*) from public.report_files where report_id = p_report) >= 20
  then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  insert into public.report_files (report_id, user_id, name, mime, size, drive_id)
    values (p_report, me, v_name,
            coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''),
                     'application/octet-stream'),
            greatest(coalesce(p_size, 0), 0), p_drive_id)
    returning * into f;
  return private.report_file_json(f);
end $$;

-- Wrong passwords per internet address. The address is the one Supabase
-- puts in sb-forwarded-for (overwritten at its edge, so a sender can't
-- choose it); without one, everything counts as one address.
create table if not exists private.login_addresses (
  address text primary key,
  failed integer not null default 0,
  window_start timestamptz not null default now(),
  locked_until timestamptz
);
alter table private.login_addresses enable row level security;
revoke all on private.login_addresses from public, anon, authenticated;

create or replace function private.login_address()
returns text
language sql
stable
set search_path = ''
as $$
  select left(coalesce(
    nullif(btrim(split_part(
      current_setting('request.headers', true)::jsonb ->> 'sb-forwarded-for',
      ',', 1)), ''),
    nullif(btrim(
      current_setting('request.headers', true)::jsonb ->> 'cf-connecting-ip'), ''),
    'unknown'), 64);
$$;

create or replace function public.user_login(
  p_username text, p_password text, p_remember boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.app_users;
  password_hash text;
  candidate text;
  tries integer;
  eligible boolean;
  v_addr text := private.login_address();
  v_lock timestamptz;
begin
  -- An address that kept guessing waits, before any password is checked.
  select locked_until into v_lock from private.login_addresses
   where address = v_addr;
  if v_lock > now() then
    return jsonb_build_object('error', 'locked');
  end if;
  select * into u from private.app_users
  where username = lower(trim(left(coalesce(p_username, ''), 256)))
  for update;
  eligible := u.id is not null and u.active and
    (u.locked_until is null or u.locked_until <= now());
  password_hash := case when eligible then u.hash else extensions.gen_salt('bf', 10) end;
  candidate := extensions.crypt(left(coalesce(p_password, ''), 1024), password_hash);
  -- Old entries go; only real accounts are noted (never unknown names).
  delete from private.sign_in_log where at < now() - interval '90 days';
  delete from private.login_addresses
   where window_start < now() - interval '1 day'
     and (locked_until is null or locked_until < now());
  if not eligible or candidate is distinct from u.hash then
    insert into private.login_addresses as l (address, failed, window_start)
      values (v_addr, 1, now())
    on conflict (address) do update set
      failed = case when l.window_start < now() - interval '15 minutes'
                    then 1 else l.failed + 1 end,
      window_start = case when l.window_start < now() - interval '15 minutes'
                          then now() else l.window_start end,
      locked_until = null
    returning failed into tries;
    if tries >= 20 then
      update private.login_addresses
         set failed = 0, window_start = now(),
             locked_until = now() + interval '15 minutes'
       where address = v_addr;
    end if;
  end if;
  if not eligible then
    if u.id is not null then
      insert into private.sign_in_log (user_id, ok) values (u.id, false);
    end if;
    return jsonb_build_object('error', 'wrong_password');
  end if;
  if candidate is distinct from u.hash then
    tries := u.failed_attempts + 1;
    update private.app_users
      set failed_attempts = case when tries >= 5 then 0 else tries end,
          locked_until = case when tries >= 5 then now() + interval '15 minutes' end
      where id = u.id;
    insert into private.sign_in_log (user_id, ok) values (u.id, false);
    return jsonb_build_object('error', 'wrong_password');
  end if;
  update private.app_users
    set failed_attempts = 0, locked_until = null, last_sign_in = now()
    where id = u.id;
  insert into private.sign_in_log (user_id, ok) values (u.id, true);
  return jsonb_build_object('token', private.new_user_token(u.id, p_remember),
                            'user', private.user_json(u.id));
end $$;

-- Helpers stay private; the Drive functions stay for the edge function.
revoke all on function private.user_sees_all_students(bigint) from public, anon, authenticated;
revoke all on function private.may_see_student(bigint, text) from public, anon, authenticated;
revoke all on function private.risky_file_name(text) from public, anon, authenticated;
revoke all on function private.login_address() from public, anon, authenticated;
revoke all on function public.drive_who(text) from public, anon, authenticated;
revoke all on function public.drive_student(text, text) from public, anon, authenticated;
revoke all on function public.drive_student_link(text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.drive_task_students(text, bigint) from public, anon, authenticated;
revoke all on function public.drive_task_file_add(text, bigint, text, text, integer, text) from public, anon, authenticated;
grant execute on function public.drive_who(text) to service_role;
grant execute on function public.drive_student(text, text) to service_role;
grant execute on function public.drive_student_link(text, text, text, text, text) to service_role;
grant execute on function public.drive_task_students(text, bigint) to service_role;
grant execute on function public.drive_task_file_add(text, bigint, text, text, integer, text) to service_role;
revoke all on function public.report_file_add(text, bigint, text, text, text) from public;
grant execute on function public.report_file_add(text, bigint, text, text, text) to anon, authenticated;
revoke all on function public.user_login(text, text, boolean) from public;
grant execute on function public.user_login(text, text, boolean) to anon, authenticated;
