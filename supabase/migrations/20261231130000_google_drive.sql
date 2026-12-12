-- Google Drive: the office's one Google account, connected once by an admin.
-- The google-drive edge function talks to Drive; the app never sees Google's
-- keys. Everything here is for that function only (service role): the
-- app's own sign-in token is passed in and checked by these functions.

-- The connection. Google's long-lived key is kept in the vault (encrypted);
-- this row only says whose Drive it is and which folder holds the clients.
create table if not exists private.drive_account (
  id boolean primary key default true check (id),
  email text,
  secret_id uuid,
  access_token text,
  access_expires timestamptz,
  root_id text,
  root_name text,
  connected_by bigint references private.app_users (id) on delete set null,
  connected_at timestamptz
);
alter table private.drive_account enable row level security;

-- One-time codes for "Connect Google Drive" (15 minutes; only the hash).
create table if not exists private.drive_states (
  state_hash text primary key,
  user_id bigint not null references private.app_users (id) on delete cascade,
  expires_at timestamptz not null
);
alter table private.drive_states enable row level security;

-- Each client's Drive folder (Student tracker record → folder).
create table if not exists private.drive_folders (
  rec_id text primary key,
  folder_id text not null,
  folder_name text not null default '',
  destination text not null default '',
  linked_by bigint references private.app_users (id) on delete set null,
  linked_at timestamptz not null default now()
);
alter table private.drive_folders enable row level security;

-- A task's file can live in Drive (in its client's folder) instead.
alter table public.report_files add column if not exists drive_id text;
alter table public.report_files alter column data drop not null;
alter table public.report_files drop constraint if exists report_files_has_data;
alter table public.report_files
  add constraint report_files_has_data
  check (data is not null or drive_id is not null);

create or replace function private.report_file_json(f public.report_files)
returns jsonb
language sql
stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', f.id, 'report_id', f.report_id, 'user_id', f.user_id,
    'user_name', (select full_name from private.app_users where id = f.user_id),
    'name', f.name, 'mime', f.mime, 'size', f.size,
    'created_at', f.created_at, 'drive', f.drive_id is not null);
$$;

