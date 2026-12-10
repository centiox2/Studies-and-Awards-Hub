-- Tasks and reports, round of fixes:
--  * A task can have more than one reviewer: reviewer_id stays the first
--    (older apps keep working), more_reviewers holds the rest. Each of them
--    can review it, sees it, is told when it's sent and counts it in their
--    digest.
--  * Tagging someone (@username) in a checklist step tells them, unless
--    they're already on the task or tagged in its details.
--  * Taking a task back is only possible in the first two hours after it
--    was sent (and before a reviewer opened it); after that the person
--    can ask the reviewers to send it back (report_ask_take_back).
--  * Searching for a task's link (sahub://task/12) finds the task.
--  * The team board for people who only see their own work: just the
--    tasks they gave someone or review (filter "oversee").
--  * A day only counts as missed when the person had a task due that day
--    and didn't send it; a day with nothing due is "none".

alter table public.activity_reports
  add column if not exists more_reviewers bigint[] not null default '{}';

create or replace function private.is_reviewer(p_user bigint, r public.activity_reports)
returns boolean language sql stable set search_path to '' as $$
  select p_user is not null
     and (r.reviewer_id = p_user or p_user = any(coalesce(r.more_reviewers, '{}')));
$$;
revoke all on function private.is_reviewer(bigint, public.activity_reports)
  from public, anon, authenticated;

-- Reviewers who can still review (active); none left: managers can.
create or replace function private.can_review(p_user bigint, r public.activity_reports)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(r.user_id <> p_user and (
    private.is_reviewer(p_user, r)
    or (private.report_scope(p_user) = 'all'
        and not exists (select 1 from private.app_users au
                         where au.active and private.is_reviewer(au.id, r)))), false);
$$;

create or replace function private.can_see_task(p_user bigint, r public.activity_reports)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(r.user_id = p_user or r.assigned_by is not distinct from p_user
      or private.is_reviewer(p_user, r)
      or private.is_helper(p_user, r.id)
      or private.can_see_report(p_user, r.user_id, r.department_id), false);
$$;

create or replace function private.task_role(p_user bigint, r public.activity_reports)
returns text language sql stable security definer set search_path to '' as $$
  select case
    when r.user_id = p_user and (r.assigned_by is null or r.assigned_by = p_user) then 'own'
    when r.assigned_by = p_user then 'assigner'
    when r.user_id = p_user then 'doer'
    when private.is_reviewer(p_user, r) then 'reviewer'
    when private.is_helper(p_user, r.id) then 'helper'
    else 'viewer' end;
$$;

create or replace function private.notify_review(r public.activity_reports, p_by bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare
  m record;
  v_any boolean := false;
begin
  for m in
    select au.id from private.app_users au
     where au.active and au.id <> r.user_id and private.is_reviewer(au.id, r)
  loop
    v_any := true;
    perform private.notify(m.id, 'submitted', r.id, p_by, r.description);
  end loop;
  if v_any then return; end if;
  for m in
    select u.id from private.app_users u
     where u.active and u.id <> r.user_id and private.report_scope(u.id) = 'all'
  loop
    perform private.notify(m.id, 'submitted', r.id, p_by, r.description);
  end loop;
end $$;

select private.patch_function('private.digest_line(bigint)', array[
  array[$o$where a.reviewer_id = p_user and a.review = 'submitted'$o$,
        $n$where private.is_reviewer(p_user, a) and a.review = 'submitted'$n$]
]);

-- Every reviewer, first one first, with their names.
select private.patch_function('private.report_json(public.activity_reports)', array[
  array[$o$'reviewer_name', (select full_name from private.app_users where id = r.reviewer_id),$o$,
        $n$'reviewer_name', (select full_name from private.app_users where id = r.reviewer_id),
    'reviewers', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name) order by k.o)
        from unnest(array[r.reviewer_id] || coalesce(r.more_reviewers, '{}'))
             with ordinality k(id, o)
        join private.app_users u on u.id = k.id
       where k.id is not null), '[]'::jsonb),$n$]
]);

