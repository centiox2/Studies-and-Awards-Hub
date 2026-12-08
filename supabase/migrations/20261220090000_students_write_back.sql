-- Student tracker 3.5.0:
--   * changes written back to Airtable from the app: a dated note, the
--     status, a step's date and (managers) the contact person, also for
--     several students at once;
--   * the newest date written anywhere in a student's notes, for who needs
--     a follow-up (not only the first line's);
--   * a morning reminder to each contact person about their students with
--     no note in 30 days;
--   * applications linked to a student by hand, when the names differ.

-- ---------------------------------------------------------------- dates ---

-- A day, or null when it isn't one (31/02).
create or replace function private.safe_date(p_y int, p_m int, p_d int)
returns date language plpgsql immutable set search_path = '' as $$
begin
  if p_y < 100 then p_y := p_y + 2000; end if;
  return make_date(p_y, p_m, p_d);
exception when others then
  return null;
end $$;

-- The newest date at the start of any line of the notes: "04/12/2026 -",
-- "Yego 06/11/2026", "7/8/26-", "06.03.2026", "2026-11-25". Dates later
-- in a line ("lodged on 13/11/2026") are what was said, not when, and a
-- date after [p_latest] is a typo.
create or replace function private.student_note_day(p_notes text, p_latest date)
returns date language sql immutable set search_path = '' as $$
  select max(d) from (
    select coalesce(
             private.safe_date(m[3]::int, m[2]::int, m[1]::int),
             private.safe_date(i[1]::int, i[2]::int, i[3]::int)) as d
      from regexp_split_to_table(coalesce(p_notes, ''), E'\n') as l,
           lateral (select regexp_match(left(l, 30),
             '(?:^|[^0-9])([0-9]{1,2})[/.-]([0-9]{1,2})[/.-]([0-9]{4}|[0-9]{2})(?![0-9])') as m,
                           regexp_match(left(l, 30),
             '(?:^|[^0-9])([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})(?![0-9])') as i) x
     where m is not null or i is not null) y
   where d is not null and d <= p_latest and d > date '2000-01-01';
$$;

alter table private.students add column if not exists note_day date;

-- As before, plus the notes' newest date.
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
  new.note_day := private.student_note_day(
    case jsonb_typeof(new.fields->'Notes') when 'string' then new.fields->>'Notes' end,
    (now() at time zone 'Africa/Nairobi')::date + 1);
  return new;
end $$;

-- Every student once, so their note day is filled in (and the app reads
-- the list again).
update private.students set fields = fields, read_at = now();

-- As before, plus "nd": the notes' newest date, where the notes are seen.
create or replace function public.students_read(p_token text, p_version text default null, p_finished boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  s private.student_state;
  v text;
  meta jsonb;
  v_rows jsonb;
  v_done int;
  v_done_mine int;
  v_notes_shared boolean;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  p_finished := coalesce(p_finished, false);
  v_notes_shared := 'Notes' = any (s.shared);
  v := private.students_version(a.uid, a.sees_all, a.manages, p_finished);
  meta := jsonb_build_object(
    'version', v,
    'me', a.uid,
    'sees_all', a.sees_all,
    'manages', a.manages,
    'with_finished', p_finished,
    'last_ok_at', s.last_ok_at,
    'last_error', case when a.manages then s.last_error end,
    'calls_this_month', case when a.manages then private.airtable_calls_this_month() end,
    'airtable', (select ac.base_id || '/' || c.table_id || '/' || c.view_id
                   from private.student_config c, private.airtable_config ac
                  where ac.id = 1
                  limit 1));
  if p_version is not null and p_version = v then
    return meta || jsonb_build_object('unchanged', true);
  end if;

  with m as (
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
      'nd', case when x.everything or v_notes_shared then x.note_day end,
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

-- -------------------------------------------------------- write back ---

-- Sends a change to Airtable (PATCH): {status, body}. Counted like a read.
create or replace function private.airtable_send(p_method text, p_path text, p_body jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_token text;
  v_resp extensions.http_response;
  v_month date := date_trunc('month', now() at time zone 'Africa/Nairobi')::date;
begin
  if p_method not in ('PATCH') then
    raise exception 'bad_method' using errcode = 'P0001';
  end if;
  select decrypted_secret into v_token
    from vault.decrypted_secrets where name = 'airtable_token' limit 1;
  if v_token is null then
    raise exception 'no_airtable_token' using errcode = 'P0001';
  end if;
  insert into private.airtable_usage as u (month, calls) values (v_month, 1)
    on conflict (month) do update set calls = u.calls + 1;
  perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '30');
  select * into v_resp from extensions.http((
    p_method,
    'https://api.airtable.com/v0/' || p_path,
    array[extensions.http_header('Authorization', 'Bearer ' || v_token)],
    'application/json',
    p_body::text)::extensions.http_request);
  return jsonb_build_object(
    'status', v_resp.status,
    'body', case when v_resp.content is null or v_resp.content = '' then null
                 else v_resp.content::jsonb end);
end $$;

-- What a failed write means, as an error the app explains.
create or replace function private.airtable_write_check(p_resp jsonb)
returns void language plpgsql immutable set search_path = '' as $$
declare
  st int := (p_resp->>'status')::int;
begin
  if st = 200 then return; end if;
  raise exception '%', case
      when st in (401, 403) then 'airtable_write_denied'
      when st = 404 then 'airtable_not_found'
      when st = 422 then 'airtable_bad_value'
      when st = 429 then 'airtable_limit'
      else 'airtable_error_' || st end
    using errcode = 'P0001',
          detail = left(coalesce(p_resp->'body'->'error'->>'message',
                                 p_resp->'body'->>'error', ''), 300);
end $$;

-- A select column's options, from the columns last read.
create or replace function private.student_choices(p_column text)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(ch->>'name'), '{}')
    from private.student_state s, jsonb_array_elements(s.columns) c,
         jsonb_array_elements(coalesce(c->'choices', '[]')) ch
   where s.id = 1 and c->>'name' = p_column;
$$;

-- Notes who changed what in Airtable from the app.
create or replace function private.student_audit(p_uid bigint, p_rec text, p_old jsonb, p_new jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into private.audit_log (actor, actor_id, action, table_name, record_id,
                                 changed, old_row, new_row)
  select coalesce(u.username, ''), p_uid, 'UPDATE', 'airtable_students', p_rec,
         array(select jsonb_object_keys(p_new)), p_old, p_new
    from private.app_users u where u.id = p_uid;
$$;

-- Changes one student in Airtable: a dated note added at the top of their
-- notes ("08/12/2026 Mary - called, docs on the way"), the status, steps'
-- dates ({"COE date": "2026-12-08"} or null to clear) and, for the admin
-- and managers, the contact person. Their contact person and whoever sees
-- every student may change them. Returns the student's notes now.
create or replace function public.students_update(
  p_token text,
  p_id text,
  p_note text default null,
  p_status text default null,
  p_steps jsonb default null,
  p_contact text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  st private.students;
  s private.student_state;
  c private.student_config;
  base text;
  v_fields jsonb := '{}';
  v_old jsonb := '{}';
  v_note text := btrim(regexp_replace(coalesce(p_note, ''), '\s+', ' ', 'g'));
  v_first text;
  v_resp jsonb;
  k text;
  val jsonb;
  v_type text;
begin
  select * into a from private.student_access(p_token);
  select * into st from private.students where rec_id = p_id;
  if not found then
    raise exception 'unknown_student' using errcode = 'P0001';
  end if;
  if not (a.sees_all or coalesce(private.student_contact_user(st.contact) = a.uid, false)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if private.airtable_calls_this_month() >=
     (private.airtable_budget()->>'students_manual')::int then
    raise exception 'airtable_budget' using errcode = 'P0001';
  end if;
  select * into s from private.student_state where id = 1;
  select * into c from private.student_config where id = 1;
  select base_id into base from private.airtable_config where id = 1;

  if p_status is not null then
    if not (p_status = any (private.student_choices('Status'))) then
      raise exception 'bad_status' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object('Status', p_status);
    v_old := v_old || jsonb_build_object('Status', st.fields->'Status');
  end if;

  if p_contact is not null then
    if not a.manages then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    if not (p_contact = any (private.student_choices('POC'))) then
      raise exception 'bad_contact' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object('POC', p_contact);
    v_old := v_old || jsonb_build_object('POC', st.fields->'POC');
  end if;

  for k, val in select * from jsonb_each(coalesce(p_steps, '{}')) loop
    select x->>'type' into v_type from jsonb_array_elements(s.columns) x
     where x->>'name' = k;
    if v_type is distinct from 'date' then
      raise exception 'bad_step' using errcode = 'P0001';
    end if;
    if jsonb_typeof(val) = 'string' then
      if (val #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$'
         or private.safe_date(substr(val #>> '{}', 1, 4)::int,
                              substr(val #>> '{}', 6, 2)::int,
                              substr(val #>> '{}', 9, 2)::int) is null then
        raise exception 'bad_date' using errcode = 'P0001';
      end if;
    elsif jsonb_typeof(val) <> 'null' then
      raise exception 'bad_date' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object(k, val);
    v_old := v_old || jsonb_build_object(k, st.fields->k);
  end loop;

  if v_note <> '' then
    if length(v_note) > 1000 then
      raise exception 'note_too_long' using errcode = 'P0001';
    end if;
    -- The notes as they are in Airtable now, so nothing written there
    -- since the last read is lost.
    v_resp := private.airtable_get(base || '/' || c.table_id || '/' || p_id);
    perform private.airtable_write_check(v_resp);
    select split_part(btrim(full_name), ' ', 1) into v_first
      from private.app_users where id = a.uid;
    v_fields := v_fields || jsonb_build_object('Notes',
      to_char((now() at time zone 'Africa/Nairobi')::date, 'DD/MM/YYYY')
      || case when coalesce(v_first, '') = '' then '' else ' ' || v_first end
      || ' - ' || v_note
      || coalesce(E'\n' || nullif(v_resp->'body'->'fields'->>'Notes', ''), ''));
    v_old := v_old || jsonb_build_object('Notes', null);
  end if;

  if v_fields = '{}' then
    raise exception 'nothing_to_change' using errcode = 'P0001';
  end if;

  v_resp := private.airtable_send('PATCH', base || '/' || c.table_id || '/' || p_id,
    jsonb_build_object('fields', v_fields));
  perform private.airtable_write_check(v_resp);
  update private.students
     set fields = coalesce(v_resp->'body'->'fields', fields || v_fields), read_at = now()
   where rec_id = p_id
   returning * into st;
  perform private.student_audit(a.uid, p_id, v_old,
    v_fields - 'Notes' || case when v_note <> '' then jsonb_build_object('Notes', v_note) else '{}' end);
  return jsonb_build_object(
    'id', p_id,
    'notes', st.fields->'Notes',
    'note_day', st.note_day);
end $$;

-- The admin and managers: a new contact person for several students (up to
-- 100), ten to a call. Returns how many changed.
create or replace function public.students_reassign(p_token text, p_ids text[], p_contact text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  c private.student_config;
  base text;
  v_ids text[];
  v_batch text[];
  v_resp jsonb;
  rec jsonb;
  v_done int := 0;
  i int := 1;
begin
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if not (p_contact = any (private.student_choices('POC'))) then
    raise exception 'bad_contact' using errcode = 'P0001';
  end if;
  select array_agg(distinct rec_id) into v_ids from private.students
   where rec_id = any (coalesce(p_ids, '{}'));
  if v_ids is null then
    return jsonb_build_object('changed', 0);
  end if;
  if cardinality(v_ids) > 100 then
    raise exception 'too_many' using errcode = 'P0001';
  end if;
  if private.airtable_calls_this_month() + (cardinality(v_ids) + 9) / 10 >=
     (private.airtable_budget()->>'students_manual')::int then
    raise exception 'airtable_budget' using errcode = 'P0001';
  end if;
  select * into c from private.student_config where id = 1;
  select base_id into base from private.airtable_config where id = 1;
  while i <= cardinality(v_ids) loop
    v_batch := v_ids[i : i + 9];
    v_resp := private.airtable_send('PATCH', base || '/' || c.table_id,
      jsonb_build_object('records', (
        select jsonb_agg(jsonb_build_object('id', x, 'fields',
                                            jsonb_build_object('POC', p_contact)))
          from unnest(v_batch) x)));
    perform private.airtable_write_check(v_resp);
    for rec in select value from jsonb_array_elements(v_resp->'body'->'records') loop
      update private.students
         set fields = coalesce(rec->'fields', fields), read_at = now()
       where rec_id = rec->>'id';
      perform private.student_audit(a.uid, rec->>'id', '{}',
                                    jsonb_build_object('POC', p_contact));
      v_done := v_done + 1;
    end loop;
    i := i + 10;
    if i <= cardinality(v_ids) then perform pg_sleep(0.2); end if;
  end loop;
  return jsonb_build_object('changed', v_done);
end $$;

-- ---------------------------------------------------------- follow-ups ---

alter table public.report_notifications add column if not exists student_id text;
alter table public.report_notifications drop constraint if exists report_notifications_kind_check;
alter table public.report_notifications add constraint report_notifications_kind_check
  check (kind = any (array['assigned', 'submitted', 'approved', 'returned', 'comment',
                           'blocked', 'due_today', 'overdue', 'reminder', 'reassigned',
                           'mention', 'follow_up']));

-- Who was reminded about whom, and for which newest note (a new note
-- starts the 30 days again).
create table if not exists private.student_follow_ups (
  rec_id text primary key,
  note_day date,
  notified_at timestamptz not null default now()
);

-- Each morning: one notification to each contact person whose students
-- have just gone 30 days without a dated note (still being worked on, not
-- finished, granted or stopped). Returns how many were told.
create or replace function private.students_follow_up_run()
returns int language plpgsql security definer set search_path = '' as $$
declare
  today date := (now() at time zone 'Africa/Nairobi')::date;
  r record;
  v_sent int := 0;
begin
  for r in
    with q as (
      select st.rec_id, st.name, st.note_day,
             private.student_contact_user(st.contact) as uid
        from private.students st
       where not st.done
         and private.student_stage(st.status) in ('active', 'hold')
         and (st.note_day is null or st.note_day < today - 30)
         and not exists (select 1 from private.student_follow_ups f
                          where f.rec_id = st.rec_id
                            and f.note_day is not distinct from st.note_day)
    )
    select uid, array_agg(rec_id order by note_day nulls first, name) as ids,
           array_agg(coalesce(name, '(no name)') order by note_day nulls first, name) as names
      from q where uid is not null
     group by uid
  loop
    insert into public.report_notifications (user_id, kind, body, dedupe, student_id)
    select r.uid, 'follow_up',
           left(case cardinality(r.names)
             when 1 then r.names[1] || ' has had no dated note for over 30 days.'
             when 2 then r.names[1] || ' and ' || r.names[2]
                         || ' have had no dated note for over 30 days.'
             else r.names[1] || ', ' || r.names[2] || ' and '
                  || (cardinality(r.names) - 2) || ' more have had no dated note for over 30 days.'
           end, 300),
           'follow_up:' || r.uid || ':' || today,
           case when cardinality(r.ids) = 1 then r.ids[1] end
     where exists (select 1 from private.app_users
                    where id = r.uid and active and not ('follow_up' = any (notify_off)))
    on conflict (dedupe) do nothing;
    if found then v_sent := v_sent + 1; end if;
    insert into private.student_follow_ups (rec_id, note_day, notified_at)
    select x, st.note_day, now()
      from unnest(r.ids) x join private.students st on st.rec_id = x
    on conflict (rec_id) do update
      set note_day = excluded.note_day, notified_at = excluded.notified_at;
  end loop;
  return v_sent;
end $$;

do $$
begin
  perform cron.unschedule('students-follow-ups')
    where exists (select 1 from cron.job where jobname = 'students-follow-ups');
  perform cron.schedule('students-follow-ups', '30 5 * * 1-6',
                        'select private.students_follow_up_run()');
end $$;

-- The notifications list, with the student a follow-up is about.
create or replace function public.report_notifications(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', n.id, 'kind', n.kind, 'report_id', n.report_id, 'body', n.body,
      'created_at', n.created_at, 'read', n.read_at is not null,
      'actor_name', (select full_name from private.app_users where id = n.actor_id),
      'task', case when r.id is not null then r.description else n.body end,
      'urgency', r.urgency,
      'student_id', n.student_id,
      'report', case when r.id is not null then private.report_json(r) end)
      order by n.id desc)
    from (select * from public.report_notifications
          where user_id = me order by id desc limit 60) n
    left join lateral (
      select x.* from public.activity_reports x
       where x.id = n.report_id and private.can_see_task(me, x)) r on true), '[]'::jsonb);
end $$;

-- Phones get follow-up reminders too.
create or replace function public.push_claim(p_job_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  expected text;
  taken jsonb;
begin
  select decrypted_secret into expected
    from vault.decrypted_secrets where name = 'push_job_token';
  if expected is null or p_job_token is distinct from expected then
    raise exception 'not_allowed';
  end if;
  with everything as (
    update public.report_notifications n set pushed_at = now()
    where n.pushed_at is null and n.read_at is null
      and (n.kind in ('assigned', 'returned', 'mention', 'overdue', 'follow_up')
           or (n.kind = 'reminder' and n.actor_id is not null))
      and n.created_at > now() - interval '15 minutes'
      and exists (select 1 from private.push_devices d
                  join private.admin_tokens t on t.token_hash = d.token_hash
                  where d.user_id = n.user_id and t.expires_at > now())
    returning n.id, n.user_id, n.kind, n.body, n.actor_id, n.report_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'kind', e.kind, 'body', e.body,
      'actor_name', (select full_name from private.app_users where id = e.actor_id),
      'task', (select description from public.activity_reports where id = e.report_id),
      'tokens', (select jsonb_agg(d.fcm_token) from private.push_devices d
                 join private.admin_tokens t on t.token_hash = d.token_hash
                 where d.user_id = e.user_id and t.expires_at > now()))
      order by e.id), '[]'::jsonb)
    into taken
    from everything e;
  update public.report_notifications set pushed_at = now()
    where pushed_at is null and created_at <= now() - interval '15 minutes';
  return taken;
end $$;

-- ------------------------------------------------- application links ---

-- An application matched to a student by hand: rec_id null means "not the
-- student with the same name" (a wrong automatic match).
create table if not exists private.student_app_links (
  app_key text primary key,
  rec_id text,
  linked_by bigint references private.app_users (id) on delete set null,
  linked_at timestamptz not null default now()
);

-- Every link made by hand: {app_key: rec_id or null}. For those who see
-- Student tracker.
create or replace function public.student_links(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform 1 from private.student_access(p_token);
  return coalesce((select jsonb_object_agg(app_key, rec_id)
                     from private.student_app_links), '{}');
end $$;

-- Links an application to a student (p_rec), marks the same-name student
-- as not theirs (p_rec null, p_clear false), or goes back to matching by
-- name (p_clear). For those who see Student tracker and Applications.
create or replace function public.student_link_set(p_token text, p_app text,
                                                   p_rec text, p_clear boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
begin
  select * into a from private.student_access(p_token);
  perform private.require_page(p_token, 'applications');
  if coalesce(btrim(p_app), '') = '' then
    raise exception 'unknown_application' using errcode = 'P0001';
  end if;
  if p_clear then
    delete from private.student_app_links where app_key = p_app;
  else
    if p_rec is not null and not exists (select 1 from private.students where rec_id = p_rec) then
      raise exception 'unknown_student' using errcode = 'P0001';
    end if;
    insert into private.student_app_links (app_key, rec_id, linked_by, linked_at)
      values (p_app, p_rec, a.uid, now())
    on conflict (app_key) do update
      set rec_id = excluded.rec_id, linked_by = excluded.linked_by, linked_at = now();
  end if;
  return public.student_links(p_token);
end $$;

revoke all on function private.safe_date(int, int, int) from public, anon, authenticated;
revoke all on function private.student_note_day(text, date) from public, anon, authenticated;
revoke all on function private.airtable_send(text, text, jsonb) from public, anon, authenticated;
revoke all on function private.airtable_write_check(jsonb) from public, anon, authenticated;
revoke all on function private.student_choices(text) from public, anon, authenticated;
revoke all on function private.student_audit(bigint, text, jsonb, jsonb) from public, anon, authenticated;
revoke all on function private.students_follow_up_run() from public, anon, authenticated;
revoke all on function public.students_update(text, text, text, text, jsonb, text) from public;
revoke all on function public.students_reassign(text, text[], text) from public;
revoke all on function public.student_links(text) from public;
revoke all on function public.student_link_set(text, text, text, boolean) from public;
grant execute on function public.students_update(text, text, text, text, jsonb, text) to anon, authenticated;
grant execute on function public.students_reassign(text, text[], text) to anon, authenticated;
grant execute on function public.student_links(text) to anon, authenticated;
grant execute on function public.student_link_set(text, text, text, boolean) to anon, authenticated;
