-- Daily reports fixes (December 2026):
--  * Every task is reviewed: by its reviewer, else by management (anyone
--    who sees every report). Marking your own task done sends it.
--  * Anyone can give a task to someone.
--  * Helpers: people invited to help on a task. They see it on their
--    week, tick its steps, comment and hear about it.
--  * Changing the due date or snoozing is noted in the conversation.
--  * Room for several students on a task.

-- Small edits to long functions: each one must still match, or nothing is
-- changed.
create or replace function private.patch_function(
  p_function regprocedure, p_edits text[][])
returns void language plpgsql set search_path to '' as $$
declare
  src text := pg_get_functiondef(p_function);
  i int;
begin
  for i in 1 .. array_length(p_edits, 1) loop
    if position(p_edits[i][1] in src) = 0 then
      raise exception 'patch % of % no longer matches', i, p_function;
    end if;
    src := replace(src, p_edits[i][1], p_edits[i][2]);
  end loop;
  execute src;
end $$;
revoke all on function private.patch_function(regprocedure, text[][]) from public, anon, authenticated;

-- Events noted in a task's conversation.
alter table public.report_comments drop constraint report_comments_kind_check;
alter table public.report_comments add constraint report_comments_kind_check
  check (kind in ('comment', 'submitted', 'approved', 'returned',
                  'due_changed', 'snoozed', 'helpers_added', 'helpers_removed'));

-- ---------------------------------------------------------------- helpers ---

create table if not exists public.activity_collaborators (
  report_id bigint not null references public.activity_reports (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  added_by bigint references private.app_users (id) on delete set null,
  added_at timestamptz not null default now(),
  primary key (report_id, user_id)
);
create index if not exists activity_collaborators_user_idx
  on public.activity_collaborators (user_id);
alter table public.activity_collaborators enable row level security;
revoke all on public.activity_collaborators from anon, authenticated;

create or replace function private.is_helper(p_user bigint, p_report bigint)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.activity_collaborators
                  where report_id = p_report and user_id = p_user);
$$;
revoke all on function private.is_helper(bigint, bigint) from public, anon, authenticated;

create or replace function private.can_see_task(p_user bigint, r public.activity_reports)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(r.user_id = p_user or r.assigned_by is not distinct from p_user
      or r.reviewer_id is not distinct from p_user
      or private.is_helper(p_user, r.id)
      or private.can_see_report(p_user, r.user_id, r.department_id), false);
$$;

-- 'helper': asked to help (sees it, ticks steps, comments).
create or replace function private.task_role(p_user bigint, r public.activity_reports)
returns text language sql stable security definer set search_path to '' as $$
  select case
    when r.user_id = p_user and (r.assigned_by is null or r.assigned_by = p_user) then 'own'
    when r.assigned_by = p_user then 'assigner'
    when r.user_id = p_user then 'doer'
    when r.reviewer_id = p_user then 'reviewer'
    when private.is_helper(p_user, r.id) then 'helper'
    else 'viewer' end;
$$;

create or replace function private.report_json(r public.activity_reports)
returns jsonb language sql stable security definer set search_path to '' as $$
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
                         order by c.id desc limit 1),
    'collaborators', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name)
                       order by lower(u.full_name))
        from public.activity_collaborators k
        join private.app_users u on u.id = k.user_id
       where k.report_id = r.id), '[]'::jsonb));
$$;

