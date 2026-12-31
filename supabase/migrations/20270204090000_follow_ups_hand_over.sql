-- 3.48: when to call a client again, tasks that start after another one,
-- handing over the work of someone who leaves, and items that come back
-- every month on the day they began on (the 31st stays the 31st after
-- February).

-- ---- 1. When to call a client again ----------------------------------------

-- One day for each person and client: whoever put it there sees it on Home
-- that day.
create table if not exists private.client_follow_ups (
  id bigint generated always as identity primary key,
  -- The client's Student tracker record (follows it when a table moves:
  -- private.grid_rename_rec).
  rec_id text not null,
  user_id bigint not null references private.app_users (id) on delete cascade,
  day date not null,
  note text not null default '' check (length(note) <= 200),
  updated_at timestamptz not null default now(),
  unique (rec_id, user_id)
);
create index if not exists client_follow_ups_user on private.client_follow_ups (user_id, day);
alter table private.client_follow_ups enable row level security;
revoke all on private.client_follow_ups from public, anon, authenticated;

create or replace function private.client_follow_ups_json(p_rec text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('rec', f.rec_id, 'user_id', f.user_id, 'user_name', u.full_name,
      'day', f.day, 'note', f.note) order by f.day, f.id), '[]'::jsonb)
    from private.client_follow_ups f
    join private.app_users u on u.id = f.user_id and u.active
   where f.rec_id = p_rec;
$$;

-- A client's, for those who may see the client.
create or replace function public.client_follow_ups(p_token text, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.student_documents_caller(p_token, p_rec);
  return private.client_follow_ups_json(p_rec);
end $$;

-- One's own day for a client (null: done, or not after all).
create or replace function public.client_follow_up_set(p_token text, p_rec text, p_day date, p_note text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.student_documents_caller(p_token, p_rec);
  v_note text := btrim(regexp_replace(coalesce(p_note, ''), '\s+', ' ', 'g'));
begin
  if p_day is null then
    delete from private.client_follow_ups where rec_id = p_rec and user_id = me;
    return private.client_follow_ups_json(p_rec);
  end if;
  if p_day not between private.today() and private.today() + 730 then
    raise exception 'bad_date' using errcode = '22023';
  end if;
  if length(v_note) > 200 then
    raise exception 'note_too_long' using errcode = '22023';
  end if;
  insert into private.client_follow_ups (rec_id, user_id, day, note) values (p_rec, me, p_day, v_note)
    on conflict (rec_id, user_id) do update set day = excluded.day, note = excluded.note, updated_at = now();
  return private.client_follow_ups_json(p_rec);
end $$;

-- One's own for every client one may still see, the first day first.
create or replace function public.my_follow_ups(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  -- (Also the page check.)
  select * into a from private.student_access(p_token);
  if a.uid is null then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('rec', f.rec_id, 'user_id', f.user_id, 'day', f.day, 'note', f.note)
             order by f.day, f.id)
      from private.client_follow_ups f
      join private.students s on s.rec_id = f.rec_id
     where f.user_id = a.uid and private.may_see_student(a.uid, f.rec_id)), '[]'::jsonb);
end $$;

-- ---- 2. Tasks that start after another one ---------------------------------

alter table public.activity_reports
  add column if not exists after_id bigint references public.activity_reports (id) on delete set null,
  -- Every month: the day it keeps to, though its month may be shorter.
  add column if not exists repeat_day smallint;
create index if not exists activity_reports_after on public.activity_reports (after_id) where after_id is not null;

-- Done, and approved when it's looked over.
create or replace function private.task_finished(r public.activity_reports)
returns boolean language sql immutable set search_path = '' as $$
  select r.status = 'done' and r.review in ('approved', 'none');
$$;

-- It waits for one that isn't finished.
create or replace function private.task_waits(r public.activity_reports)
returns boolean language sql stable security definer set search_path = '' as $$
  select r.after_id is not null and exists (
    select 1 from public.activity_reports a where a.id = r.after_id and not private.task_finished(a));
$$;

