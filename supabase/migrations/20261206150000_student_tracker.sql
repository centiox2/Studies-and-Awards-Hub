-- Student tracker: the Airtable STUDENT TRACKER table, read on a light
-- schedule (it shares Airtable's 1000 calls a month with Applications),
-- shown in the app with each student's contact person matched to their
-- account.
--
-- Who sees what:
--   * everyone signed in: the list (name, status, department, contact);
--   * a student's contact person: everything about that student;
--   * admins, directors, managers, and anyone given "sees all students":
--     everything about every student;
--   * everyone else also sees the columns an admin or manager shared.

create extension if not exists fuzzystrmatch with schema extensions;

create table if not exists private.student_config (
  id int primary key default 1 check (id = 1),
  table_id text not null,
  view_id text not null
);
insert into private.student_config (id, table_id, view_id)
  values (1, 'tblk9FZLXnbDFImTw', 'viwe98EDTUY4RpoFO')
  on conflict (id) do nothing;

create table if not exists private.student_state (
  id int primary key default 1 check (id = 1),
  cursor_at timestamptz,
  last_full_at timestamptz,
  last_ok_at timestamptz,
  last_error text,
  last_error_at timestamptz,
  -- The table's columns, in order: [{"name", "type"}].
  columns jsonb not null default '[]',
  -- Columns everyone may see (besides the list's own four).
  shared text[] not null default '{}'
);
insert into private.student_state (id) values (1) on conflict (id) do nothing;

create table if not exists private.students (
  rec_id text primary key,
  fields jsonb not null default '{}',
  position int not null default 0,
  read_at timestamptz not null default now()
);

-- A contact name matched by hand ("Winnie" is the account Winne), when the
-- automatic match is wrong or missing. user_id null: nobody.
create table if not exists private.student_contacts (
  name text primary key,
  user_id bigint references private.app_users (id) on delete cascade
);

alter table private.app_users
  add column if not exists sees_all_students boolean not null default false;

-- The tracker's own column names.
create or replace function private.student_col(p_key text)
returns text language sql immutable set search_path = '' as $$
  select case p_key
    when 'name' then 'Student Name'
    when 'contact' then 'POC'
    when 'department' then 'Assigned department'
    when 'status' then 'Status'
  end;
$$;

-- "Visa (Tina)" -> ('Tina', true); "Joy" -> ('Joy', false).
create or replace function private.student_contact_name(p_poc text)
returns table (name text, visa boolean)
language sql immutable set search_path = '' as $$
  select btrim(case when btrim(coalesce(p_poc, '')) ~* '^visa\s*\(.*\)$'
                    then regexp_replace(btrim(p_poc), '^visa\s*\((.*)\)$', '\1', 'i')
                    else coalesce(p_poc, '') end),
         btrim(coalesce(p_poc, '')) ~* '^visa\s*\(.*\)$';
$$;

-- The account a contact name means: matched by hand first; then the one
-- active account whose first name is the same; then the one that is one
-- letter away ("Winnie" / "Winne"), for names of four letters or more.
create or replace function private.student_contact_user(p_name text)
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare
  n text := lower(btrim(coalesce(p_name, '')));
  uid bigint;
  hits bigint[];
begin
  if n = '' then return null; end if;
  select c.user_id into uid from private.student_contacts c where lower(c.name) = n;
  if found then return uid; end if;
  select array_agg(u.id) into hits from private.app_users u
    where u.active and lower(split_part(btrim(u.full_name), ' ', 1)) = n;
  if array_length(hits, 1) = 1 then return hits[1]; end if;
  if hits is not null or length(n) < 4 then return null; end if;
  select array_agg(u.id) into hits from private.app_users u
    where u.active
      and extensions.levenshtein(lower(split_part(btrim(u.full_name), ' ', 1)), n) = 1;
  if array_length(hits, 1) = 1 then return hits[1]; end if;
  return null;
end $$;

-- Reads the tracker from Airtable: everything (with its columns), or only
-- what changed since the last read. Returns {calls, read, full}.
create or replace function private.students_fetch(p_full boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  base text;
  c private.student_config;
  s private.student_state;
  v_started timestamptz := now();
  v_path text;
  v_offset text;
  v_resp jsonb;
  v_status int;
  v_calls int := 0;
  v_read int := 0;
  v_pos int := 0;
  v_next int;
  v_seen text[] := '{}';
  rec jsonb;
begin
  select base_id into base from private.airtable_config where id = 1;
  select * into c from private.student_config where id = 1;
  select * into s from private.student_state where id = 1;
  if not p_full and s.cursor_at is null then p_full := true; end if;

  if p_full then
    -- The columns and their kinds, in the table's order.
    v_calls := v_calls + 1;
    v_resp := private.airtable_get('meta/bases/' || base || '/tables');
    if (v_resp->>'status')::int = 200 then
      update private.student_state set columns = coalesce((
        select jsonb_agg(jsonb_build_object('name', f->>'name', 'type', f->>'type')
                         order by o)
          from jsonb_array_elements(v_resp->'body'->'tables') t,
               jsonb_array_elements(t->'fields') with ordinality as x(f, o)
         where t->>'id' = c.table_id), '[]')
       where id = 1;
    end if;
  end if;
  select coalesce(max(position), -1) + 1 into v_next from private.students;

  loop
    v_path := base || '/' || c.table_id || '?view=' || c.view_id || '&pageSize=100';
    if not p_full then
      v_path := v_path || '&filterByFormula=' || extensions.urlencode(format(
        'IS_AFTER(LAST_MODIFIED_TIME(), ''%s'')',
        to_char((s.cursor_at - interval '1 minute') at time zone 'UTC',
                'YYYY-MM-DD"T"HH24:MI:SS.000"Z"')));
    end if;
    if v_offset is not null then
      v_path := v_path || '&offset=' || extensions.urlencode(v_offset);
    end if;
    v_calls := v_calls + 1;
    v_resp := private.airtable_get(v_path);
    v_status := (v_resp->>'status')::int;
    if v_status <> 200 then
      raise exception '%', case
        when v_status in (401, 403) then 'airtable_token_rejected'
        when v_status = 404 then 'airtable_not_found'
        when v_status = 429 then 'airtable_limit'
        else 'airtable_error_' || v_status end
        using errcode = 'P0001', hint = 'airtable_calls=' || v_calls;
    end if;
    for rec in select value from jsonb_array_elements(v_resp->'body'->'records') loop
      v_read := v_read + 1;
      v_seen := v_seen || (rec->>'id');
      insert into private.students as r (rec_id, fields, position, read_at)
        values (rec->>'id', coalesce(rec->'fields', '{}'),
                case when p_full then v_pos else v_next end, v_started)
        on conflict (rec_id) do update
          set fields = excluded.fields, read_at = excluded.read_at,
              position = case when p_full then excluded.position else r.position end;
      if p_full then v_pos := v_pos + 1; else v_next := v_next + 1; end if;
    end loop;
    v_offset := v_resp->'body'->>'offset';
    exit when v_offset is null;
    if v_calls >= 25 then
      raise exception 'airtable_too_many_pages' using errcode = 'P0001';
    end if;
    perform pg_sleep(0.25);
  end loop;

  if p_full then
    delete from private.students where not (rec_id = any (v_seen));
  end if;
  update private.student_state
     set cursor_at = v_started, last_ok_at = now(), last_error = null,
         last_full_at = case when p_full then v_started else last_full_at end
   where id = 1;
  return jsonb_build_object('calls', v_calls, 'read', v_read, 'full', p_full);
end $$;

-- Runs a read and notes how it went. Students stop at 650 calls a month
-- (980 for one asked for by hand), leaving the rest to Applications.
create or replace function private.students_run(p_full boolean, p_manual boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  used int := private.airtable_calls_this_month();
  r jsonb;
  v_msg text;
begin
  if used >= (case when p_manual then 980 else 650 end) then
    return jsonb_build_object('skipped', 'budget', 'calls_this_month', used);
  end if;
  begin
    r := private.students_fetch(p_full);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    update private.student_state
       set last_error = v_msg, last_error_at = now() where id = 1;
    return jsonb_build_object('error', v_msg);
  end;
  return r;
end $$;

create or replace function private.students_scheduled(p_kind text)
returns jsonb language sql security definer set search_path = '' as $$
  select private.students_run(p_kind = 'full');
$$;

-- What the caller may do: (user id, sees everything, may manage).
create or replace function private.student_access(p_token text)
returns table (uid bigint, sees_all boolean, manages boolean)
language plpgsql security definer set search_path = '' as $$
declare
  u private.app_users;
begin
  select * into u from private.app_users where id = private.token_user(p_token);
  if u.pages is not null and not ('students' = any (u.pages)) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  uid := u.id;
  manages := u.role = 'admin' or u.report_access = 'manager';
  sees_all := manages or u.role = 'director' or u.sees_all_students;
  return next;
end $$;

-- Everything Student tracker opens with.
create or replace function public.students_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  keep text[];
  result jsonb;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  keep := array[private.student_col('name'), private.student_col('contact'),
                private.student_col('department'), private.student_col('status')]
          || s.shared;

  with rows as (
    select st.rec_id, st.fields, st.position,
           cn.name as contact_name, cn.visa,
           private.student_contact_user(cn.name) as contact_id
      from private.students st,
           lateral private.student_contact_name(
             private.airtable_text(st.fields->private.student_col('contact'))) cn
  )
  select jsonb_build_object(
    'columns', s.columns,
    'shared', to_jsonb(s.shared),
    'me', a.uid,
    'sees_all', a.sees_all,
    'manages', a.manages,
    'last_ok_at', s.last_ok_at,
    'last_full_at', s.last_full_at,
    'last_error', case when a.manages then s.last_error end,
    'calls_this_month', case when a.manages then private.airtable_calls_this_month() end,
    'students', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.rec_id,
        'contact_name', r.contact_name,
        'contact_id', r.contact_id,
        'visa', r.visa,
        'full', a.sees_all or coalesce(r.contact_id = a.uid, false),
        'fields', case when a.sees_all or coalesce(r.contact_id = a.uid, false) then r.fields
                       else (select coalesce(jsonb_object_agg(k, v), '{}')
                               from jsonb_each(r.fields) e(k, v)
                              where k = any (keep)) end)
        order by r.position)
      from rows r), '[]'),
    -- For the admin and managers: who sees everything, and the names.
    'people', case when a.manages then coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', u.id, 'name', u.full_name, 'role', u.role,
        'access', u.report_access, 'sees_all', u.sees_all_students)
        order by u.full_name)
      from private.app_users u where u.active), '[]') end,
    'contacts', case when a.manages then coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', x.name, 'students', x.n,
        'user_id', private.student_contact_user(x.name),
        'by_hand', exists (select 1 from private.student_contacts c
                            where lower(c.name) = lower(x.name)))
        order by x.n desc)
      -- "Whitney" and "whitney" are one name.
      from (select min(r.contact_name) as name, count(*) n from rows r
             where r.contact_name <> '' group by lower(r.contact_name)) x), '[]') end
  ) into result;
  return result;
