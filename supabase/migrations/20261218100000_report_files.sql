-- Daily reports, 3.3.0: files attached to a task.
-- Kept in the database itself (bytea), so a dump or a move to another
-- server carries them, and reached only through these functions: the
-- app signs in with its own tokens, not Supabase auth, so storage rules
-- couldn't tell who's asking. Whoever can see a task can see and add
-- its files; the person who added one, or an admin, can remove it.
-- 10 MB a file, 20 files a task.

create table if not exists public.report_files (
  id bigserial primary key,
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint not null,
  name text not null,
  mime text not null default 'application/octet-stream',
  size int not null,
  data bytea not null,
  created_at timestamptz not null default now()
);
create index if not exists report_files_report on public.report_files (report_id);
alter table public.report_files enable row level security;
revoke all on public.report_files from anon, authenticated;
revoke all on sequence public.report_files_id_seq from anon, authenticated;

-- A file's details, without its contents.
create or replace function private.report_file_json(f public.report_files)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $$
  select jsonb_build_object(
    'id', f.id, 'report_id', f.report_id, 'user_id', f.user_id,
    'user_name', (select full_name from private.app_users where id = f.user_id),
    'name', f.name, 'mime', f.mime, 'size', f.size,
    'created_at', f.created_at);
$$;

create or replace function public.report_files(p_token text, p_report bigint)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(private.report_file_json(f) order by f.id)
                     from public.report_files f where f.report_id = p_report),
                  '[]'::jsonb);
end $function$;

create or replace function public.report_file_add(p_token text, p_report bigint,
    p_name text, p_mime text, p_data text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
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
end $function$;

create or replace function public.report_file_get(p_token text, p_file bigint)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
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
    || jsonb_build_object('data', encode(f.data, 'base64'));
end $function$;

create or replace function public.report_file_delete(p_token text, p_file bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  f public.report_files;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into f from public.report_files where id = p_file for update;
  if f.id is null then return; end if;
  if not (f.user_id = me
          or (select role from private.app_users where id = me) = 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.report_files where id = p_file;
end $function$;

-- How many files a task has, on its card.
create or replace function private.report_json(r public.activity_reports)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select to_jsonb(r) || jsonb_build_object(
    'user_name', (select full_name from private.app_users where id = r.user_id),
    'department_name', (select name from public.departments where id = r.department_id),
    'assigned_by_name', (select full_name from private.app_users where id = r.assigned_by),
    'reviewed_by_name', (select full_name from private.app_users where id = r.reviewed_by),
    'comment_count', (select count(*) from public.report_comments c
                      where c.report_id = r.id and c.kind = 'comment'),
    'file_count', (select count(*) from public.report_files f
                   where f.report_id = r.id),
    'last_review_note', (select c.body from public.report_comments c
                         where c.report_id = r.id and c.kind in ('approved', 'returned')
                         order by c.id desc limit 1));
$function$;

-- As the other report functions: the app's roles only (report_pin and
-- report_open, added earlier, too).
revoke all on function public.report_pin(text, bigint, boolean) from public;
revoke all on function public.report_open(text, bigint) from public;
grant execute on function public.report_pin(text, bigint, boolean) to anon, authenticated;
grant execute on function public.report_open(text, bigint) to anon, authenticated;
revoke all on function public.report_files(text, bigint) from public;
revoke all on function public.report_file_add(text, bigint, text, text, text) from public;
revoke all on function public.report_file_get(text, bigint) from public;
revoke all on function public.report_file_delete(text, bigint) from public;
grant execute on function public.report_files(text, bigint) to anon, authenticated;
grant execute on function public.report_file_add(text, bigint, text, text, text) to anon, authenticated;
grant execute on function public.report_file_get(text, bigint) to anon, authenticated;
grant execute on function public.report_file_delete(text, bigint) to anon, authenticated;