-- Who helps on a task: the whole list. Whoever owns, gave or does the task
-- sets it; a helper can only leave.
create or replace function public.report_collaborators_set(
  p_token text, p_report bigint, p_users bigint[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_role text;
  v_new bigint[];
  v_names text;
  m record;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  v_role := private.task_role(me, r);
  select coalesce(array_agg(distinct u.id), '{}') into v_new
    from unnest(coalesce(p_users, '{}')) as x(id)
    join private.app_users u on u.id = x.id and u.active
   where u.id <> r.user_id;
  if cardinality(v_new) > 10 then
    raise exception 'too_many' using errcode = '22023';
  end if;
  if v_role = 'helper' then
    -- Only leaving: the same list without themselves.
    if exists (select unnest(v_new) except
               select user_id from public.activity_collaborators where report_id = r.id)
       or exists (select user_id from public.activity_collaborators
                   where report_id = r.id and user_id <> me
                  except select unnest(v_new))
       or me = any(v_new) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
  elsif v_role not in ('own', 'assigner', 'doer') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  -- Added: told, and noted in the conversation.
  for m in
    select u.id, u.full_name from private.app_users u
     where u.id = any(v_new)
       and not exists (select 1 from public.activity_collaborators k
                        where k.report_id = r.id and k.user_id = u.id)
  loop
    insert into public.activity_collaborators (report_id, user_id, added_by)
      values (r.id, m.id, me);
    if m.id <> me then
      perform private.notify(m.id, 'assigned', r.id, me, 'Helping: ' || r.description);
    end if;
  end loop;
  select string_agg(u.full_name, ', ' order by u.full_name) into v_names
    from public.activity_collaborators k join private.app_users u on u.id = k.user_id
   where k.report_id = r.id and k.added_by = me and k.added_at >= now()
     and k.user_id = any(v_new);
  if v_names is not null then
    insert into public.report_comments (report_id, user_id, kind, body)
      values (r.id, me, 'helpers_added', v_names);
  end if;

  select string_agg(u.full_name, ', ' order by u.full_name) into v_names
    from public.activity_collaborators k join private.app_users u on u.id = k.user_id
   where k.report_id = r.id and not (k.user_id = any(v_new));
  if v_names is not null then
    delete from public.activity_collaborators
     where report_id = r.id and not (user_id = any(v_new));
    insert into public.report_comments (report_id, user_id, kind, body)
      values (r.id, me, 'helpers_removed', v_names);
  end if;
  update public.activity_reports set updated_at = now() where id = r.id
    returning * into r;
  return private.report_json(r);
end $$;
revoke all on function public.report_collaborators_set(text, bigint, bigint[]) from public;
grant execute on function public.report_collaborators_set(text, bigint, bigint[]) to anon, authenticated;

-- Helpers tick steps (and add them) as the person doing it does.
select private.patch_function('public.report_checklist(text,bigint,jsonb)', array[
  array[$o$if v_role not in ('own', 'assigner', 'doer') then$o$,
        $n$if v_role not in ('own', 'assigner', 'doer', 'helper') then$n$],
  array[$o$perform private.check_steps(v_role, r.checklist, v_new);$o$,
        $n$perform private.check_steps(case when v_role = 'helper' then 'doer' else v_role end,
    r.checklist, v_new);$n$]
]);

-- Comments reach the helpers too.
select private.patch_function('public.report_comment_add(text,bigint,text)', array[
  array[$o$  for m in
    select distinct au.id$o$,
        $n$  for m in
    select k.user_id as id from public.activity_collaborators k
     where k.report_id = r.id and k.user_id <> me
       and k.user_id is distinct from r.user_id
       and k.user_id is distinct from r.assigned_by
       and k.user_id is distinct from r.reviewed_by
  loop
    perform private.notify(m.id, 'comment', r.id, me, v_body);
  end loop;
  for m in
    select distinct au.id$n$],
  array[$o$       and au.id is distinct from r.reviewed_by
  loop$o$,
        $n$       and au.id is distinct from r.reviewed_by
       and not private.is_helper(au.id, r.id)
  loop$n$]
]);

-- My week shows what I help on too (with 'helping').
select private.patch_function('public.report_list(text,jsonb)', array[
  array[$o$  v_search text := $o$,
        $n$  v_helping boolean := coalesce((f->>'helping')::boolean, false);
  v_search text := $n$],
  array[$o$and (v_user is null or r.user_id = v_user)$o$,
        $n$and (v_user is null or r.user_id = v_user
             or (v_helping and private.is_helper(v_user, r.id)))$n$]
]);

select private.patch_function('public.report_start(text)', array[
  array[$o$'user_id', me, 'open_only', true)),$o$,
        $n$'user_id', me, 'open_only', true, 'helping', true)),$n$]
]);

-- ------------------------------------------------------ always reviewed ---

-- Anyone may give a task to someone.
create or replace function private.can_assign(p_user bigint)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from private.app_users where id = p_user and active);
$$;