end $$;

-- The admin or a manager: which columns everyone sees, who sees all
-- students ([{id, sees_all}]), and contact names matched by hand
-- ([{name, user_id}], user_id null for "nobody"; "auto" drops the match).
create or replace function public.students_settings_save(
  p_token text, p_shared text[], p_people jsonb, p_contacts jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  a record;
  x jsonb;
begin
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if p_shared is not null then
    update private.student_state set shared = (
      select coalesce(array_agg(distinct c), '{}') from unnest(p_shared) c
       where c is not null and btrim(c) <> '') where id = 1;
  end if;
  for x in select value from jsonb_array_elements(coalesce(p_people, '[]')) loop
    update private.app_users set sees_all_students = coalesce((x->>'sees_all')::boolean, false)
     where id = (x->>'id')::bigint;
  end loop;
  for x in select value from jsonb_array_elements(coalesce(p_contacts, '[]')) loop
    if x->>'user_id' = 'auto' then
      delete from private.student_contacts where lower(name) = lower(x->>'name');
    else
      insert into private.student_contacts (name, user_id)
        values (btrim(x->>'name'), nullif(x->>'user_id', '')::bigint)
        on conflict (name) do update set user_id = excluded.user_id;
    end if;
  end loop;
end $$;

-- The admin or a manager reads it now (full: everything, 9 calls).
create or replace function public.students_sync_now(p_token text, p_full boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
begin
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return private.students_run(p_full, true);
end $$;

revoke all on function
  private.students_fetch(boolean), private.students_run(boolean, boolean),
  private.students_scheduled(text), private.student_access(text),
  private.student_contact_user(text) from public, anon, authenticated;
revoke all on function
  public.students_list(text),
  public.students_settings_save(text, text[], jsonb, jsonb),
  public.students_sync_now(text, boolean) from public;
grant execute on function
  public.students_list(text),
  public.students_settings_save(text, text[], jsonb, jsonb),
  public.students_sync_now(text, boolean) to anon, authenticated;

-- 9 am, 1 pm and 5 pm on weekdays (Nairobi): what changed. Mondays at
-- 2:30 am: everything, which also drops rows deleted in Airtable.
select cron.schedule('students-changes', '0 6,10,14 * * 1-5',
  $$select private.students_scheduled('changes')$$);
select cron.schedule('students-weekly', '30 23 * * 0',
  $$select private.students_scheduled('full')$$);
