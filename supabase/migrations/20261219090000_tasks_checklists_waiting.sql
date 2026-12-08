-- Daily reports, 3.4.0:
-- - A checklist on a task: [{id, text, done}], up to 50 items. Its owner,
--   whoever gave it, a head over it or an admin ticks and edits it (not
--   while it waits for review or is approved). A repeating task's next
--   one has the same checklist, nothing ticked.
-- - Waiting on someone: a status beside Blocked, with who or what (kept
--   in blocker). No due-time alert while waiting.
-- - Snooze: off its owner's board until a day; no due alert until then.
-- - board_rank: the owner's own order of their cards (drag to reorder).
-- - report_week_summary: a week per person for whoever oversees them.

alter table public.activity_reports
  add column if not exists checklist jsonb not null default '[]'::jsonb,
  add column if not exists snoozed_until date,
  add column if not exists board_rank int;

alter table public.activity_reports
  drop constraint if exists activity_reports_status_check;
alter table public.activity_reports
  add constraint activity_reports_status_check
  check (status = any (array['to_do', 'in_progress', 'blocked', 'waiting', 'done']));

alter table public.activity_reports
  drop constraint if exists activity_reports_checklist_check;
alter table public.activity_reports
  add constraint activity_reports_checklist_check
  check (jsonb_typeof(checklist) = 'array' and jsonb_array_length(checklist) <= 50);

-- A checklist as sent, made safe: items with text (trimmed, 300 at most),
-- a short id and done true/false; 50 at most.
create or replace function private.clean_checklist(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', left(coalesce(nullif(trim(i->>'id'), ''), md5(i::text || n::text)), 40),
      'text', left(trim(i->>'text'), 300),
      'done', coalesce((i->>'done')::boolean, false)) order by n), '[]'::jsonb)
    from jsonb_array_elements(
           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
         with ordinality x(i, n)
   where n <= 50
     and jsonb_typeof(i) = 'object'
     and length(trim(coalesce(i->>'text', ''))) > 0;
$$;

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
  if v_status = 'waiting' and length(trim(coalesce(p_report->>'blocker', ''))) = 0 then
    raise exception 'waiting_required' using errcode = '22023';
  end if;
  -- A checklist sent: cleaned; none sent: the one it had.
  v_checklist := case when p_report ? 'checklist'
    then private.clean_checklist(p_report->'checklist')
    else coalesce(before.checklist, '[]'::jsonb) end;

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
        due_time, opened_at, checklist)
      values (v_owner, v_dept, v_report_date, left(v_title, 2000),
        v_details, v_reference, v_outputs,
        v_status, case when v_status in ('blocked', 'waiting')
          then left(trim(coalesce(p_report->>'blocker', '')), 1000) else '' end,
        v_urgency,
        v_due, v_assigned, v_review, v_submitted, v_op, v_repeat,
        v_due_time, case when v_owner = me then now() end, v_checklist)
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
        -- Given to someone new: new to them until they open it.
        opened_at = case when v_owner <> before.user_id and v_owner <> me
                         then null else before.opened_at end,
        assigned_by = v_assigned,
        review = v_review,
        submitted_at = v_submitted,
        reviewed_by = v_reviewed_by,
        reviewed_at = v_reviewed_at,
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
        assigned_by, review, repeat, due_time, opened_at, checklist)
      values (saved.user_id, saved.department_id, saved.description,
        saved.details, saved.reference, '{}', 'to_do', '', saved.urgency,
        private.next_repeat(saved.due_date, saved.repeat),
        saved.assigned_by, 'none', saved.repeat, saved.due_time, now(),
        (select coalesce(jsonb_agg(i || '{"done": false}'::jsonb), '[]'::jsonb)
           from jsonb_array_elements(saved.checklist) i))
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
             -- Waiting on someone, or snoozed: no alert until it's back.
             and a.status <> 'waiting'
             and (a.snoozed_until is null or a.snoozed_until <= private.today())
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


