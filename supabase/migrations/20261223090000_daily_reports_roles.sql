-- Daily reports: who may do what on a task.
--
-- Every task has a reviewer: the person who gave it, else the head of the
-- doer's department; no department means no reviewer (an own task can
-- also be set to have none). Only the reviewer approves or returns it.
-- The assigner owns the title, details, due date, urgency and reviewer;
-- the doer owns the status and ticks the steps. Sending for review locks
-- the task; the sender can take it back until the reviewer opens it.
-- The person who gave a task cancels it (the history keeps it); an own
-- task is deleted by its owner.

alter table public.activity_reports
  add column if not exists reviewer_id bigint
    references private.app_users(id) on delete set null,
  add column if not exists review_seen_at timestamptz;

alter table public.activity_changes drop constraint if exists activity_changes_action_check;
alter table public.activity_changes add constraint activity_changes_action_check
  check (action in ('created', 'edited', 'deleted', 'cancelled', 'submitted',
                    'approved', 'returned', 'withdrawn'));

create index if not exists activity_reports_reviewer_idx
  on public.activity_reports (reviewer_id) where review = 'submitted';

-- The reviewer a task gets when nobody chose one.
create or replace function private.default_reviewer(p_owner bigint, p_assigned bigint)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_assigned is not null and p_assigned <> p_owner then p_assigned
    else (select h.id
            from private.app_users o
            join private.app_users h on h.department_id = o.department_id
           where o.id = p_owner and o.department_id is not null
             and h.active and h.report_access = 'head' and h.id <> p_owner
           order by h.id limit 1)
  end;
$$;
revoke all on function private.default_reviewer(bigint, bigint) from public, anon, authenticated;

update public.activity_reports
   set reviewer_id = private.default_reviewer(user_id, assigned_by)
 where reviewer_id is null;

-- What someone is to a task: 'own' (theirs, nobody gave it), 'assigner'
-- (gave it to someone), 'doer' (was given it), 'reviewer', or 'viewer'.
create or replace function private.task_role(p_user bigint, r public.activity_reports)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when r.user_id = p_user and (r.assigned_by is null or r.assigned_by = p_user) then 'own'
    when r.assigned_by = p_user then 'assigner'
    when r.user_id = p_user then 'doer'
    when r.reviewer_id = p_user then 'reviewer'
    else 'viewer' end;
$$;
revoke all on function private.task_role(bigint, public.activity_reports) from public, anon, authenticated;

-- Only the reviewer approves or returns. A task sent before reviewers
-- existed, or whose reviewer has left, falls to whoever sees everything.
create or replace function private.can_review(p_user bigint, r public.activity_reports)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(r.user_id <> p_user and (
    r.reviewer_id = p_user
    or (private.report_scope(p_user) = 'all'
        and (r.reviewer_id is null
             or not exists (select 1 from private.app_users
                             where id = r.reviewer_id and active)))), false);
$$;

create or replace function private.can_see_task(p_user bigint, r public.activity_reports)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(r.user_id = p_user or r.assigned_by is not distinct from p_user
      or r.reviewer_id is not distinct from p_user
      or private.can_see_report(p_user, r.user_id, r.department_id), false);
$$;

create or replace function private.report_json(r public.activity_reports)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select to_jsonb(r) || jsonb_build_object(
    'user_name', (select full_name from private.app_users where id = r.user_id),
    'department_name', (select name from public.departments where id = r.department_id),
    'assigned_by_name', (select full_name from private.app_users where id = r.assigned_by),
    'reviewed_by_name', (select full_name from private.app_users where id = r.reviewed_by),
    'reviewer_name', (select full_name from private.app_users where id = r.reviewer_id),
    'comment_count', (select count(*) from public.report_comments c
                      where c.report_id = r.id and c.kind = 'comment'),
    'file_count', (select count(*) from public.report_files f
                   where f.report_id = r.id),
    'last_review_note', (select c.body from public.report_comments c
                         where c.report_id = r.id and c.kind in ('approved', 'returned')
                         order by c.id desc limit 1));
