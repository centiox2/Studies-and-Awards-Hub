-- Client timeline and document expiry (Student tracker).
--
-- * private.student_documents: a client's passport, visa, offer letter,
--   COE (or another document, named) and the day it expires. Airtable has
--   no such columns, so they're kept here. Anyone who may see the client
--   (private.may_see_student) lists, adds, changes and removes them.
-- * Reminders 30, 14 and 7 days before a document expires, and on the
--   day, to the client's contact person; with none, to the heads of the
--   client's department; with none of those, to the admins. Their own
--   kind of notification ('doc_expiry', with the client: tapping it opens
--   them), switched on or off by itself and popping up on phones. Each step is sent once per expiry date (a new date starts
--   again); a document added late gets only the nearest step, not all of
--   them at once. Every morning at 8:15 Kenya time.
-- * public.student_tasks: the tasks that name the client (their
--   reference, or a visa task for them) that the person may see, for the
--   client's timeline.

create table if not exists private.student_documents (
  id bigint generated always as identity primary key,
  rec_id text not null,
  kind text not null
    check (kind in ('passport', 'visa', 'offer_letter', 'coe', 'other')),
  label text not null default '' check (length(label) <= 60),
  expires_on date not null
    check (expires_on between date '2000-01-01' and date '2100-12-31'),
  note text not null default '' check (length(note) <= 300),
  updated_by bigint references private.app_users (id) on delete set null,
  updated_at timestamptz not null default now(),
  -- "Other" needs its name.
  check (kind <> 'other' or length(btrim(label)) > 0)
);
create index if not exists student_documents_rec_idx
  on private.student_documents (rec_id);
create index if not exists student_documents_expires_idx
  on private.student_documents (expires_on);
alter table private.student_documents enable row level security;
revoke all on private.student_documents from public, anon, authenticated;

-- Which reminder steps were sent: (document, the expiry date it was for,
-- days before: 30, 14, 7 or 0).
create table if not exists private.student_document_alerts (
  document_id bigint not null
    references private.student_documents (id) on delete cascade,
  expires_on date not null,
  days int not null check (days in (30, 14, 7, 0)),
  sent_at timestamptz not null default now(),
  primary key (document_id, expires_on, days)
);
alter table private.student_document_alerts enable row level security;
revoke all on private.student_document_alerts from public, anon, authenticated;

-- "Passport", "Visa", "Offer letter", "COE" or the name given.
create or replace function private.student_document_name(p_kind text, p_label text)
returns text language sql immutable set search_path = '' as $$
  select case p_kind
    when 'passport' then 'Passport'
    when 'visa' then 'Visa'
    when 'offer_letter' then 'Offer letter'
    when 'coe' then 'COE'
    else coalesce(nullif(btrim(p_label), ''), 'Document') end;
$$;

-- A client's documents, soonest to expire first.
create or replace function private.student_documents_json(p_rec text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', d.id, 'rec', d.rec_id, 'kind', d.kind, 'label', d.label,
      'expires_on', d.expires_on, 'note', d.note,
      'updated_by_name', u.full_name, 'updated_at', d.updated_at)
      order by d.expires_on, d.id), '[]'::jsonb)
    from private.student_documents d
    left join private.app_users u on u.id = d.updated_by
   where d.rec_id = p_rec;
$$;

-- The caller, when they open Student tracker and may see this client.
create or replace function private.student_documents_caller(p_token text, p_rec text)
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare
  a record;
begin
  -- Also the page check: Student tracker must be one of their pages.
  select * into a from private.student_access(p_token);
  if not exists (select 1 from private.students where rec_id = p_rec) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if a.uid is null or not private.may_see_student(a.uid, p_rec) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return a.uid;
end $$;