create or replace function public.report_file_get(p_token text, p_file bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
  f public.report_files;
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into f from public.report_files where id = p_file;
  select * into r from public.activity_reports where id = f.report_id;
  if f.id is null or r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return private.report_file_json(f)
    || jsonb_build_object('data', encode(f.data, 'base64'),
                          'drive_id', f.drive_id);
end $$;

-- Who is asking: their id, whether they're an admin, which pages they open.
create or replace function public.drive_who(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.app_users;
begin
  select * into u from private.app_users where id = private.token_user(p_token);
  return jsonb_build_object(
    'uid', u.id,
    'admin', u.role = 'admin',
    'students', u.pages is null or 'students' = any (u.pages),
    'reports', u.pages is null or 'dailyReports' = any (u.pages));
end $$;

-- The connection, with Google's key (for the edge function only).
create or replace function public.drive_account_get()
returns jsonb
language sql
security definer
set search_path = ''
as $$
  select coalesce((
    select to_jsonb(a) - 'secret_id'
      || jsonb_build_object('refresh_token', (
           select s.decrypted_secret from vault.decrypted_secrets s
            where s.id = a.secret_id))
      from private.drive_account a where a.id), '{}'::jsonb);
$$;

-- Changes the connection: only the keys given. "refresh_token" goes to the
-- vault; null there (or "disconnect") forgets the account.
create or replace function public.drive_account_save(p jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a private.drive_account;
begin
  insert into private.drive_account (id) values (true) on conflict do nothing;
  select * into a from private.drive_account where id for update;
  if p ? 'refresh_token' then
    if p->>'refresh_token' is null then
      if a.secret_id is not null then
        delete from vault.secrets where id = a.secret_id;
      end if;
      a.secret_id := null;
      a.access_token := null;
      a.access_expires := null;
    elsif a.secret_id is null then
      a.secret_id := vault.create_secret(
        p->>'refresh_token', 'google_drive_refresh_token',
        'S&A Hub: the office Google Drive');
    else
      perform vault.update_secret(a.secret_id, p->>'refresh_token');
    end if;
  end if;
  if p ? 'email' then a.email := p->>'email'; end if;
  if p ? 'access_token' then a.access_token := p->>'access_token'; end if;
  if p ? 'access_expires' then
    a.access_expires := (p->>'access_expires')::timestamptz;
  end if;
  if p ? 'root_id' then a.root_id := p->>'root_id'; end if;
  if p ? 'root_name' then a.root_name := p->>'root_name'; end if;
  if p ? 'connected_by' then
    a.connected_by := (p->>'connected_by')::bigint;
  end if;
  if p ? 'connected_at' then
    a.connected_at := (p->>'connected_at')::timestamptz;
  end if;
  update private.drive_account set
    email = a.email, secret_id = a.secret_id,
    access_token = a.access_token, access_expires = a.access_expires,
    root_id = a.root_id, root_name = a.root_name,
    connected_by = a.connected_by, connected_at = a.connected_at
  where id;
  if p ? 'refresh_token' and p->>'refresh_token' is null then
    -- Forgetting the account forgets which folders were whose.
    delete from private.drive_folders;
  end if;
end $$;

-- Admins: a one-time code for Google to send back after they agree.
create or replace function public.drive_state_new(p_token text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
  s text := encode(extensions.gen_random_bytes(24), 'hex');
begin
  if (select role from private.app_users where id = me) is distinct from 'admin'
  then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from private.drive_states where expires_at < now();
  insert into private.drive_states (state_hash, user_id, expires_at)
    values (encode(extensions.digest(s, 'sha256'), 'hex'), me,
            now() + interval '15 minutes');
  return s;
end $$;

-- The admin a code was made for (it then stops working), else null.
create or replace function public.drive_state_take(p_state text)
returns bigint
language sql
security definer
set search_path = ''
as $$
  delete from private.drive_states
   where state_hash = encode(extensions.digest(coalesce(p_state, ''), 'sha256'), 'hex')
     and expires_at > now()
  returning user_id;
$$;

-- A client (anyone who opens Student tracker): their name, department and
-- Drive folder when linked.
create or replace function public.drive_student(p_token text, p_rec text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  st private.students;
  f private.drive_folders;
begin
  perform private.student_access(p_token);
  select * into st from private.students where rec_id = p_rec;
  if st.rec_id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  select * into f from private.drive_folders where rec_id = p_rec;
  return jsonb_build_object(
    'rec', st.rec_id, 'name', coalesce(st.name, ''),
    'department', coalesce(st.department, ''),
    'folder_id', f.folder_id, 'folder_name', f.folder_name,
    'destination', f.destination);
end $$;

-- Links a client to a folder (null: unlinks).
create or replace function public.drive_student_link(
  p_token text, p_rec text, p_folder text,
  p_name text default '', p_destination text default '')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a record;
begin
  select * into a from private.student_access(p_token);
  if not exists (select 1 from private.students where rec_id = p_rec) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if p_folder is null then
    delete from private.drive_folders where rec_id = p_rec;
    return;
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

-- The clients a task names (whoever may see the task), with their folders:
-- [{rec, name, folder_id, folder_name}], Student tracker names first.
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
             'rec', s.rec_id, 'name', s.name,
             'folder_id', f.folder_id, 'folder_name', f.folder_name)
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
      left join private.drive_folders f on f.rec_id = s.rec_id),
    '[]'::jsonb);
end $$;

-- A file put in Drive for a task: it shows with the task's files.
create or replace function public.drive_task_file_add(
  p_token text, p_report bigint, p_name text, p_mime text,
  p_size integer, p_drive_id text)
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

-- Only the edge function (service role) calls these.
do $$
declare
  fn text;
begin
  foreach fn in array array[
    'public.drive_who(text)',
    'public.drive_account_get()',
    'public.drive_account_save(jsonb)',
    'public.drive_state_new(text)',
    'public.drive_state_take(text)',
    'public.drive_student(text, text)',
    'public.drive_student_link(text, text, text, text, text)',
    'public.drive_task_students(text, bigint)',
    'public.drive_task_file_add(text, bigint, text, text, integer, text)'
  ] loop
    execute format('revoke all on function %s from public, anon, authenticated', fn);
    execute format('grant execute on function %s to service_role', fn);
  end loop;
end $$;
