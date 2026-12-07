-- Daily reports, 3.3.0:
-- - Sent for review (or approved): nobody changes it or deletes it, the
--   person who gave it, a head and an admin included; they comment. Its
--   owner takes it back to change it.
-- - A due time beside the due date. When it passes (5 pm when there's no
--   time) and the task hasn't been sent for review, its owner and whoever
--   gave it are told, once ('overdue', pushed to phones). That's the only
--   reminder now: no "due today" note and no 4 pm "send your report".
-- - opened_at: when its owner first opened it; a task given to someone
--   is new to them until then.
-- - pinned_by: who pinned it to the top of their board.

alter table public.activity_reports
  add column if not exists due_time time,
  add column if not exists opened_at timestamptz,
  add column if not exists pinned_by bigint[] not null default '{}';

-- Everything there today counts as seen.
update public.activity_reports set opened_at = coalesce(created_at, now())
  where opened_at is null;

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
  v_due_time time := nullif(p_report->>'due_time', '')::time;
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
  m record;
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
    -- Sent for review (or approved): nobody changes it, its owner, the
    -- person who gave it, a head or an admin. A comment is still open to
    -- them; its owner can take it back.
    if before.review in ('submitted', 'approved') then
      raise exception 'already_submitted' using errcode = '42501';
    end if;
    if not (p_report ? 'repeat') then v_repeat := before.repeat; end if;
    if not (p_report ? 'due_time') then v_due_time := before.due_time; end if;
    -- Given to you by someone else: what they set stays theirs.
    if before.user_id = me and before.assigned_by is not null
       and before.assigned_by <> me
       and (left(v_title, 2000) <> before.description
            or v_due is distinct from before.due_date
            or v_due_time is distinct from before.due_time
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

  if v_due is null then v_due_time := null; end if;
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
        due_date, assigned_by, review, submitted_at, client_op, repeat,
        due_time, opened_at)
      values (v_owner, v_dept, v_report_date, left(v_title, 2000),
        v_details, v_reference, v_outputs,
        v_status, left(trim(coalesce(p_report->>'blocker', '')), 1000), v_urgency,
        v_due, v_assigned, v_review, v_submitted, v_op, v_repeat,
        v_due_time, case when v_owner = me then now() end)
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
        due_time = v_due_time,
        -- Given to someone new: new to them until they open it.
        opened_at = case when v_owner <> before.user_id and v_owner <> me
                         then null else before.opened_at end,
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
               or saved.due_time is distinct from before.due_time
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
        assigned_by, review, repeat, due_time, opened_at)
      values (saved.user_id, saved.department_id, saved.description,
        saved.details, saved.reference, '{}', 'to_do', '', saved.urgency,
        private.next_repeat(saved.due_date, saved.repeat),
        saved.assigned_by, 'none', saved.repeat, saved.due_time, now())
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
  -- @someone in the details, newly: they're told (if they can see it).
  for m in
    select distinct au.id
      from regexp_matches(saved.details, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where au.id <> me
       and not coalesce(before.details ~* ('@' || au.username || '([^A-Za-z0-9._-]|$)'), false)
  loop
    if private.can_see_task(m.id, saved) then
      perform private.notify(m.id, 'mention', saved.id, me,
        'Details: ' || left(saved.details, 280));
    end if;
  end loop;
  return private.report_json(saved);
end $function$;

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
  -- Waiting for review: not deleted by anyone (its owner takes it back
  -- first).
  if r.review = 'submitted'
     or not (r.assigned_by is not distinct from me or v_role = 'admin'
             or (r.user_id = me and r.assigned_by is null
                 and r.review not in ('submitted', 'approved'))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.activity_reports where id = p_report;
  insert into public.activity_changes (report_id, changed_by, action, before)
    values (p_report, me, 'deleted', to_jsonb(r));
end $function$;

-- Its owner opened it: no longer new.
create or replace function public.report_open(p_token text, p_report bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  update public.activity_reports set opened_at = now()
    where id = p_report and user_id = me and opened_at is null;
end $function$;

-- Pinned to the top of this person's board, or not.
create or replace function public.report_pin(p_token text, p_report bigint, p_on boolean)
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
  update public.activity_reports
     set pinned_by = array_remove(pinned_by, me)
                     || case when p_on then array[me] else '{}'::bigint[] end
   where id = p_report
   returning * into r;
  return private.report_json(r);
end $function$;

-- When a task is due: its date at its time (5 pm without one), Kenya time.
create or replace function private.due_at(r public.activity_reports)
returns timestamptz
language sql
stable
set search_path to ''
as $$
  select case when r.due_date is null then null
    else (r.due_date + coalesce(r.due_time, time '17:00'))
         at time zone 'Africa/Nairobi' end;
$$;

-- Due and not sent for review: its owner and whoever gave it are told,
-- once per due time. Only what fell due in the last two days (nothing
-- older the first time this runs).
create or replace function private.due_alerts()
returns int
language plpgsql
security definer
set search_path to ''
as $function$
declare
  r public.activity_reports;
  v_at timestamptz;
  n int := 0;
  v_when text;
begin
  for r in select * from public.activity_reports a
           where a.due_date between private.today() - 2 and private.today()
             and a.review not in ('submitted', 'approved')
             and not (a.status = 'done' and a.review = 'none')
  loop
    v_at := private.due_at(r);
    if v_at > now() or v_at < now() - interval '2 days' then continue; end if;
    v_when := to_char(v_at at time zone 'Africa/Nairobi', 'FMHH12:MI am');
    v_when := replace(v_when, ':00', '');
    perform private.notify(r.user_id, 'overdue', r.id, null,
      'Not sent for review by ' || v_when || ': ' || r.description,
      'due:' || r.id || ':' || v_at);
    if r.assigned_by is not null and r.assigned_by <> r.user_id then
      perform private.notify(r.assigned_by, 'overdue', r.id, null,
        (select full_name from private.app_users where id = r.user_id)
          || ' hasn''t sent it for review (due ' || v_when || '): '
          || r.description,
        'late:' || r.id || ':' || v_at);
    end if;
    n := n + 1;
  end loop;
  return n;
end $function$;

-- Opening the app no longer makes "due today" or 4 pm notes; the due
-- check runs on its own every 5 minutes.
create or replace function private.make_reminders(p_user bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  -- Nothing to do here any more (kept: the badge still calls it).
  return;
end $function$;

do $$
begin
  perform cron.schedule('report-due-alerts', '*/5 * * * *',
    $job$select private.due_alerts()$job$);
end $$;

-- Pushed to phones: also 'overdue'.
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
      and (n.kind in ('assigned', 'returned', 'mention', 'overdue')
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
                 where kind in ('assigned', 'returned', 'mention', 'overdue')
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