-- Tags in checklist steps: new ones tell the person, unless they're on the
-- task already or tagged in its details.
create or replace function private.notify_step_mentions(
  p_old jsonb, r public.activity_reports, p_by bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare
  m record;
begin
  for m in
    select au.id, min(i->>'text') as step
      from jsonb_array_elements(coalesce(r.checklist, '[]')) i
      cross join lateral regexp_matches(i->>'text',
        '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where au.id <> p_by
       and au.id <> r.user_id
       and au.id is distinct from r.assigned_by
       and not private.is_reviewer(au.id, r)
       and not private.is_helper(au.id, r.id)
       -- The username as plain text in the pattern ("." isn't any letter).
       and not coalesce(r.details ~* ('@' || regexp_replace(au.username, '([.\-])', '\\\1', 'g')
                                      || '([^A-Za-z0-9._-]|$)'), false)
       and not exists (
         select 1 from jsonb_array_elements(coalesce(p_old, '[]')) o
          where o->>'text' ~* ('@' || regexp_replace(au.username, '([.\-])', '\\\1', 'g')
                               || '([^A-Za-z0-9._-]|$)'))
     group by au.id
  loop
    if private.can_see_task(m.id, r) then
      perform private.notify(m.id, 'mention', r.id, p_by, 'Checklist: ' || left(m.step, 280));
    end if;
  end loop;
end $$;
revoke all on function private.notify_step_mentions(jsonb, public.activity_reports, bigint)
  from public, anon, authenticated;

select private.patch_function('public.report_checklist(text,bigint,jsonb)', array[
  array[$o$    values (p_report, me, 'edited', to_jsonb(r), to_jsonb(saved));
  return private.report_json(saved);$o$,
        $n$    values (p_report, me, 'edited', to_jsonb(r), to_jsonb(saved));
  perform private.notify_step_mentions(r.checklist, saved, me);
  return private.report_json(saved);$n$]
]);

select private.patch_function('public.report_save(text,jsonb)', array[
  array[$o$  v_reviewer bigint := nullif(p_report->>'reviewer_id', '')::bigint;
$o$,
        $n$  v_reviewer bigint := nullif(p_report->>'reviewer_id', '')::bigint;
  -- All the reviewers in order (newer apps): the first is reviewer_id.
  v_has_reviewers boolean := jsonb_typeof(p_report->'reviewer_ids') = 'array';
  v_more bigint[];
$n$],
  array[$o$  if v_submit then v_status := 'done'; end if;$o$,
        $n$  if v_submit then v_status := 'done'; end if;
  if v_has_reviewers then
    v_has_reviewer := true;
    select array_agg(z.x order by z.o) into v_more
      from (select distinct on (q.x) q.x, q.o
              from (select (e #>> '{}')::bigint as x, o
                      from jsonb_array_elements(p_report->'reviewer_ids')
                           with ordinality j(e, o)
                     where jsonb_typeof(e) = 'number') q
             order by q.x, q.o) z;
    v_reviewer := v_more[1];
    v_more := coalesce(v_more[2:6], '{}');
  end if;$n$],
  array[$o$    if not v_has_reviewer then v_reviewer := before.reviewer_id; end if;$o$,
        $n$    if not v_has_reviewer then v_reviewer := before.reviewer_id; end if;
    if not v_has_reviewers then v_more := before.more_reviewers; end if;$n$],
  array[$o$            or v_reviewer is distinct from before.reviewer_id
$o$,
        $n$            or v_reviewer is distinct from before.reviewer_id
            or coalesce(v_more, '{}') is distinct from before.more_reviewers
$n$],
  array[$o$  v_reviewer := private.check_reviewer(v_reviewer, v_owner);$o$,
        $n$  v_reviewer := private.check_reviewer(v_reviewer, v_owner);
  v_more := case when v_reviewer is null then '{}'::bigint[] else array(
    select k.m from unnest(coalesce(v_more, '{}')) with ordinality k(m, o)
      join private.app_users au on au.id = k.m and au.active
     where k.m <> v_owner and k.m <> v_reviewer
     order by k.o) end;$n$],
  array[$o$        due_time, opened_at, checklist, reviewer_id, countries)$o$,
        $n$        due_time, opened_at, checklist, reviewer_id, countries, more_reviewers)$n$],
  array[$o$        private.clean_countries(p_report->'countries'))
      returning * into saved;$o$,
        $n$        private.clean_countries(p_report->'countries'), v_more)
      returning * into saved;$n$],
  array[$o$        reviewer_id = v_reviewer,$o$,
        $n$        reviewer_id = v_reviewer,
        more_reviewers = v_more,$n$],
  array[$o$        assigned_by, review, repeat, due_time, opened_at, checklist, reviewer_id,
        countries)$o$,
        $n$        assigned_by, review, repeat, due_time, opened_at, checklist, reviewer_id,
        countries, more_reviewers)$n$],
  array[$o$        saved.reviewer_id, saved.countries)$o$,
        $n$        saved.reviewer_id, saved.countries, saved.more_reviewers)$n$],
  array[$o$  end loop;
  return private.report_json(saved);$o$,
        $n$  end loop;
  perform private.notify_step_mentions(
    case when rid is null then '[]'::jsonb else before.checklist end, saved, me);
  return private.report_json(saved);$n$]
]);