$$;

-- A reviewer the owner of a task may have: active, someone else.
create or replace function private.check_reviewer(p_reviewer bigint, p_owner bigint)
returns bigint
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_reviewer is null then return null; end if;
  if p_reviewer = p_owner or not exists (
       select 1 from private.app_users where id = p_reviewer and active) then
    raise exception 'bad_reviewer' using errcode = '22023';
  end if;
  return p_reviewer;
end $$;
revoke all on function private.check_reviewer(bigint, bigint) from public, anon, authenticated;

-- The doer ticks steps and adds them but doesn't change or remove the
-- assigner's; the assigner adds, edits and removes them but doesn't tick.
create or replace function private.check_steps(p_role text, p_old jsonb, p_new jsonb)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_role = 'doer' and exists (
       select 1 from jsonb_array_elements(coalesce(p_old, '[]')) o
        where not exists (select 1 from jsonb_array_elements(p_new) n
                           where n->>'id' = o->>'id' and n->>'text' = o->>'text')) then
    raise exception 'steps_by_assigner' using errcode = '42501';
  end if;
  if p_role = 'assigner' and exists (
       select 1 from jsonb_array_elements(p_new) n
        where (n->>'done')::boolean is distinct from coalesce((
          select (o->>'done')::boolean from jsonb_array_elements(coalesce(p_old, '[]')) o
           where o->>'id' = n->>'id'), false)) then
    raise exception 'ticks_by_doer' using errcode = '42501';
  end if;
end $$;
revoke all on function private.check_steps(text, jsonb, jsonb) from public, anon, authenticated;