-- Ticks or edits a task's checklist (no full save, so two people ticking
-- don't undo each other's other changes).
create or replace function public.report_checklist(p_token text, p_report bigint, p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_role text;
  r public.activity_reports;
  saved public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select role into v_role from private.app_users where id = me;
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not (r.user_id = me or r.assigned_by is not distinct from me
          or v_role = 'admin' or private.can_review(me, r)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if r.review in ('submitted', 'approved') then
    raise exception 'already_submitted' using errcode = '42501';
  end if;
  update public.activity_reports
     set checklist = private.clean_checklist(p_items), updated_at = now()
   where id = p_report
   returning * into saved;
  insert into public.activity_changes (report_id, changed_by, action, before, after)
    values (p_report, me, 'edited', to_jsonb(r), to_jsonb(saved));
  return private.report_json(saved);
end $function$;

-- Snoozed off its owner's board until a day (null: back now).
create or replace function public.report_snooze(p_token text, p_report bigint, p_until date)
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
  if p_until is not null
     and (p_until <= private.today() or p_until > private.today() + 366) then
    raise exception 'bad_snooze' using errcode = '22023';
  end if;
  update public.activity_reports
     set snoozed_until = p_until
   where id = p_report and user_id = me
     and review not in ('submitted', 'approved')
   returning * into r;
  if r.id is null then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return private.report_json(r);
end $function$;

-- The owner's own order of their cards: [ids] top to bottom. Only their
-- own tasks change.
create or replace function public.report_reorder(p_token text, p_ids bigint[])
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  if coalesce(array_length(p_ids, 1), 0) > 500 then
    raise exception 'too_many' using errcode = '22023';
  end if;
  update public.activity_reports a
     set board_rank = x.n
    from unnest(p_ids) with ordinality x(id, n)
   where a.id = x.id and a.user_id = me;
end $function$;

-- A week (from p_from, 7 days) for each person this one may see: what
-- was given, sent, approved and returned that week, what's open, waiting,
-- blocked and late now, and how much was sent by its due time.
create or replace function public.report_week_summary(p_token text, p_from date)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_from timestamptz;
  v_to timestamptz;
begin
  perform private.require_page(p_token, 'dailyReports');
  if p_from is null then
    raise exception 'bad_date' using errcode = '22023';
  end if;
  v_from := p_from::timestamp at time zone 'Africa/Nairobi';
  v_to := (p_from + 7)::timestamp at time zone 'Africa/Nairobi';
  return coalesce((
    select jsonb_agg(x order by x->>'name')
      from (
        select jsonb_build_object(
          'user_id', u.id,
          'name', u.full_name,
          'department_id', u.department_id,
          'department_name', (select name from public.departments d where d.id = u.department_id),
          'given', (select count(*) from public.activity_reports r
                     where r.user_id = u.id and r.assigned_by is not null
                       and r.assigned_by <> u.id
                       and r.created_at >= v_from and r.created_at < v_to),
          'added', (select count(*) from public.activity_reports r
                     where r.user_id = u.id
                       and (r.assigned_by is null or r.assigned_by = u.id)
                       and r.created_at >= v_from and r.created_at < v_to),
          'sent', (select count(*) from public.report_comments c
                    join public.activity_reports r on r.id = c.report_id
                   where r.user_id = u.id and c.kind = 'submitted'
                     and c.created_at >= v_from and c.created_at < v_to),
          'on_time', (select count(*) from public.report_comments c
                       join public.activity_reports r on r.id = c.report_id
                      where r.user_id = u.id and c.kind = 'submitted'
                        and c.created_at >= v_from and c.created_at < v_to
                        and (r.due_date is null or c.created_at <= private.due_at(r))),
          'approved', (select count(*) from public.report_comments c
                        join public.activity_reports r on r.id = c.report_id
                       where r.user_id = u.id and c.kind = 'approved'
                         and c.created_at >= v_from and c.created_at < v_to),
          'returned', (select count(*) from public.report_comments c
                        join public.activity_reports r on r.id = c.report_id
                       where r.user_id = u.id and c.kind = 'returned'
                         and c.created_at >= v_from and c.created_at < v_to),
          'open', (select count(*) from public.activity_reports r
                    where r.user_id = u.id and r.review not in ('submitted', 'approved')
                      and (r.status <> 'done' or r.review = 'returned')),
          'waiting', (select count(*) from public.activity_reports r
                       where r.user_id = u.id and r.status = 'waiting'),
          'blocked', (select count(*) from public.activity_reports r
                       where r.user_id = u.id and r.status = 'blocked'),
          'late', (select count(*) from public.activity_reports r
                    where r.user_id = u.id and r.review not in ('submitted', 'approved')
                      and (r.status <> 'done' or r.review = 'returned')
                      and r.due_date is not null and private.due_at(r) < now()),
          'late_titles', (select coalesce(jsonb_agg(jsonb_build_object(
                              'id', t.id, 'title', t.description,
                              'due_date', t.due_date) order by t.due_date), '[]'::jsonb)
                           from (select r.id, r.description, r.due_date
                                   from public.activity_reports r
                                  where r.user_id = u.id
                                    and r.review not in ('submitted', 'approved')
                                    and (r.status <> 'done' or r.review = 'returned')
                                    and r.due_date is not null and private.due_at(r) < now()
                                  order by r.due_date limit 5) t)
        ) x
          from private.app_users u
         where u.active
           and private.can_see_report(me, u.id, u.department_id)
      ) s
  ), '[]'::jsonb);
end $function$;

revoke all on function public.report_checklist(text, bigint, jsonb) from public;
revoke all on function public.report_snooze(text, bigint, date) from public;
revoke all on function public.report_reorder(text, bigint[]) from public;
revoke all on function public.report_week_summary(text, date) from public;
grant execute on function public.report_checklist(text, bigint, jsonb) to anon, authenticated;
grant execute on function public.report_snooze(text, bigint, date) to anon, authenticated;
grant execute on function public.report_reorder(text, bigint[]) to anon, authenticated;
grant execute on function public.report_week_summary(text, date) to anon, authenticated;
revoke all on function private.clean_checklist(jsonb) from public;
