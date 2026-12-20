-- A task's file can be a link to a file already in the office Google
-- Drive: nothing is uploaded, and whoever can see the task opens the file
-- from Drive. Only the google-drive function adds these, after checking
-- the person may reach the file (files in a client's folder only for
-- those who may see that client).

alter table public.report_files
  add column if not exists linked boolean not null default false;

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
    'created_at', f.created_at, 'drive', f.drive_id is not null,
    'drive_id', f.drive_id, 'linked', f.linked);
$$;

create or replace function public.drive_task_file_link(
  p_token text, p_report bigint, p_name text, p_mime text, p_size bigint,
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
  -- The same Drive file twice on one task: the one already there.
  select * into f from public.report_files
    where report_id = p_report and drive_id = p_drive_id
    order by id limit 1;
  if f.id is not null then
    return private.report_file_json(f);
  end if;
  if (select count(*) from public.report_files where report_id = p_report) >= 20
  then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  insert into public.report_files
      (report_id, user_id, name, mime, size, drive_id, linked)
    values (p_report, me, v_name,
            coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''),
                     'application/octet-stream'),
            least(greatest(coalesce(p_size, 0), 0), 2147483647)::integer,
            p_drive_id, true)
    returning * into f;
  return private.report_file_json(f);
end $$;

revoke all on function public.drive_task_file_link(text, bigint, text, text, bigint, text)
  from public, anon, authenticated;
grant execute on function public.drive_task_file_link(text, bigint, text, text, bigint, text)
  to service_role;
