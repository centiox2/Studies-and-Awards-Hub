-- Student tracker, faster and lighter.
--
-- students_read replaces students_list for the app (2.8.0 and later):
--   * a version for what the person would get; when the app already has
--     it, only a few small values come back ("unchanged"),
--   * short rows: the notes are cut to their latest entry (the whole notes
--     come with students_notes when a student is opened),
--   * students marked "No further tracking needed" only when asked for,
--   * each contact name is matched to an account once, not once per row.
-- students_list stays for 2.7.0 until everyone has updated.
--
-- The columns also keep Airtable's tag colours for the select options, so
-- a status looks the same in the app as in Airtable.

-- Reads the table's columns (1 Airtable call).
create or replace function private.students_read_columns()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  base text;
  c private.student_config;
  v_resp jsonb;
begin
  select base_id into base from private.airtable_config where id = 1;
  select * into c from private.student_config where id = 1;
  v_resp := private.airtable_get('meta/bases/' || base || '/tables');
  if (v_resp->>'status')::int <> 200 then
    return false;
  end if;
  update private.student_state set columns = coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'name', f->>'name',
             'type', f->>'type',
             'choices', (select jsonb_agg(jsonb_build_object(
                                  'name', ch->>'name', 'color', ch->>'color'))
                           from jsonb_array_elements(f->'options'->'choices') ch)))
           order by o)
      from jsonb_array_elements(v_resp->'body'->'tables') t,
           jsonb_array_elements(t->'fields') with ordinality as x(f, o)
     where t->>'id' = c.table_id), '[]')
   where id = 1;
  return true;
end $$;

-- As before, with the columns read by students_read_columns.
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
    v_calls := v_calls + 1;
    perform private.students_read_columns();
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

-- The newest entry of a notes field (the team writes the newest first,
-- "25/11/2026 Yego - …"): its first line, at most 240 characters.
create or replace function private.student_latest_note(p_value jsonb)
returns text language sql immutable set search_path = '' as $$
  select left(btrim(l), 240)
    from regexp_split_to_table(
           case jsonb_typeof(p_value) when 'string' then p_value #>> '{}' else '' end,
           E'\n') with ordinality as t(l, o)
   where btrim(l) <> ''
   order by o
   limit 1;
$$;

-- Changes whenever what students_read sends this person would change.
create or replace function private.students_version(
  p_uid bigint, p_sees_all boolean, p_manages boolean, p_finished boolean)
returns text language sql stable security definer set search_path = '' as $$
  select md5(concat_ws('|', 'v1',
    (select coalesce(max(read_at)::text, '') || ':' || count(*) from private.students),
    (select md5(columns::text) || ':' || array_to_string(shared, ',')
       from private.student_state where id = 1),
    (select string_agg(lower(name) || '=' || coalesce(user_id::text, ''), ','
                       order by lower(name))
       from private.student_contacts),
    (select string_agg(concat_ws(':', id, full_name, active), ',' order by id)
       from private.app_users),
    p_uid, p_sees_all, p_manages, p_finished));
$$;

