-- Daily reports:
--   * Repeating tasks ("every week", "every month"). When one is done (or
--     sent for review), the next one is added to the same person's list,
--     due on the next date after today; the repeat moves to the new task.
--   * @mentions in comments: "@username" tells that person (if they can
--     see the task) with a "mentioned you" notification.

alter table public.activity_reports
  add column if not exists repeat text
  check (repeat is null or repeat in ('weekly', 'monthly'));

-- Older apps show a "mention" as a comment.
alter table public.report_notifications
  drop constraint if exists report_notifications_kind_check;
alter table public.report_notifications
  add constraint report_notifications_kind_check check (kind = any (array[
    'assigned', 'submitted', 'approved', 'returned', 'comment', 'blocked',
    'due_today', 'overdue', 'reminder', 'reassigned', 'mention']));

-- The next date after today for a task due on [p_from] repeating [p_repeat].
create or replace function private.next_repeat(p_from date, p_repeat text)
returns date language plpgsql stable set search_path = '' as $$
declare
  d date := coalesce(p_from, private.today());
  n int := 0;
begin
  loop
    n := n + 1;
    d := case p_repeat
           when 'weekly' then coalesce(p_from, private.today()) + 7 * n
           else (coalesce(p_from, private.today()) + make_interval(months => n))::date
         end;
    exit when d > private.today() or n > 600;
  end loop;
  return d;
end $$;

create or replace function public.report_save(p_token text, p_report jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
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
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into u from private.app_users where id = me;
  if rid is null and v_op is not null then
    -- Sent before (the reply never arrived): the same report again.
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
    if not (before.user_id = me or before.assigned_by is not distinct from me or u.role = 'admin') then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    if before.review in ('submitted', 'approved') and before.user_id = me
       and before.assigned_by is distinct from me and u.role is distinct from 'admin' then
      raise exception 'already_submitted' using errcode = '42501';
    end if;
    -- Older apps don't send it: keep what the task had.
    if not (p_report ? 'repeat') then v_repeat := before.repeat; end if;
    v_owner := before.user_id;
    v_assigned := before.assigned_by;
    if v_for is not null and v_for <> before.user_id
       and (before.assigned_by is not distinct from me or u.role = 'admin') then
      select * into owner from private.app_users where id = v_for and active;
      if owner.id is null then
        raise exception 'unknown_user' using errcode = '22023';
      end if;
      v_owner := owner.id;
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
      -- Reopened, or now someone else's: no longer a submission.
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
      -- Changed after approval: back for a fresh review.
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
    elsif before.assigned_by is not distinct from me and saved.user_id <> me
          and (saved.urgency <> before.urgency or saved.due_date is distinct from before.due_date
               or saved.description <> before.description) then
      perform private.notify(saved.user_id, 'assigned', saved.id, me,
        'Updated: ' || saved.description);
    end if;
    if saved.status = 'blocked' and before.status <> 'blocked' then
      perform private.notify(saved.assigned_by, 'blocked', saved.id, me, saved.blocker);
    end if;
  end if;

  -- A repeating task just done: the next one goes on the list, and the
  -- repeat moves to it (so reopening this one doesn't add another).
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

create or replace function public.report_comment_add(p_token text, p_report bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_body text := left(trim(coalesce(p_body, '')), 1000);
  m record;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_body) = 0 then
    raise exception 'description_required' using errcode = '22023';
  end if;
  insert into public.report_comments (report_id, user_id, body) values (p_report, me, v_body);
  perform private.notify(r.user_id, 'comment', r.id, me, v_body);
  if r.assigned_by is distinct from r.user_id then
    perform private.notify(r.assigned_by, 'comment', r.id, me, v_body);
  end if;
  if r.reviewed_by is distinct from r.user_id and r.reviewed_by is distinct from r.assigned_by then
    perform private.notify(r.reviewed_by, 'comment', r.id, me, v_body);
  end if;
  -- "@username": anyone else named who can see the task.
  for m in
    select distinct au.id
      from regexp_matches(v_body, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where au.id is distinct from r.user_id
       and au.id is distinct from r.assigned_by
       and au.id is distinct from r.reviewed_by
  loop
    if private.can_see_task(m.id, r) then
      perform private.notify(m.id, 'mention', r.id, me, v_body);
    end if;
  end loop;
  return public.report_comments(p_token, p_report);
end $function$;

revoke all on function private.next_repeat(date, text) from public, anon, authenticated;