-- Who hears that a task waits for review: its reviewer, else management.
create or replace function private.notify_review(r public.activity_reports, p_by bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare
  m record;
begin
  if r.reviewer_id is not null and exists (
       select 1 from private.app_users where id = r.reviewer_id and active) then
    perform private.notify(r.reviewer_id, 'submitted', r.id, p_by, r.description);
    return;
  end if;
  for m in
    select u.id from private.app_users u
     where u.active and u.id <> r.user_id and private.report_scope(u.id) = 'all'
  loop
    perform private.notify(m.id, 'submitted', r.id, p_by, r.description);
  end loop;
end $$;
revoke all on function private.notify_review(public.activity_reports, bigint) from public, anon, authenticated;

-- "Thu 10 Dec, 3:00 pm", or "no due date".
create or replace function private.due_text(p_date date, p_time time)
returns text language sql immutable set search_path to '' as $$
  select case when p_date is null then 'no due date'
    else to_char(p_date, 'Dy FMDD Mon')
         || coalesce(', ' || lower(to_char(p_time, 'FMHH12:MI am')), '') end;
$$;

select private.patch_function('public.report_save(text,jsonb)', array[
  -- Done means sent for review (an older app's "Mark done" sends it).
  array[$o$  if v_status = 'done' and not v_submit and v_reviewer is not null
     and (rid is null or before.status <> 'done') then
    raise exception 'needs_review' using errcode = '42501';
  end if;
  if v_submit and v_reviewer is null then v_submit := false; end if;$o$,
        $n$  if v_status = 'done' and not v_submit
     and (rid is null or before.status <> 'done') then
    if v_owner = me then
      v_submit := true;
    else
      raise exception 'needs_review' using errcode = '42501';
    end if;
  end if;$n$],
  -- Several students and applications.
  array[$o$left(trim(coalesce(p_report->>'reference', '')), 200)$o$,
        $n$left(trim(coalesce(p_report->>'reference', '')), 1000)$n$],
  array[$o$perform private.notify(saved.reviewer_id, 'submitted', saved.id, me, saved.description);$o$,
        $n$perform private.notify_review(saved, me);$n$],
  -- A new due date, in the conversation.
  array[$o$              to_jsonb(before), to_jsonb(saved));$o$,
        $n$              to_jsonb(before), to_jsonb(saved));
    if saved.due_date is distinct from before.due_date
       or saved.due_time is distinct from before.due_time then
      insert into public.report_comments (report_id, user_id, kind, body)
        values (rid, me, 'due_changed', private.due_text(saved.due_date, saved.due_time));
    end if;$n$],
  -- Helpers chosen with a new task.
  array[$o$      values (saved.id, me, 'created', to_jsonb(saved));
    if v_assigned is not null then$o$,
        $n$      values (saved.id, me, 'created', to_jsonb(saved));
    if jsonb_typeof(p_report->'collaborators') = 'array' then
      insert into public.activity_collaborators (report_id, user_id, added_by)
        select saved.id, u.id, me from private.app_users u
         where u.active and u.id <> saved.user_id
           and u.id in (select (x #>> '{}')::bigint
                          from jsonb_array_elements(p_report->'collaborators') x
                         where jsonb_typeof(x) = 'number' limit 10)
        on conflict do nothing;
      perform private.notify(k.user_id, 'assigned', saved.id, me, 'Helping: ' || saved.description)
         from public.activity_collaborators k
        where k.report_id = saved.id and k.user_id <> me;
    end if;
    if v_assigned is not null then$n$]
]);

-- Snoozing, in the conversation.
select private.patch_function('public.report_snooze(text,bigint,date)', array[
  array[$o$  return private.report_json(r);$o$,
        $n$  if p_until is not null then
    insert into public.report_comments (report_id, user_id, kind, body)
      values (r.id, me, 'snoozed', to_char(p_until, 'Dy FMDD Mon'));
  end if;
  return private.report_json(r);$n$]
]);

-- Who can be given work: everyone active (the picker), not only those a
-- manager sees.
select private.patch_function('public.reports_meta(text)', array[
  array[$o$      where scope <> 'own' or u.id = me), '[]'::jsonb),$o$,
        $n$      where scope <> 'own' or u.id = me or u.active), '[]'::jsonb),$n$]
]);