create or replace function public.student_documents(p_token text, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.student_documents_caller(p_token, p_rec);
  return private.student_documents_json(p_rec);
end $$;

-- Adds a document (p_id null) or changes one. Returns the client's list.
create or replace function public.student_document_save(
  p_token text, p_rec text, p_id bigint, p_kind text, p_label text,
  p_expires date, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.student_documents_caller(p_token, p_rec);
  v_label text := btrim(regexp_replace(coalesce(p_label, ''), '\s+', ' ', 'g'));
  v_note text := btrim(coalesce(p_note, ''));
begin
  if p_kind is null or p_kind not in ('passport', 'visa', 'offer_letter', 'coe', 'other') then
    raise exception 'bad_kind' using errcode = '22023';
  end if;
  if p_kind = 'other' and v_label = '' then
    raise exception 'label_needed' using errcode = '22023';
  end if;
  if p_kind <> 'other' then v_label := ''; end if;
  if length(v_label) > 60 then
    raise exception 'label_too_long' using errcode = '22023';
  end if;
  if length(v_note) > 300 then
    raise exception 'note_too_long' using errcode = '22023';
  end if;
  if p_expires is null or p_expires not between date '2000-01-01' and date '2100-12-31' then
    raise exception 'bad_date' using errcode = '22023';
  end if;
  if p_id is null then
    if (select count(*) from private.student_documents where rec_id = p_rec) >= 30 then
      raise exception 'too_many' using errcode = '22023';
    end if;
    insert into private.student_documents
      (rec_id, kind, label, expires_on, note, updated_by)
    values (p_rec, p_kind, v_label, p_expires, v_note, me);
  else
    update private.student_documents
       set kind = p_kind, label = v_label, expires_on = p_expires,
           note = v_note, updated_by = me, updated_at = now()
     where id = p_id and rec_id = p_rec;
    if not found then
      raise exception 'not_found' using errcode = 'P0002';
    end if;
  end if;
  return private.student_documents_json(p_rec);
end $$;

-- Removes a document. Returns the client's list.
create or replace function public.student_document_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_rec text;
begin
  select rec_id into v_rec from private.student_documents where id = p_id;
  if v_rec is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  perform private.student_documents_caller(p_token, v_rec);
  delete from private.student_documents where id = p_id;
  return private.student_documents_json(v_rec);
end $$;

-- Documents of the clients the caller may see that expire within p_days
-- (up to 365), or expired in the last 30 days: for "Expiring soon".
create or replace function public.students_expiring(p_token text, p_days int default 30)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record;
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_days int := least(greatest(coalesce(p_days, 30), 0), 365);
begin
  select * into a from private.student_access(p_token);
  if a.uid is null then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', d.id, 'rec', d.rec_id, 'kind', d.kind, 'label', d.label,
        'expires_on', d.expires_on, 'note', d.note)
        order by d.expires_on, d.id)
      from private.student_documents d
      join private.students s on s.rec_id = d.rec_id
     where d.expires_on between v_today - 30 and v_today + v_days
       and (a.sees_all or private.may_see_student(a.uid, d.rec_id))), '[]'::jsonb);
end $$;

-- Who hears about a client's documents: their contact person; with none,
-- the heads of their department; with none of those, the admins.
create or replace function private.student_document_recipients(p_rec text)
returns setof bigint language plpgsql stable security definer set search_path = '' as $$
declare
  s private.students;
  v_uid bigint;
begin
  select * into s from private.students where rec_id = p_rec;
  if s.rec_id is null then return; end if;
  v_uid := private.student_contact_user(s.contact);
  if v_uid is not null
     and exists (select 1 from private.app_users where id = v_uid and active) then
    return next v_uid;
    return;
  end if;
  return query
    select u.id from private.app_users u
      join public.departments dp on dp.id = u.department_id
     where u.active and u.report_access = 'head'
       and lower(btrim(dp.name)) = lower(btrim(coalesce(s.department, '')))
       and btrim(coalesce(s.department, '')) <> ''
       -- Only heads who may see this client (they'd otherwise learn of
       -- them, and couldn't open them).
       and private.may_see_student(u.id, p_rec);
  if found then return; end if;
  return query
    select u.id from private.app_users u where u.active and u.role = 'admin';
end $$;

-- Each morning: the reminders due today. Returns how many were sent.
create or replace function private.student_documents_alert_run()
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  r record;
  v_step int;
  v_left int;
  v_body text;
  v_uid bigint;
  v_sent int := 0;
begin
  for r in
    select d.*, s.name as student_name
      from private.student_documents d
      join private.students s on s.rec_id = d.rec_id
     where d.expires_on between v_today and v_today + 30
       and not coalesce(s.done, false)
     order by d.expires_on, d.id
  loop
    v_left := r.expires_on - v_today;
    -- The nearest step reached: 0 (the day), 7, 14 or 30.
    v_step := case when v_left = 0 then 0 when v_left <= 7 then 7
                   when v_left <= 14 then 14 else 30 end;
    continue when exists (
      select 1 from private.student_document_alerts x
       where x.document_id = r.id and x.expires_on = r.expires_on
         and x.days = v_step);
    v_body := left(
      private.student_document_name(r.kind, r.label) || ' for '
      || coalesce(nullif(btrim(r.student_name), ''), '(no name)')
      || case when v_left = 0 then ' expires today'
              when v_left = 1 then ' expires tomorrow'
              else ' expires in ' || v_left || ' days' end
      || ' (' || to_char(r.expires_on, 'FMDD Mon YYYY') || ').', 300);
    for v_uid in select * from private.student_document_recipients(r.rec_id) loop
      insert into public.report_notifications (user_id, kind, body, dedupe, student_id)
      select v_uid, 'doc_expiry', v_body,
             'doc_expiry:' || v_uid || ':' || r.id || ':' || r.expires_on || ':' || v_step,
             r.rec_id
       where exists (select 1 from private.app_users
                      where id = v_uid and active
                        and not ('doc_expiry' = any (coalesce(notify_off, '{}'))))
      on conflict (dedupe) do nothing;
      if found then v_sent := v_sent + 1; end if;
    end loop;
    -- This step and the earlier ones are done with (not sent late).
    insert into private.student_document_alerts (document_id, expires_on, days)
    select r.id, r.expires_on, t from unnest(array[30, 14, 7, 0]) t where t >= v_step
    on conflict do nothing;
  end loop;
  return v_sent;
end $$;

-- The tasks naming a client (their reference, or a visa task for them)
-- that the caller may see, newest first. Empty without Daily reports.
create or replace function public.student_tasks(p_token text, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.student_documents_caller(p_token, p_rec);
  v_name text;
begin
  if exists (select 1 from private.app_users
              where id = me and pages is not null
                and not ('dailyReports' = any (pages))) then
    return '[]'::jsonb;
  end if;
  select lower(btrim(coalesce(name, ''))) into v_name
    from private.students where rec_id = p_rec;
  -- By name only when no other client has the same name: otherwise only
  -- the visa tasks made for this record.
  if v_name = '' or (select count(*) from private.students
                      where lower(btrim(coalesce(name, ''))) = v_name) <> 1 then
    v_name := '';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id, 'description', t.description, 'status', t.status,
        'report_date', t.report_date, 'due_date', t.due_date,
        'created_at', t.created_at, 'updated_at', t.updated_at,
        'user_name', (select full_name from private.app_users where id = t.user_id),
        'visa', t.visa is not null)
        order by t.created_at desc, t.id desc)
      from (
        select r.* from public.activity_reports r
         where (r.visa->>'rec' = p_rec
                or (v_name <> ''
                    and strpos(lower(r.reference), v_name) > 0
                    and exists (
                      select 1 from unnest(string_to_array(r.reference, ' · ')) x(part)
                       where lower(btrim(regexp_replace(
                               x.part, '^(Applications:|Student tracker:)\s*', ''))) = v_name)))
           and private.can_see_task(me, r)
         order by r.created_at desc, r.id desc
         limit 50) t), '[]'::jsonb);