-- Student tracker for the signed-in person. Rows:
--   id; n name; s status; d department; c contact name ("Tina" for
--   "Visa (Tina)"); u their account; v 1 at the visa stage; f 1 when
--   everything about them may be seen; x the other columns this person
--   may see (notes cut to the latest entry).
create or replace function public.students_read(
  p_token text, p_version text default null, p_finished boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  v text;
  meta jsonb;
  basic constant text[] := array['Student Name', 'POC', 'Assigned department', 'Status'];
  notes text[];
  v_rows jsonb;
  v_done int;
  v_done_mine int;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  p_finished := coalesce(p_finished, false);
  v := private.students_version(a.uid, a.sees_all, a.manages, p_finished);
  meta := jsonb_build_object(
    'version', v,
    'me', a.uid,
    'sees_all', a.sees_all,
    'manages', a.manages,
    'with_finished', p_finished,
    'last_ok_at', s.last_ok_at,
    'last_error', case when a.manages then s.last_error end,
    'calls_this_month', case when a.manages then private.airtable_calls_this_month() end);
  if p_version is not null and p_version = v then
    return meta || jsonb_build_object('unchanged', true);
  end if;

  select coalesce(array_agg(c->>'name'), '{}') into notes
    from jsonb_array_elements(s.columns) c
   where c->>'type' in ('multilineText', 'richText');

  with r as (
    select st.rec_id, st.fields, st.position, cn.name as cname, cn.visa,
           upper(cn.name) like 'NO FURTHER TRACKING%' as done
      from private.students st,
           lateral private.student_contact_name(private.airtable_text(st.fields->'POC')) cn
  ), m as (
    -- Each contact name once (about 30), not each of the ~800 rows.
    select lower(cname) as k, private.student_contact_user(min(cname)) as uid
      from r where cname <> '' group by lower(cname)
  ), x as (
    select r.*, m.uid,
           a.sees_all or coalesce(m.uid = a.uid, false) as everything
      from r left join m on m.k = lower(r.cname)
  )
  select
    jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', x.rec_id,
      'n', nullif(private.airtable_text(x.fields->'Student Name'), ''),
      's', nullif(private.airtable_text(x.fields->'Status'), ''),
      'd', nullif(private.airtable_text(x.fields->'Assigned department'), ''),
      'c', nullif(x.cname, ''),
      'u', x.uid,
      'v', case when x.visa then 1 end,
      'f', case when x.everything then 1 end,
      'x', (select jsonb_object_agg(e.k, case when e.k = any (notes)
                                         then to_jsonb(private.student_latest_note(e.val))
                                         else e.val end)
              from jsonb_each(x.fields) e(k, val)
             where not (e.k = any (basic))
               and (x.everything or e.k = any (s.shared)))))
      order by x.position) filter (where p_finished or not x.done),
    count(*) filter (where x.done),
    count(*) filter (where x.done and x.uid = a.uid)
    into v_rows, v_done, v_done_mine
    from x;

  return meta || jsonb_build_object(
    'columns', s.columns,
    'shared', to_jsonb(s.shared),
    'finished', v_done,
    'finished_mine', v_done_mine,
    'students', coalesce(v_rows, '[]'));
end $$;

-- The whole notes of one student, when this person may see them.
create or replace function public.students_notes(p_token text, p_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  st private.students;
  v_name text;
  v_all boolean;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  select * into st from private.students where rec_id = p_id;
  if not found then
    return '{}';
  end if;
  select cn.name into v_name
    from private.student_contact_name(private.airtable_text(st.fields->'POC')) cn;
  v_all := a.sees_all or coalesce(private.student_contact_user(v_name) = a.uid, false);
  return coalesce((
    select jsonb_object_agg(c->>'name', st.fields->(c->>'name'))
      from jsonb_array_elements(s.columns) c
     where c->>'type' in ('multilineText', 'richText')
       and st.fields ? (c->>'name')
       and (v_all or (c->>'name') = any (s.shared))), '{}');
end $$;

-- Who sees what (the admin and managers): the accounts, and each contact
-- name with the account it's matched to.
create or replace function public.students_access(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
begin
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'calls_this_month', private.airtable_calls_this_month(),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', u.id, 'name', u.full_name, 'role', u.role,
        'access', u.report_access, 'sees_all', u.sees_all_students)
        order by u.full_name)
      from private.app_users u where u.active), '[]'),
    'contacts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'name', x.name, 'students', x.n,
        'user_id', private.student_contact_user(x.name),
        'by_hand', exists (select 1 from private.student_contacts c
                            where lower(c.name) = lower(x.name)))
        order by x.n desc)
      from (select min(cn.name) as name, count(*) as n
              from private.students st,
                   lateral private.student_contact_name(
                     private.airtable_text(st.fields->'POC')) cn
             where cn.name <> ''
             group by lower(cn.name)) x), '[]'));
end $$;

revoke all on function
  private.students_read_columns(),
  private.student_latest_note(jsonb),
  private.students_version(bigint, boolean, boolean, boolean)
  from public, anon, authenticated;
revoke all on function
  public.students_read(text, text, boolean),
  public.students_notes(text, text),
  public.students_access(text) from public;
grant execute on function
  public.students_read(text, text, boolean),
  public.students_notes(text, text),
  public.students_access(text) to anon, authenticated;