create or replace function public.report_save(p_token text, p_report jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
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
  v_role text;
  v_status text := coalesce(nullif(p_report->>'status', ''), 'to_do');
  v_urgency text := coalesce(nullif(p_report->>'urgency', ''), 'normal');
  v_due date := nullif(p_report->>'due_date', '')::date;
  v_due_time time := nullif(p_report->>'due_time', '')::time;
  v_submit boolean := coalesce((p_report->>'submit')::boolean, false);
  v_title text := trim(coalesce(p_report->>'description', ''));
  v_details text := left(trim(coalesce(p_report->>'details', '')), 4000);
  v_reference text := left(trim(coalesce(p_report->>'reference', '')), 200);
  v_repeat text := nullif(p_report->>'repeat', '');
  v_has_reviewer boolean := p_report ? 'reviewer_id';
  v_reviewer bigint := nullif(p_report->>'reviewer_id', '')::bigint;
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
  v_seen timestamptz;
  v_done_on date := nullif(p_report->>'done_on', '')::date;
  v_checklist jsonb;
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
  if v_status not in ('to_do', 'in_progress', 'blocked', 'waiting', 'done') then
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
    v_role := private.task_role(me, before);
    if v_role not in ('own', 'assigner', 'doer') then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    if before.review in ('submitted', 'approved') then
      raise exception 'already_submitted' using errcode = '42501';
    end if;
    if not (p_report ? 'repeat') then v_repeat := before.repeat; end if;
    if not (p_report ? 'due_time') then v_due_time := before.due_time; end if;
    if not v_has_reviewer then v_reviewer := before.reviewer_id; end if;
    -- The doer changes the status, the steps and the counts; what the task
    -- is, when it's due and who reviews it are the assigner's.
    if v_role = 'doer'
       and (left(v_title, 2000) <> before.description
            or v_details <> before.details
            or v_due is distinct from before.due_date
            or v_due_time is distinct from before.due_time
            or v_urgency <> before.urgency
            or v_repeat is distinct from before.repeat
            or v_reviewer is distinct from before.reviewer_id
            or (v_for is not null and v_for <> before.user_id)) then
      raise exception 'set_by_assigner' using errcode = '42501';
    end if;
    -- The assigner sees the status; the doer sets it.
    if v_role = 'assigner' and (v_status <> before.status or v_submit) then
      raise exception 'status_by_doer' using errcode = '42501';
    end if;
    v_owner := before.user_id;
    v_assigned := before.assigned_by;
    if v_for is not null and v_for <> before.user_id then
      select * into owner from private.app_users where id = v_for and active;
      if owner.id is null then
        raise exception 'unknown_user' using errcode = '22023';
      end if;
      if v_role = 'own' and not private.can_assign(me) then
        raise exception 'not_allowed' using errcode = '42501';
      end if;
      v_owner := owner.id;
      -- Giving away your own task makes you the one who assigned it.
      v_assigned := coalesce(before.assigned_by, me);
      if not v_has_reviewer then
        v_reviewer := private.default_reviewer(v_owner, v_assigned);
      end if;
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
    if not v_has_reviewer then v_reviewer := private.default_reviewer(v_owner, me); end if;
  else
    v_owner := me;
    v_dept := u.department_id;
    if not v_has_reviewer then v_reviewer := private.default_reviewer(me, null); end if;
  end if;
  v_reviewer := private.check_reviewer(v_reviewer, v_owner);

  if v_due is null then v_due_time := null; end if;
  if v_status = 'blocked' and length(trim(coalesce(p_report->>'blocker', ''))) = 0 then
    raise exception 'blocker_required' using errcode = '22023';
  end if;
  if v_status = 'waiting' and length(trim(coalesce(p_report->>'blocker', ''))) = 0 then
    raise exception 'waiting_required' using errcode = '22023';
  end if;
  -- Done without a review only when nobody reviews it.
  if v_status = 'done' and not v_submit and v_reviewer is not null
     and (rid is null or before.status <> 'done') then
    raise exception 'needs_review' using errcode = '42501';
  end if;
  -- Nobody to send it to: sending it just finishes it.
  if v_submit and v_reviewer is null then v_submit := false; end if;
  v_checklist := case when p_report ? 'checklist'
    then private.clean_checklist(p_report->'checklist')
    else coalesce(before.checklist, '[]'::jsonb) end;
  if rid is not null then
    perform private.check_steps(v_role, before.checklist, v_checklist);
  end if;

  v_outputs := case when rid is null
    then private.clean_outputs(p_report->'outputs', v_dept)
    else private.clean_outputs(p_report->'outputs', v_dept, before.outputs) end;

  v_review := coalesce(before.review, 'none');
  v_report_date := before.report_date;
  v_submitted := before.submitted_at;
  v_reviewed_by := before.reviewed_by;
  v_reviewed_at := before.reviewed_at;
  v_seen := before.review_seen_at;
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
    v_seen := null;
  elsif v_status = 'done' and v_reviewer is null
        and (rid is null or before.status <> 'done') then
    -- Done with nobody to review it: it counts for today's report.
    v_report_date := case
      when v_done_on between private.today() - 7 and private.today() then v_done_on
      else private.today() end;
    v_submitted := now();
  elsif rid is not null and v_status <> 'done' and before.status = 'done'
        and v_review = 'none' then
    v_report_date := null;
    v_submitted := null;
  end if;

  if rid is null then
    insert into public.activity_reports (user_id, department_id, report_date,
        description, details, reference, outputs, status, blocker, urgency,
        due_date, assigned_by, review, submitted_at, client_op, repeat,
        due_time, opened_at, checklist, reviewer_id)
      values (v_owner, v_dept, v_report_date, left(v_title, 2000),
        v_details, v_reference, v_outputs,
        v_status, case when v_status in ('blocked', 'waiting')
          then left(trim(coalesce(p_report->>'blocker', '')), 1000) else '' end,
        v_urgency,
        v_due, v_assigned, v_review, v_submitted, v_op, v_repeat,
        v_due_time, case when v_owner = me then now() end, v_checklist, v_reviewer)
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
        blocker = case when v_status in ('blocked', 'waiting')
                       then left(trim(coalesce(p_report->>'blocker', '')), 1000) else '' end,
        urgency = v_urgency,
        due_date = v_due,
        due_time = v_due_time,
        opened_at = case when v_owner <> before.user_id and v_owner <> me
                         then null else before.opened_at end,
        assigned_by = v_assigned,
        review = v_review,
        submitted_at = v_submitted,
        reviewed_by = v_reviewed_by,
        reviewed_at = v_reviewed_at,
        review_seen_at = v_seen,
        reviewer_id = v_reviewer,
        repeat = v_repeat,
        checklist = v_checklist,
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
      perform private.notify(saved.user_id, 'assigned', saved.id, me,
        'Updated: ' || saved.description);
    end if;
    if saved.status in ('blocked', 'waiting') and before.status <> saved.status then
      perform private.notify(coalesce(saved.assigned_by, saved.reviewer_id), 'blocked',
        saved.id, me, saved.blocker);
    end if;
  end if;

  if saved.repeat is not null and saved.status = 'done'
     and (rid is null or before.status <> 'done') then
    insert into public.activity_reports (user_id, department_id, description,
        details, reference, outputs, status, blocker, urgency, due_date,
        assigned_by, review, repeat, due_time, opened_at, checklist, reviewer_id)
      values (saved.user_id, saved.department_id, saved.description,
        saved.details, saved.reference, '{}', 'to_do', '', saved.urgency,
        private.next_repeat(saved.due_date, saved.repeat),
        saved.assigned_by, 'none', saved.repeat, saved.due_time, now(),
        (select coalesce(jsonb_agg(i || '{"done": false}'::jsonb), '[]'::jsonb)
           from jsonb_array_elements(saved.checklist) i),
        saved.reviewer_id)
      returning * into nxt;
    insert into public.activity_changes (report_id, changed_by, action, after)
      values (nxt.id, me, 'created', to_jsonb(nxt));
    update public.activity_reports set repeat = null where id = saved.id
      returning * into saved;
  end if;

  if v_submit then
    insert into public.report_comments (report_id, user_id, kind, body)
      values (saved.id, me, 'submitted', left(trim(coalesce(p_report->>'note', '')), 1000));
    perform private.notify(saved.reviewer_id, 'submitted', saved.id, me, saved.description);
  end if;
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

-- Steps: the doer ticks them and may add more; the assigner adds, edits
-- and removes them but doesn't tick.
create or replace function public.report_checklist(p_token text, p_report bigint, p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  saved public.activity_reports;
  v_role text;
  v_new jsonb := private.clean_checklist(p_items);
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  v_role := private.task_role(me, r);
  if v_role not in ('own', 'assigner', 'doer') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if r.review in ('submitted', 'approved') then
    raise exception 'already_submitted' using errcode = '42501';
  end if;
  perform private.check_steps(v_role, r.checklist, v_new);
  update public.activity_reports
     set checklist = v_new, updated_at = now()
   where id = p_report
   returning * into saved;
  insert into public.activity_changes (report_id, changed_by, action, before, after)
    values (p_report, me, 'edited', to_jsonb(r), to_jsonb(saved));
  return private.report_json(saved);
end $function$;

-- Opening a task: the doer's first look, and the reviewer's (after which
-- the sender can't take it back).
create or replace function public.report_open(p_token text, p_report bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  update public.activity_reports set opened_at = now()
    where id = p_report and user_id = me and opened_at is null;
  update public.activity_reports set review_seen_at = now()
    where id = p_report and review = 'submitted' and review_seen_at is null
      and user_id <> me and private.can_review(me, activity_reports);
end $function$;

create or replace function public.report_withdraw(p_token text, p_report bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  saved public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if r.user_id is distinct from me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if r.review <> 'submitted' then
    raise exception 'not_submitted' using errcode = '22023';
  end if;
  if r.review_seen_at is not null then
    raise exception 'already_seen' using errcode = '42501';
  end if;
  update public.activity_reports set
      review = case when (select c.kind from public.report_comments c
                          where c.report_id = p_report
                            and c.kind in ('approved', 'returned')
                          order by c.id desc limit 1) = 'returned'
                    then 'returned' else 'none' end,
      status = 'in_progress', report_date = null,
      submitted_at = null, updated_at = now()
    where id = p_report
    returning * into saved;
  delete from public.report_comments
    where id = (select max(id) from public.report_comments
                where report_id = p_report and kind = 'submitted');
  delete from public.report_notifications
    where report_id = p_report and kind = 'submitted' and read_at is null;
  insert into public.activity_changes (report_id, changed_by, action, before, after)
    values (p_report, me, 'withdrawn', to_jsonb(r), to_jsonb(saved));
  return private.report_json(saved);
end $function$;

-- An own task is deleted by its owner; a task you gave is cancelled (the
-- history keeps it, and the person doing it is told).
create or replace function public.report_delete(p_token text, p_report bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_role text;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then return; end if;
  v_role := private.task_role(me, r);
  if v_role not in ('own', 'assigner')
     or (v_role = 'own' and r.review in ('submitted', 'approved'))
     or (v_role = 'assigner' and r.review = 'approved') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.activity_reports where id = p_report;
  insert into public.activity_changes (report_id, changed_by, action, before)
    values (p_report, me, case when v_role = 'assigner' then 'cancelled' else 'deleted' end,
            to_jsonb(r));
  if v_role = 'assigner' then
    perform private.notify(r.user_id, 'reassigned', null, me, 'Cancelled: ' || r.description);
  end if;
end $function$;

-- The doer asks the assigner for more time: a line in the conversation
-- and a notification.
create or replace function public.report_ask_time(p_token text, p_report bigint, p_until date, p_note text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_body text;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if private.task_role(me, r) <> 'doer' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_until is null or p_until < private.today() then
    raise exception 'bad_date' using errcode = '22023';
  end if;
  v_body := left('Asked for more time, until ' || trim(to_char(p_until, 'FMDay FMDD FMMonth'))
    || coalesce(nullif(': ' || trim(coalesce(p_note, '')), ': '), '.'), 1000);
  insert into public.report_comments (report_id, user_id, body) values (p_report, me, v_body);
  perform private.notify(r.assigned_by, 'comment', r.id, me, v_body);
  return public.report_comments(p_token, p_report);
end $function$;

-- The assigner nudges the person doing it, once a day per task.
create or replace function public.report_nudge(p_token text, p_report bigint)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_name text := (select full_name from private.app_users where id = me);
  v_key text;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if private.task_role(me, r) <> 'assigner' or r.status = 'done' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  v_key := 'tasknudge:' || r.id || ':' || private.today();
  if exists (select 1 from public.report_notifications where dedupe = v_key) then
    return false;
  end if;
  perform private.notify(r.user_id, 'reminder', r.id, me,
    coalesce(nullif(split_part(v_name, ' ', 1), ''), 'Your manager')
      || ' asked how “' || left(r.description, 200) || '” is going.', v_key);
  return true;
end $function$;

-- When daily reports are due (Nairobi time).
create or replace function private.report_deadline()
returns time
language sql
immutable
set search_path = ''
as $$ select time '17:30' $$;

-- Who reported each working day: sent on time, late, missed, off or not
-- yet; plus how many reviews were approved and returned. A day's report
-- is the first task someone sent (or finished) for that day.
create or replace function public.report_days(p_token text, p_from date, p_to date,
                                              p_department bigint default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_today date := private.today();
  v_to date := least(p_to, v_today);
begin
  perform private.require_page(p_token, 'dailyReports');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'bad_range' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'deadline', to_char(private.report_deadline(), 'HH24:MI'),
    'today', v_today,
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', x.id, 'name', x.full_name,
          'department_id', x.department_id,
          'department_name', (select name from public.departments where id = x.department_id),
          'days', (
            select coalesce(jsonb_agg(jsonb_build_object(
                'day', d.day,
                'state', case
                  when s.at is not null and (s.at at time zone 'Africa/Nairobi')::time
                       <= private.report_deadline() then 'sent'
                  when s.at is not null then 'late'
                  when off.day is not null then 'off'
                  when d.day = v_today then 'not_yet'
                  else 'missed' end,
                'at', s.at) order by d.day), '[]'::jsonb)
            from (select g::date as day from generate_series(p_from, v_to, '1 day') g
                   where extract(isodow from g) < 6) d
            left join lateral (
              select min(coalesce(r.submitted_at, r.reviewed_at, r.updated_at)) at
                from public.activity_reports r
               where r.user_id = x.id and r.report_date = d.day) s on true
            left join lateral (
              select w.date::date as day
                from public.staff_day_off o
                join public.work_days w on w.id = o.day_id
               where o.staff_id = x.staff_id and w.date = d.day::text
               limit 1) off on true)
        ) order by x.full_name)
      from private.app_users x
      where x.active and x.department_id is not null
        and (p_department is null or x.department_id = p_department)
        and (x.id = me or private.can_see_report(me, x.id, x.department_id))), '[]'::jsonb),
    'approved', (select count(*) from public.report_comments c
                   join public.activity_reports r on r.id = c.report_id
                  where c.kind = 'approved'
                    and (c.created_at at time zone 'Africa/Nairobi')::date between p_from and p_to
                    and (p_department is null or r.department_id = p_department)
                    and private.can_see_task(me, r)),
    'returned', (select count(*) from public.report_comments c
                   join public.activity_reports r on r.id = c.report_id
                  where c.kind = 'returned'
                    and (c.created_at at time zone 'Africa/Nairobi')::date between p_from and p_to
                    and (p_department is null or r.department_id = p_department)
                    and private.can_see_task(me, r)));
end $function$;

revoke all on function public.report_ask_time(text, bigint, date, text) from public;
revoke all on function public.report_nudge(text, bigint) from public;
revoke all on function public.report_days(text, date, date, bigint) from public;
grant execute on function public.report_ask_time(text, bigint, date, text) to anon, authenticated, service_role;
grant execute on function public.report_nudge(text, bigint) to anon, authenticated, service_role;
grant execute on function public.report_days(text, date, date, bigint) to anon, authenticated, service_role;

-- The setup the app needs to show who reviews a new task and when
-- today's report is due: department heads and the deadline.
create or replace function public.reports_meta(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  scope text := private.report_scope(me);
begin
  perform private.require_page(p_token, 'dailyReports');
  return jsonb_build_object(
    'today', private.today(),
    'now', private.kenya_now_text(),
    'deadline', to_char(private.report_deadline(), 'HH24:MI'),
    'me', private.user_json(me) || jsonb_build_object(
      'scope', scope, 'can_assign', private.can_assign(me)),
    'departments', coalesce((
      select jsonb_agg(to_jsonb(d) order by d.position, d.name)
      from public.departments d), '[]'::jsonb),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', u.id, 'full_name', u.full_name,
               'department_id', u.department_id, 'active', u.active,
               'staff_id', u.staff_id)
             order by lower(u.full_name))
      from private.app_users u
      where scope <> 'own' or u.id = me), '[]'::jsonb),
    'mentionable', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', u.id, 'full_name', u.full_name, 'username', u.username)
             order by lower(u.full_name))
      from private.app_users u
      where u.active and u.id <> me), '[]'::jsonb),
    'heads', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'department_id', u.department_id)
             order by u.id)
      from private.app_users u
      where u.active and u.report_access = 'head' and u.department_id is not null),
      '[]'::jsonb)
  );
end $function$;