end $$;

-- The new kind: allowed, switchable, and popping up like follow-ups. The
-- morning summary ('digest') is allowed too: the check left it out, so a
-- summary couldn't be saved.
alter table public.report_notifications
  drop constraint if exists report_notifications_kind_check;
alter table public.report_notifications
  add constraint report_notifications_kind_check check (kind = any (array[
    'assigned', 'submitted', 'approved', 'returned', 'comment', 'blocked',
    'due_today', 'overdue', 'reminder', 'reassigned', 'mention',
    'follow_up', 'doc_expiry', 'digest']));

create or replace function private.notify_kinds()
returns text[] language sql immutable set search_path = '' as $$
  select array['assigned','reassigned','submitted','approved','returned',
    'comment','mention','blocked','due_today','overdue','reminder',
    'follow_up','doc_expiry','digest']
$$;

create or replace function private.push_wake()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows
                 where kind in ('assigned', 'returned', 'mention', 'overdue',
                                'follow_up', 'doc_expiry', 'digest')
                    or (kind = 'reminder' and actor_id is not null)) then
    return null;
  end if;
  if not exists (select 1 from private.push_devices) then
    return null;
  end if;
  select decrypted_secret into endpoint
    from vault.decrypted_secrets where name = 'push_sender_url';
  select decrypted_secret into job
    from vault.decrypted_secrets where name = 'push_job_token';
  if endpoint is null or job is null
     or endpoint !~ '^https://[A-Za-z0-9.-]+/functions/v1/push-sender$' then
    return null;
  end if;
  perform net.http_post(url := endpoint,
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-push-job-token', job),
    body := '{}'::jsonb, timeout_milliseconds := 30000);
  return null;
exception when others then
  return null;
end $$;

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
      and (n.kind in ('assigned', 'returned', 'mention', 'overdue',
                      'follow_up', 'doc_expiry', 'digest')
           or (n.kind = 'reminder' and n.actor_id is not null))
      and n.created_at > now() - interval '15 minutes'
      and not exists (select 1 from private.app_users u
                      where u.id = n.user_id and n.kind = any(u.notify_push_off))
      and not private.in_quiet_hours(n.user_id)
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

do $$
begin
  perform cron.unschedule('student-documents-expiry')
    where exists (select 1 from cron.job where jobname = 'student-documents-expiry');
  -- 05:15 UTC is 8:15 in Kenya, every day (a weekend expiry is still said).
  perform cron.schedule('student-documents-expiry', '15 5 * * *',
                        'select private.student_documents_alert_run()');
end $$;

revoke all on function private.student_document_name(text, text) from public, anon, authenticated;
revoke all on function private.student_documents_json(text) from public, anon, authenticated;
revoke all on function private.student_documents_caller(text, text) from public, anon, authenticated;
revoke all on function private.student_document_recipients(text) from public, anon, authenticated;
revoke all on function private.student_documents_alert_run() from public, anon, authenticated;
revoke all on function public.student_documents(text, text) from public;
revoke all on function public.student_document_save(text, text, bigint, text, text, date, text) from public;
revoke all on function public.student_document_delete(text, bigint) from public;
revoke all on function public.students_expiring(text, int) from public;
revoke all on function public.student_tasks(text, text) from public;
grant execute on function public.student_documents(text, text) to anon, authenticated;
grant execute on function public.student_document_save(text, text, bigint, text, text, date, text) to anon, authenticated;
grant execute on function public.student_document_delete(text, bigint) to anon, authenticated;
grant execute on function public.students_expiring(text, int) to anon, authenticated;
grant execute on function public.student_tasks(text, text) to anon, authenticated;
