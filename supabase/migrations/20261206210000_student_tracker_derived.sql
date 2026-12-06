-- Student tracker: work out each student's name, status, department,
-- contact and short details once, when Airtable's row is written, rather
-- than on every read (the read went from ~86 ms to a few ms).

alter table private.students
  add column if not exists name text,
  add column if not exists status text,
  add column if not exists department text,
  add column if not exists contact text,
  add column if not exists visa boolean not null default false,
  add column if not exists done boolean not null default false,
  add column if not exists brief jsonb;

-- name/status/department: the basic columns as text. contact: "Tina" for
-- "Visa (Tina)" (visa: true). done: "No further tracking needed". brief:
-- the other columns, with notes cut to their latest entry.
create or replace function private.students_derive()
returns trigger language plpgsql set search_path = '' as $$
declare
  notes text[];
begin
  select coalesce(array_agg(c->>'name'), '{}') into notes
    from private.student_state s, jsonb_array_elements(s.columns) c
   where s.id = 1 and c->>'type' in ('multilineText', 'richText');
  new.name := nullif(private.airtable_text(new.fields->'Student Name'), '');
  new.status := nullif(private.airtable_text(new.fields->'Status'), '');
  new.department := nullif(private.airtable_text(new.fields->'Assigned department'), '');
  select nullif(cn.name, ''), cn.visa into new.contact, new.visa
    from private.student_contact_name(private.airtable_text(new.fields->'POC')) cn;
  new.visa := coalesce(new.visa, false);
  new.done := upper(coalesce(new.contact, '')) like 'NO FURTHER TRACKING%';
  new.brief := (
    select jsonb_object_agg(e.k, case when e.k = any (notes)
                                      then to_jsonb(private.student_latest_note(e.val))
                                      else e.val end)
      from jsonb_each(new.fields) e(k, val)
     where not (e.k = any (array['Student Name', 'POC', 'Assigned department', 'Status'])));
  return new;
end $$;

drop trigger if exists students_derive on private.students;
create trigger students_derive
  before insert or update of fields on private.students
  for each row execute function private.students_derive();

-- Fill them in for the rows already read.
update private.students set fields = fields;

create index if not exists students_contact_lower on private.students (lower(contact));

create or replace function public.students_read(
  p_token text, p_version text default null, p_finished boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  v text;
  meta jsonb;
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

  with m as (
    -- Each contact name once (about 30), not each of the ~800 rows.
    select lower(contact) as k, private.student_contact_user(min(contact)) as uid
      from private.students where contact is not null group by lower(contact)
  ), x as (
    select st.*, m.uid,
           a.sees_all or coalesce(m.uid = a.uid, false) as everything
      from private.students st left join m on m.k = lower(st.contact)
  )
  select
    jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', x.rec_id,
      'n', x.name,
      's', x.status,
      'd', x.department,
      'c', x.contact,
      'u', x.uid,
      'v', case when x.visa then 1 end,
      'f', case when x.everything then 1 end,
      'x', case
             when x.everything then x.brief
             when cardinality(s.shared) > 0 then
               (select jsonb_object_agg(e.k, e.val) from jsonb_each(x.brief) e(k, val)
                 where e.k = any (s.shared))
           end))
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

create or replace function public.students_notes(p_token text, p_id text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  st private.students;
  v_all boolean;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  select * into st from private.students where rec_id = p_id;
  if not found then
    return '{}';
  end if;
  v_all := a.sees_all or coalesce(private.student_contact_user(st.contact) = a.uid, false);
  return coalesce((
    select jsonb_object_agg(c->>'name', st.fields->(c->>'name'))
      from jsonb_array_elements(s.columns) c
     where c->>'type' in ('multilineText', 'richText')
       and st.fields ? (c->>'name')
       and (v_all or (c->>'name') = any (s.shared))), '{}');
end $$;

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
      from (select min(contact) as name, count(*) as n
              from private.students where contact is not null
             group by lower(contact)) x), '[]'));
end $$;

revoke all on function private.students_derive() from public, anon, authenticated;
