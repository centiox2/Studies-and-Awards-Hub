-- Daily reports, 3.1.0: who may change what, reminders from a manager, and
-- leave (docs/daily-reports-review-2026-12.md).
--
-- - A task someone gave you: its title, due date, urgency and repeat are
--   theirs to change (set_by_assigner); status, details, references and
--   counts are yours.
-- - Heads (their department) and managers may change and move work they
--   didn't assign. The owner is told when someone else changes their task.
-- - Work waiting for review can't be deleted by its owner (take it back
--   first).
-- - report_remind: a head or manager reminds people to send today's
--   report, once a day each.
-- - People marked off today in the Tracker (staff_day_off) aren't chased:
--   no 4 pm reminder, and "Off today" in who has reported.

-- Off today: the account's staff record has the day off in the Tracker.
create or replace function private.off_today(p_user bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.app_users u
    join public.staff_day_off o on o.staff_id = u.staff_id
    join public.work_days w on w.id = o.day_id
    where u.id = p_user and w.date = private.today()::text);
$$;
revoke all on function private.off_today(bigint) from public, anon, authenticated;

create or replace function public.report_save(p_token text, p_report jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  u private.app_users;
  owner private.app_users;
  rid bigint := nullif(p_report->>'id', '')::bigint;
  v_for bigint := nullif(p_report->>'user_id', '')::bigint;
  before public.activity_reports;
  saved public.activity_reports;
  nxt public.activity_reports;
  v_status text := coalesce(nullif(p_report->>'status', ''), 'to_do');
  v_urgency text := coalesce(nullif(p_report->>'urgency', ''), 'normal');
  v_due date := nullif(p_report->>'due_date', '')::date;
  v_submit boolean := coalesce((p_report->>'submit')::boolean, false);
  v_title text := trim(coalesce(p_report->>'description', ''));
  v_details text := left(trim(coalesce(p_report->>'details', '')), 4000);
  v_reference text := left(trim(coalesce(p_report->>'reference', '')), 200);
  v_repeat text := nullif(p_report->>'repeat', '');
  v_outputs jsonb;
  v_op text := nullif(left(trim(coalesce(p_report->>'op', '')), 80), '');
  v_dept bigint;
  v_assigned bigint;
  v_owner bigint;
  v_review text;
  v_report_date date;
  v_submitted timestamptz;
  v_reviewed_by bigint;
  v_reviewed_at timestamptz;
  v_done_on date := nullif(p_report->>'done_on', '')::date;
  v_oversees boolean := false;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into u from private.app_users where id = me;
  if rid is null and v_op is not null then
    v_op := me || ':' || v_op;
    select * into saved from public.activity_reports where client_op = v_op;
    if saved.id is not null then
      return private.report_json(saved);
    end if;
  end if;
  if v_status not in ('to_do', 'in_progress', 'blocked', 'done') then
    raise exception 'bad_status' using errcode = '22023';
  end if;
  if v_urgency not in ('low', 'normal', 'high', 'urgent') then
    raise exception 'bad_urgency' using errcode = '22023';
  end if;
  if v_repeat is not null and v_repeat not in ('weekly', 'monthly') then
    raise exception 'bad_repeat' using errcode = '22023';
  end if;
  if length(v_title) = 0 then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if v_submit then v_status := 'done'; end if;

  if rid is not null then
    select * into before from public.activity_reports where id = rid for update;
    if before.id is null then
      raise exception 'unknown_report' using errcode = '22023';
    end if;
    -- A head (their department) or a manager: may change work they oversee.
    v_oversees := private.can_review(me, before);
    if not (before.user_id = me or before.assigned_by is not distinct from me
            or u.role = 'admin' or v_oversees) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    if before.review in ('submitted', 'approved') and before.user_id = me
       and before.assigned_by is distinct from me and u.role is distinct from 'admin' then
      raise exception 'already_submitted' using errcode = '42501';
    end if;
    if not (p_report ? 'repeat') then v_repeat := before.repeat; end if;
    -- Given to you by someone else: what they set stays theirs.
    if before.user_id = me and before.assigned_by is not null
       and before.assigned_by <> me and u.role is distinct from 'admin'
       and (left(v_title, 2000) <> before.description
            or v_due is distinct from before.due_date
            or v_urgency <> before.urgency
            or v_repeat is distinct from before.repeat) then
      raise exception 'set_by_assigner' using errcode = '42501';
    end if;
    v_owner := before.user_id;
    v_assigned := before.assigned_by;
    if v_for is not null and v_for <> before.user_id
       and (before.assigned_by is not distinct from me or u.role = 'admin' or v_oversees) then
      select * into owner from private.app_users where id = v_for and active;
      if owner.id is null then
        raise exception 'unknown_user' using errcode = '22023';
      end if;
      -- Moved by someone who oversees it: only to someone they oversee.
      if not (before.assigned_by is not distinct from me or u.role = 'admin')
         and not private.can_see_report(me, owner.id, owner.department_id) then
        raise exception 'not_allowed' using errcode = '42501';
      end if;
      v_owner := owner.id;
      -- Given to someone by a manager: theirs to follow up from now on.
      v_assigned := coalesce(before.assigned_by, me);
    end if;
    v_dept := case when v_owner = before.user_id then before.department_id
                   else owner.department_id end;
  elsif v_for is not null and v_for <> me then
    if not private.can_assign(me) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    select * into owner from private.app_users where id = v_for and active;
    if owner.id is null then
      raise exception 'unknown_user' using errcode = '22023';
    end if;
    v_owner := owner.id;
    v_dept := owner.department_id;
    v_assigned := me;
    v_submit := false;
    if v_status = 'done' then v_status := 'to_do'; end if;
  else
    v_owner := me;
    v_dept := u.department_id;
  end if;

  if v_status = 'blocked' and length(trim(coalesce(p_report->>'blocker', ''))) = 0 then
    raise exception 'blocker_required' using errcode = '22023';
  end if;

  v_outputs := case when rid is null
    then private.clean_outputs(p_report->'outputs', v_dept)
    else private.clean_outputs(p_report->'outputs', v_dept, before.outputs) end;

  v_review := coalesce(before.review, 'none');
  v_report_date := before.report_date;
  v_submitted := before.submitted_at;
  v_reviewed_by := before.reviewed_by;
  v_reviewed_at := before.reviewed_at;
  if v_submit then
    if v_owner <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    v_review := 'submitted';
    v_report_date := case
      when v_done_on between private.today() - 7 and private.today() then v_done_on
      else private.today() end;
    v_submitted := now();
    v_reviewed_by := null;
    v_reviewed_at := null;
  elsif rid is not null and v_review in ('submitted', 'approved') then
    if v_status <> 'done' or v_owner <> before.user_id then
      v_review := 'none';
      v_report_date := null;
      v_submitted := null;
      v_reviewed_by := null;
      v_reviewed_at := null;
    elsif v_review = 'approved' and (
          left(v_title, 2000) <> before.description
          or v_details <> before.details
          or v_reference <> before.reference
          or v_outputs is distinct from before.outputs
          or v_dept is distinct from before.department_id) then
      v_review := 'submitted';
      v_reviewed_by := null;
      v_reviewed_at := null;
    end if;
  end if;

  if rid is null then
    insert into public.activity_reports (user_id, department_id, report_date,
        description, details, reference, outputs, status, blocker, urgency,
        due_date, assigned_by, review, submitted_at, client_op, repeat)
      values (v_owner, v_dept, v_report_date, left(v_title, 2000),
        v_details, v_reference, v_outputs,
        v_status, left(trim(coalesce(p_report->>'blocker', '')), 1000), v_urgency,
        v_due, v_assigned, v_review, v_submitted, v_op, v_repeat)
      returning * into saved;
    insert into public.activity_changes (report_id, changed_by, action, after)
      values (saved.id, me, 'created', to_jsonb(saved));
    if v_assigned is not null then
      perform private.notify(saved.user_id, 'assigned', saved.id, me, saved.description);
    end if;
  else
    update public.activity_reports set
        user_id = v_owner,
        department_id = v_dept,
        report_date = v_report_date,
        description = left(v_title, 2000),
        details = v_details,
        reference = v_reference,
        outputs = v_outputs,
        status = v_status,
        blocker = case when v_status = 'blocked'
                       then left(trim(coalesce(p_report->>'blocker', '')), 1000) else '' end,
        urgency = v_urgency,
        due_date = v_due,
        assigned_by = v_assigned,
        review = v_review,
        submitted_at = v_submitted,
        reviewed_by = v_reviewed_by,
        reviewed_at = v_reviewed_at,
        repeat = v_repeat,
        updated_at = now()
      where id = rid
      returning * into saved;
    insert into public.activity_changes (report_id, changed_by, action, before, after)
      values (rid, me, case when v_submit then 'submitted' else 'edited' end,
              to_jsonb(before), to_jsonb(saved));
    if saved.user_id <> before.user_id then
      perform private.notify(saved.user_id, 'assigned', saved.id, me, saved.description);
      perform private.notify(before.user_id, 'reassigned', saved.id, me, saved.description);
    elsif saved.user_id <> me
          and (saved.urgency <> before.urgency or saved.due_date is distinct from before.due_date
               or saved.description <> before.description) then
      -- Someone else changed your task: you're told.
      perform private.notify(saved.user_id, 'assigned', saved.id, me,
        'Updated: ' || saved.description);
    end if;
    if saved.status = 'blocked' and before.status <> 'blocked' then
      perform private.notify(saved.assigned_by, 'blocked', saved.id, me, saved.blocker);
    end if;
  end if;

  if saved.repeat is not null and saved.status = 'done'
     and (rid is null or before.status <> 'done') then
    insert into public.activity_reports (user_id, department_id, description,
        details, reference, outputs, status, blocker, urgency, due_date,
        assigned_by, review, repeat)
      values (saved.user_id, saved.department_id, saved.description,
        saved.details, saved.reference, '{}', 'to_do', '', saved.urgency,
        private.next_repeat(saved.due_date, saved.repeat),
        saved.assigned_by, 'none', saved.repeat)
      returning * into nxt;
    insert into public.activity_changes (report_id, changed_by, action, after)
      values (nxt.id, me, 'created', to_jsonb(nxt));
    update public.activity_reports set repeat = null where id = saved.id
      returning * into saved;
  end if;

  if v_submit then
    insert into public.report_comments (report_id, user_id, kind, body)
      values (saved.id, me, 'submitted', left(trim(coalesce(p_report->>'note', '')), 1000));
    perform private.notify(saved.assigned_by, 'submitted', saved.id, me, saved.description);
  end if;
  return private.report_json(saved);
end $function$;

-- Deleting: not while it waits for review (take it back first).
create or replace function public.report_delete(p_token text, p_report bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_role text := (select role from private.app_users where id = me);
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then return; end if;
  if not (r.assigned_by is not distinct from me or v_role = 'admin'
          or (r.user_id = me and r.assigned_by is null
              and r.review not in ('submitted', 'approved'))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.activity_reports where id = p_report;
  insert into public.activity_changes (report_id, changed_by, action, before)
    values (p_report, me, 'deleted', to_jsonb(r));
end $function$;

-- A head or manager reminds people to send today's report: a
-- notification each (on their phone and computer too), once a day. Not
-- those off today, those who've sent something, or anyone they don't
-- oversee. Answers how many were reminded now (not already today).
create or replace function public.report_remind(p_token text, p_users bigint[])
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_name text := (select full_name from private.app_users where id = me);
  v_today date := private.today();
  n integer := 0;
  t record;
begin
  perform private.require_page(p_token, 'dailyReports');
  if private.report_scope(me) = 'own' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  for t in select x.id from private.app_users x
           where x.id = any(coalesce(p_users, '{}')) and x.active and x.id <> me
             and x.department_id is not null
             and private.can_see_report(me, x.id, x.department_id)
             and not private.off_today(x.id)
             and not exists (select 1 from public.activity_reports r
                             where r.user_id = x.id and r.report_date = v_today)
             and not exists (select 1 from public.report_notifications n
                             where n.dedupe = 'nudge:' || x.id || ':' || v_today)
             and not (x.notify_off @> array['reminder'])
  loop
    perform private.notify(t.id, 'reminder', null, me,
      coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Your manager')
        || ' reminded you to send today''s report.',
      'nudge:' || t.id || ':' || v_today);
    n := n + 1;
  end loop;
  return n;
end $function$;
revoke all on function public.report_remind(text, bigint[]) from public;
grant execute on function public.report_remind(text, bigint[]) to anon, authenticated;

-- The 4 pm reminder: not on a day off.
create or replace function private.make_reminders(p_user bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_today date := private.today();
  v_now timestamp := now() at time zone 'Africa/Nairobi';
  r record;
begin
  for r in select id, description, due_date from public.activity_reports
           where user_id = p_user and status <> 'done' and due_date <= v_today
  loop
    if r.due_date = v_today then
      perform private.notify(p_user, 'due_today', r.id, null, r.description,
        'due:' || r.id || ':' || v_today);
    else
      perform private.notify(p_user, 'overdue', r.id, null, r.description,
        'over:' || r.id || ':' || p_user);
    end if;
  end loop;
  for r in select id, description, assigned_by from public.activity_reports
           where assigned_by = p_user and user_id <> p_user and status <> 'done'
             and due_date < v_today
  loop
    perform private.notify(p_user, 'overdue', r.id, null, r.description,
      'late:' || r.id || ':' || p_user);
  end loop;
  if extract(isodow from v_today) < 6 and extract(hour from v_now) >= 16
     and (select department_id from private.app_users where id = p_user) is not null
     and not private.off_today(p_user)
     and not exists (select 1 from public.activity_reports
                     where user_id = p_user and report_date = v_today) then
    perform private.notify(p_user, 'reminder', null, null,
      'You haven''t submitted anything for today yet.',
      'remind:' || p_user || ':' || v_today);
  end if;
end $function$;

-- A manager's reminder reaches phones too (the 4 pm one comes while the
-- app is open, so it isn't pushed).
create or replace function public.push_claim(p_job_token text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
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
      and (n.kind in ('assigned', 'returned', 'mention')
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
end $function$;

create or replace function private.push_wake()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows
                 where kind in ('assigned', 'returned', 'mention')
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
end $function$;

-- Who has reported: who's off today, and who has been reminded today.
create or replace function public.report_summary(p_token text, p_from date, p_to date, p_department bigint, p_user bigint default null)
returns jsonb
language plpgsql
stable security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  scope text := private.report_scope(me);
  my_dept bigint := (select department_id from private.app_users where id = me);
  today date := private.today();
begin
  perform private.require_page(p_token, 'dailyReports');
  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'today', today,
    'working_days', (
      select count(*) from generate_series(p_from, least(p_to, today), interval '1 day') d
      where extract(isodow from d) < 6),
    'status', coalesce((
      select jsonb_object_agg(status, n) from (
        select r.status, count(*) n from public.activity_reports r
        where private.can_see_task(me, r)
          and (r.status <> 'done' or r.report_date between p_from and p_to)
          and (p_department is null or r.department_id = p_department)
          and (p_user is null or r.user_id = p_user)
        group by r.status) s), '{}'::jsonb),
    'review', coalesce((
      select jsonb_object_agg(review, n) from (
        select r.review, count(*) n from public.activity_reports r
        where private.can_see_task(me, r)
          and r.report_date between p_from and p_to
          and (p_department is null or r.department_id = p_department)
          and (p_user is null or r.user_id = p_user)
        group by r.review) s), '{}'::jsonb),
    'departments', coalesce((
      select jsonb_agg(x order by x->>'position', x->>'name') from (
        select jsonb_build_object(
          'id', d.id, 'name', d.name, 'position', lpad(d.position::text, 6, '0'),
          'activities', count(r.id) filter (where r.report_date between p_from and p_to),
          'completed', count(r.id) filter (where r.report_date between p_from and p_to
                                           and r.review = 'approved'),
          'open', count(r.id) filter (where r.status <> 'done'),
          'blocked', count(r.id) filter (where r.status = 'blocked'),
          'awaiting', count(r.id) filter (where r.review = 'submitted'),
          'people', count(distinct r.user_id) filter (where r.report_date between p_from and p_to),
          'outputs', coalesce((
            select jsonb_object_agg(k, total) from (
              select o.key k, sum((o.value #>> '{}')::int) total
              from public.activity_reports r2, jsonb_each(r2.outputs) o
              where r2.department_id = d.id
                and private.can_see_task(me, r2)
                and r2.report_date between p_from and p_to
                and (p_user is null or r2.user_id = p_user)
              group by o.key) t), '{}'::jsonb)) x
        from public.departments d
        left join public.activity_reports r
          on r.department_id = d.id
         and (r.status <> 'done' or r.report_date between p_from and p_to)
         and private.can_see_task(me, r)
         and (p_user is null or r.user_id = p_user)
        where (p_department is null or d.id = p_department)
          and (scope = 'all' or d.id = my_dept)
          and (p_user is null
               or d.id = (select department_id from private.app_users where id = p_user)
               or r.id is not null)
          and (d.active or r.id is not null)
        group by d.id) s), '[]'::jsonb),
    'compliance', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', u.id, 'full_name', u.full_name,
        'department_id', u.department_id,
        'department_name', (select name from public.departments where id = u.department_id),
        'days_submitted', (select count(distinct r.report_date) from public.activity_reports r
                           where r.user_id = u.id and r.report_date between p_from and p_to),
        'entries', (select count(*) from public.activity_reports r
                    where r.user_id = u.id and r.report_date between p_from and p_to),
        'open', (select count(*) from public.activity_reports r
                 where r.user_id = u.id and r.status <> 'done'),
        'last_date', (select max(r.report_date) from public.activity_reports r where r.user_id = u.id),
        'submitted_today', exists (select 1 from public.activity_reports r
                                   where r.user_id = u.id and r.report_date = today),
        'off_today', private.off_today(u.id),
        'reminded_today', exists (select 1 from public.report_notifications n
                                  where n.dedupe = 'nudge:' || u.id || ':' || today))
        order by lower(u.full_name))
      from private.app_users u
      where u.active and u.department_id is not null
        and (p_department is null or u.department_id = p_department)
        and (p_user is null or u.id = p_user)
        and (scope = 'all'
             or (scope = 'department' and u.department_id = my_dept)
             or u.id = me)), '[]'::jsonb),
    'overdue', coalesce((
      select jsonb_agg(private.report_json(r) order by r.due_date, r.id) from (
        select * from public.activity_reports r
        where r.status <> 'done' and r.due_date < today
          and private.can_see_task(me, r)
          and (p_department is null or r.department_id = p_department)
          and (p_user is null or r.user_id = p_user)
        order by r.due_date limit 200) r), '[]'::jsonb),
    'attention', coalesce((
      select jsonb_agg(private.report_json(r) order by r.updated_at desc, r.id desc) from (
        select * from public.activity_reports r
        where (r.status = 'blocked' or r.review = 'returned'
               or (r.urgency = 'urgent' and r.status <> 'done'))
          and private.can_see_task(me, r)
          and (p_department is null or r.department_id = p_department)
          and (p_user is null or r.user_id = p_user)
        order by r.updated_at desc limit 200) r), '[]'::jsonb)
  );
end $function$;