-- Two hours to take a task back; after that the reviewers send it back.
select private.patch_function('public.report_withdraw(text,bigint)', array[
  array[$o$  if r.review_seen_at is not null then$o$,
        $n$  if r.submitted_at < now() - interval '2 hours' then
    raise exception 'take_back_expired' using errcode = '42501';
  end if;
  if r.review_seen_at is not null then$n$]
]);

create or replace function public.report_ask_take_back(
  p_token text, p_report bigint, p_note text default '')
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_body text;
  m record;
  v_any boolean := false;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if r.user_id is distinct from me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if r.review <> 'submitted' then
    raise exception 'not_submitted' using errcode = '22023';
  end if;
  v_body := left('Asked to take this back'
    || coalesce(nullif(': ' || trim(coalesce(p_note, '')), ': '), '.'), 1000);
  insert into public.report_comments (report_id, user_id, body) values (p_report, me, v_body);
  for m in
    select au.id from private.app_users au
     where au.active and au.id <> me and private.is_reviewer(au.id, r)
  loop
    v_any := true;
    perform private.notify(m.id, 'comment', r.id, me, v_body);
  end loop;
  -- No reviewer: management (as when it was sent), and whoever gave it.
  if not v_any then
    for m in
      select u.id from private.app_users u
       where u.active and u.id <> me and private.report_scope(u.id) = 'all'
    loop
      perform private.notify(m.id, 'comment', r.id, me, v_body);
    end loop;
    if r.assigned_by is not null and r.assigned_by <> me
       and private.report_scope(r.assigned_by) is distinct from 'all' then
      perform private.notify(r.assigned_by, 'comment', r.id, me, v_body);
    end if;
  end if;
  return public.report_comments(p_token, p_report);
end $$;
revoke all on function public.report_ask_take_back(text, bigint, text) from public;
grant execute on function public.report_ask_take_back(text, bigint, text) to anon, authenticated;

select private.patch_function('public.report_list(text,jsonb)', array[
  array[$o$  v_id bigint := case when v_search ~ '^#?[0-9]{1,12}$'
    then ltrim(v_search, '#')::bigint end;$o$,
        $n$  v_id bigint := case
    when v_search ~ '^#?[0-9]{1,12}$' then ltrim(v_search, '#')::bigint
    when v_search ~* '^(sahub://)?task/[0-9]{1,12}/?$'
      then substring(v_search from '([0-9]{1,12})/?$')::bigint end;
  v_oversee boolean := coalesce((f->>'oversee')::boolean, false);$n$],
  array[$o$        and (not v_reviewed_by_me or r.reviewed_by = me)$o$,
        $n$        and (not v_reviewed_by_me or r.reviewed_by = me)
        and (not v_oversee or (r.user_id <> me
             and (r.assigned_by is not distinct from me or private.is_reviewer(me, r))))$n$]
]);

create or replace function public.report_days(
  p_token text, p_from date, p_to date, p_department bigint default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
                  -- Nothing was due that day: nothing to miss.
                  when due.open is null then 'none'
                  when due.open and d.day = v_today then 'not_yet'
                  when due.open then 'missed'
                  -- Due that day and sent on a later day.
                  when due.later then 'late'
                  else 'none' end,
                'at', s.at) order by d.day), '[]'::jsonb)
            from (select g::date as day from generate_series(p_from, v_to, '1 day') g
                   where extract(isodow from g) < 6) d
            left join lateral (
              select min(coalesce(r.submitted_at, r.reviewed_at, r.updated_at)) at
                from public.activity_reports r
               where r.user_id = x.id and r.report_date = d.day) s on true
            left join lateral (
              -- Tasks due that day: open is null when there were none,
              -- true while any is unsent; later when one was sent after.
              select bool_or(r.report_date is null) as open,
                     bool_or(r.report_date > d.day) as later
                from public.activity_reports r
               where r.user_id = x.id and r.due_date = d.day) due on true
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
end $$;