-- Task [p_report] starts after [p_after] (null: no longer). By whoever may
-- change the task; everyone on it then reads the other one's title.
create or replace function public.report_start_after(p_token text, p_report bigint, p_after bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  a public.activity_reports;
  saved public.activity_reports;
  v_next bigint := p_after;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if private.task_role(me, r) not in ('own', 'assigner') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if r.review in ('submitted', 'approved') or r.status = 'done' then
    raise exception 'already_submitted' using errcode = '42501';
  end if;
  if p_after is not distinct from r.after_id then return private.report_json(r); end if;
  if p_after is not null then
    select * into a from public.activity_reports where id = p_after;
    if a.id is null or not private.can_see_task(me, a) then
      raise exception 'unknown_report' using errcode = '22023';
    end if;
    if private.task_finished(a) then
      raise exception 'after_finished' using errcode = '22023';
    end if;
    -- Never in a ring, waiting for itself.
    for i in 1 .. 100 loop
      if v_next = p_report then
        raise exception 'after_ring' using errcode = '22023';
      end if;
      select after_id into v_next from public.activity_reports where id = v_next;
      exit when v_next is null;
    end loop;
  end if;
  update public.activity_reports set after_id = p_after, updated_at = now() where id = p_report returning * into saved;
  insert into public.activity_changes (report_id, changed_by, action, before, after)
    values (p_report, me, 'edited', to_jsonb(r), to_jsonb(saved));
  return private.report_json(saved);
end $$;

-- The one it waited for is finished: whoever does it is told.
create or replace function private.task_start_next()
returns trigger language plpgsql security definer set search_path = '' as $$
declare b public.activity_reports;
begin
  for b in select * from public.activity_reports
            where after_id = new.id and status <> 'done' and review not in ('submitted', 'approved') loop
    perform private.notify_open(b.user_id, 'assigned', null, 'You can start: ' || left(b.description, 120),
      '“' || left(new.description, 200) || '” is finished', 'sahub://task/' || b.id,
      'start:' || b.id || ':' || new.id);
  end loop;
  return null;
end $$;
drop trigger if exists task_start_next on public.activity_reports;
create trigger task_start_next after update on public.activity_reports
  for each row when (private.task_finished(new) and not private.task_finished(old))
  execute function private.task_start_next();

do $do$
begin
  if position('task_waits' in pg_get_functiondef('private.report_json(public.activity_reports)'::regprocedure)) = 0 then
    perform private.patch_function('private.report_json(public.activity_reports)'::regprocedure, array[array[
      $a$'last_review_note', (select$a$,
      $a$'after', (select jsonb_build_object('id', w.id, 'title', left(w.description, 200),
                   'waits', private.task_waits(r)) from public.activity_reports w where w.id = r.after_id),
    'last_review_note', (select$a$]]);
  end if;
  -- Not late while it can't start.
  if position('task_waits' in pg_get_functiondef('private.due_alerts()'::regprocedure)) = 0 then
    perform private.patch_function('private.due_alerts()'::regprocedure, array[array[
      $a$and a.status <> 'waiting'$a$, $a$and a.status <> 'waiting' and not private.task_waits(a)$a$]]);
  end if;
  if position('task_waits' in pg_get_functiondef('private.digest_line(bigint)'::regprocedure)) = 0 then
    perform private.patch_function('private.digest_line(bigint)'::regprocedure, array[array[
      $a$and not (a.status = 'done' and a.review = 'none')$a$,
      $a$and not (a.status = 'done' and a.review = 'none') and not private.task_waits(a)$a$]]);
  end if;
end $do$;

-- ---- 3. Every month, on the same day ----------------------------------------

-- The day of the month it keeps to: [p_day] while [p_from] is only there
-- because its month is shorter.
create or replace function private.repeat_day(p_from date, p_day int)
returns int language sql immutable set search_path = '' as $$
  select case when p_day > extract(day from p_from)
                   and extract(month from p_from + 1) <> extract(month from p_from)
              then p_day else extract(day from p_from)::int end;
$$;

create or replace function private.next_repeat(p_from date, p_repeat text, p_day int)
returns date language plpgsql stable set search_path = '' as $$
declare
  v_from date := coalesce(p_from, private.today());
  v_month date;
  v_day int := private.repeat_day(coalesce(p_from, private.today()), p_day);
  d date;
  n int := 0;
begin
  if p_repeat = 'weekly' then
    return v_from + 7 * greatest(1, (private.today() - v_from) / 7 + 1);
  end if;
  loop
    n := n + 1;
    v_month := (date_trunc('month', v_from) + make_interval(months => n))::date;
    d := v_month + least(v_day, extract(day from v_month + interval '1 month' - interval '1 day')::int) - 1;
    exit when d > private.today() or n > 600;
  end loop;
  return d;
end $$;

do $do$
begin
  if position('repeat_day' in pg_get_functiondef('public.report_save(text,jsonb)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_save(text,jsonb)'::regprocedure, array[
      array[$a$        countries, more_reviewers, visa)
      values (saved.user_id$a$, $a$        countries, more_reviewers, visa, repeat_day)
      values (saved.user_id$a$],
      array[$a$private.next_repeat(saved.due_date, saved.repeat)$a$,
            $a$private.next_repeat(saved.due_date, saved.repeat, saved.repeat_day)$a$],
      array[$a$        saved.visa - 'checked_at' - 'check_error')$a$,
            $a$        saved.visa - 'checked_at' - 'check_error',
        case when saved.repeat = 'monthly'
             then private.repeat_day(coalesce(saved.due_date, private.today()), saved.repeat_day) end)$a$]]);
  end if;
  -- The same for a to-do: the day is kept with it.
  if position('month_day' in pg_get_functiondef('private.todo_extra(jsonb)'::regprocedure)) = 0 then
    perform private.patch_function('private.todo_extra(jsonb)'::regprocedure, array[array[
      $a$array['pos', 'spawned']$a$, $a$array['pos', 'spawned', 'month_day']$a$]]);
  end if;
end $do$;
drop function if exists private.next_repeat(date, text);

-- ---- 4. Handing over someone's work -----------------------------------------

-- What [p_from] leaves behind (admins), and what [p_to] can take: a client
-- is handed over by its contact person, so [p_to] needs a contact name.
create or replace function public.hand_over(p_token text, p_from bigint, p_to bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if not private.staff_is_admin(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'tasks', (select count(*) from public.activity_reports r where r.user_id = p_from
                and r.status <> 'done' and r.review not in ('submitted', 'approved')),
    'checks', (select count(*) from public.activity_reports r where r.user_id <> p_from
                and not private.task_finished(r)
                and (r.assigned_by = p_from or r.reviewer_id = p_from or p_from = any (r.more_reviewers))),
    'groups', (select count(*) from private.inbox_members m join private.inbox_chats c on c.id = m.chat_id
                where m.user_id = p_from and m.manager and c.name is not null and not c.office),
    'follow_ups', (select count(*) from private.client_follow_ups f where f.user_id = p_from),
    'clients', coalesce((select jsonb_agg(jsonb_build_object('rec', s.rec_id, 'name', s.name, 'visa', s.visa) order by lower(s.name), s.rec_id)
                from private.students s, private.app_users f
                where f.id = p_from and (private.student_contact_user(s.contact) = p_from
                  -- (An account switched off already is no longer matched by its name.)
                  or (not f.active and lower(s.contact) = lower(split_part(btrim(f.full_name), ' ', 1))
                      and private.student_contact_user(s.contact) is null))), '[]'::jsonb),
    -- ("Tori", and "Visa (Tori)" for those at the visa stage.)
    'contact', (select x.poc from unnest(private.student_choices('POC')) x(poc),
                       private.student_contact_name(x.poc) cn
                 where p_to is not null and not cn.visa and private.student_contact_user(cn.name) = p_to
                 order by x.poc limit 1),
    'visa_contact', (select x.poc from unnest(private.student_choices('POC')) x(poc),
                            private.student_contact_name(x.poc) cn
                      where p_to is not null and cn.visa and private.student_contact_user(cn.name) = p_to
                      order by x.poc limit 1));
end $$;

-- Gives [p_what] of [p_from]'s to [p_to]: 'tasks', 'checks', 'groups',
-- 'follow_ups'. (Clients go one by one, as any change to a client does.)
create or replace function public.hand_over_do(p_token text, p_from bigint, p_to bigint, p_what text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  t private.app_users;
  v_from text;
  r public.activity_reports;
  saved public.activity_reports;
  v_first bigint;
  v_tasks int := 0;
  v_checks int := 0;
  v_groups int := 0;
  v_calls int := 0;
  v_one bigint;
begin
  if not private.staff_is_admin(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into t from private.app_users where id = p_to and active;
  select full_name into v_from from private.app_users where id = p_from;
  if t.id is null or v_from is null or p_to = p_from then
    raise exception 'unknown_user' using errcode = '22023';
  end if;

  if 'tasks' = any (p_what) then
    for r in select * from public.activity_reports where user_id = p_from
               and status <> 'done' and review not in ('submitted', 'approved') order by due_date nulls last, id for update loop
      delete from public.activity_collaborators where report_id = r.id and user_id = p_to;
      update public.activity_reports set
          user_id = p_to, department_id = t.department_id,
          opened_at = case when p_to = me then now() end,
          -- One's own stays one's own; else whoever gave it still does.
          assigned_by = case when r.assigned_by = p_to then null
                             when r.assigned_by = p_from then null else r.assigned_by end,
          reviewer_id = case when r.reviewer_id = p_to
                             then private.default_reviewer(p_to, nullif(nullif(r.assigned_by, p_to), p_from))
                             else r.reviewer_id end,
          more_reviewers = array_remove(r.more_reviewers, p_to),
          board_rank = null, snoozed_until = null, updated_at = now()
        where id = r.id returning * into saved;
      insert into public.activity_changes (report_id, changed_by, action, before, after)
        values (r.id, me, 'edited', to_jsonb(r), to_jsonb(saved));
      v_tasks := v_tasks + 1;
      v_first := coalesce(v_first, r.id);
    end loop;
  end if;

  if 'checks' = any (p_what) then
    for r in select * from public.activity_reports x where x.user_id <> p_from and not private.task_finished(x)
               and (x.assigned_by = p_from or x.reviewer_id = p_from or p_from = any (x.more_reviewers))
             order by x.id for update loop
      update public.activity_reports set
          assigned_by = case when r.assigned_by is distinct from p_from then r.assigned_by
                             when r.user_id <> p_to then p_to end,
          -- Nobody looks over their own.
          reviewer_id = case when r.reviewer_id is distinct from p_from then r.reviewer_id
                             when r.user_id <> p_to then p_to
                             else private.default_reviewer(p_to, null) end,
          more_reviewers = coalesce((
            select array_agg(z.id order by z.n) from (
              select distinct on (y.id) y.id, y.n from (
                select case when k.id = p_from then p_to else k.id end as id, k.n
                  from unnest(r.more_reviewers) with ordinality k(id, n)) y
               where y.id <> r.user_id
                 and y.id is distinct from (case when r.reviewer_id = p_from then p_to else r.reviewer_id end)
               order by y.id, y.n) z), '{}'),
          updated_at = now()
        where id = r.id returning * into saved;
      insert into public.activity_changes (report_id, changed_by, action, before, after)
        values (r.id, me, 'edited', to_jsonb(r), to_jsonb(saved));
      v_checks := v_checks + 1;
      v_first := coalesce(v_first, r.id);
    end loop;
  end if;

  if 'groups' = any (p_what) then
    for v_one in select m.chat_id from private.inbox_members m join private.inbox_chats c on c.id = m.chat_id
                  where m.user_id = p_from and m.manager and c.name is not null and not c.office
                  order by m.chat_id loop
      if not exists (select 1 from private.inbox_members where chat_id = v_one and user_id = p_to) then
        perform private.inbox_add(v_one, me, array[p_to]);
      end if;
      update private.inbox_members set manager = true where chat_id = v_one and user_id = p_to and not manager;
      if found then perform private.inbox_event(v_one, me, 'group_manager', t.full_name); end if;
      update private.inbox_members set manager = false where chat_id = v_one and user_id = p_from;
      v_groups := v_groups + 1;
    end loop;
    if v_groups > 0 then perform private.inbox_ring(); end if;
  end if;

  if 'follow_ups' = any (p_what) then
    -- (Where both have a day for a client, the first one counts.)
    insert into private.client_follow_ups (rec_id, user_id, day, note)
      select f.rec_id, p_to, f.day, f.note from private.client_follow_ups f
       where f.user_id = p_from and private.may_see_student(p_to, f.rec_id)
      on conflict (rec_id, user_id) do update set day = excluded.day, note = excluded.note, updated_at = now()
        where excluded.day < private.client_follow_ups.day;
    delete from private.client_follow_ups f where f.user_id = p_from and private.may_see_student(p_to, f.rec_id);
    get diagnostics v_calls = row_count;
  end if;

  if v_tasks + v_checks + v_groups + v_calls > 0 then
    perform private.notify_open(p_to, 'assigned', me, v_from || '’s work is yours now',
      concat_ws(', ',
        case when v_tasks > 0 then v_tasks || case when v_tasks = 1 then ' task' else ' tasks' end end,
        case when v_checks > 0 then v_checks || ' to look after' end,
        case when v_groups > 0 then v_groups || case when v_groups = 1 then ' group' else ' groups' end end,
        case when v_calls > 0 then v_calls || case when v_calls = 1 then ' client to call' else ' clients to call' end end),
      case when v_first is null then '' else 'sahub://task/' || v_first end);
  end if;
  return jsonb_build_object('tasks', v_tasks, 'checks', v_checks, 'groups', v_groups, 'follow_ups', v_calls);
end $$;

-- ---- Who may call what -------------------------------------------------------

do $do$
declare f text;
begin
  foreach f in array array['private.client_follow_ups_json(text)', 'private.task_finished(public.activity_reports)',
      'private.task_waits(public.activity_reports)', 'private.task_start_next()', 'private.repeat_day(date,int)',
      'private.next_repeat(date,text,int)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['public.client_follow_ups(text,text)', 'public.client_follow_up_set(text,text,date,text)',
      'public.my_follow_ups(text)', 'public.report_start_after(text,bigint,bigint)',
      'public.hand_over(text,bigint,bigint)', 'public.hand_over_do(text,bigint,bigint,text[])'] loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $do$;
