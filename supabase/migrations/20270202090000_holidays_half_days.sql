-- Public holidays and half days.
--
-- * private.holidays: the days the office is closed. Kenya's own are put in
--   for ten years; those the government announces during a year (such as Idd)
--   are added by an admin, who can also rename or take off any.
-- * They are not working days: leave over one doesn't count it, nobody is
--   shown as having missed a report on one, and the morning summary rests.
-- * Leave can be for a morning or an afternoon ('half'), which takes half a
--   day. Someone away for half a day still gets their reminders.
-- * App versions from before this keep working: they read whole numbers, and
--   ask for leave without saying which half.

create table if not exists private.holidays (
  day date primary key,
  name text not null check (length(name) between 1 and 80)
);
alter table private.holidays enable row level security;
revoke all on private.holidays from public, anon, authenticated;

-- Easter Sunday of a year (the Gregorian count).
create or replace function private.easter(p_year int)
returns date language plpgsql immutable set search_path = '' as $$
declare
  a int := p_year % 19; b int := p_year / 100; c int := p_year % 100;
  h int := (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30;
  l int := (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7;
  m int := (a + 11 * h + 22 * l) / 451;
  n int := h + l - 7 * m + 114;
begin
  return make_date(p_year, n / 31, n % 31 + 1);
end $$;

-- Kenya's holidays of a year. One on a Sunday is kept on the next day that
-- isn't a holiday itself, as the law has it.
create or replace function private.holidays_of(p_year int)
returns table (day date, name text) language plpgsql immutable set search_path = '' as $$
declare
  days date[] := array[
    make_date(p_year, 1, 1), private.easter(p_year) - 2, private.easter(p_year) + 1,
    make_date(p_year, 5, 1), make_date(p_year, 6, 1), make_date(p_year, 10, 10),
    make_date(p_year, 10, 20), make_date(p_year, 12, 12),
    make_date(p_year, 12, 25), make_date(p_year, 12, 26)];
  names text[] := array['New Year''s Day', 'Good Friday', 'Easter Monday',
    'Labour Day', 'Madaraka Day', 'Mazingira Day', 'Mashujaa Day',
    'Jamhuri Day', 'Christmas Day', 'Boxing Day'];
  d date;
begin
  for i in 1 .. array_length(days, 1) loop
    day := days[i]; name := names[i];
    return next;
    if extract(isodow from days[i]) = 7 then
      d := days[i] + 1;
      while d = any(days) loop d := d + 1; end loop;
      day := d; name := names[i] || ' (observed)';
      return next;
    end if;
  end loop;
end $$;

insert into private.holidays (day, name)
select h.day, h.name from generate_series(2026, 2036) y, private.holidays_of(y) h
on conflict (day) do nothing;

create or replace function private.is_holiday(p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.holidays where day = p_day);
$$;

create or replace function private.holidays_json(p_from date, p_to date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('day', day, 'name', name) order by day),
                  '[]'::jsonb)
    from private.holidays where day between p_from and p_to;
$$;

-- The holidays between two days (at most three years), for everyone.
create or replace function public.holidays(p_token text, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.token_user(p_token);
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 1100 then
    raise exception 'bad_dates' using errcode = '22023';
  end if;
  return private.holidays_json(p_from, p_to);
end $$;

-- Adds a holiday, or renames the one on that day. Admins.
create or replace function public.holiday_save(p_token text, p_day date, p_name text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := btrim(coalesce(p_name, ''));
begin
  if not private.leave_is_admin(me) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if p_day is null or p_day not between date '2020-01-01' and date '2100-12-31' then
    raise exception 'bad_dates' using errcode = '22023';
  end if;
  if length(v_name) not between 1 and 80 then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  insert into private.holidays (day, name) values (p_day, v_name)
  on conflict (day) do update set name = excluded.name;
end $$;

-- Takes a holiday off: an ordinary working day again. Admins.
create or replace function public.holiday_remove(p_token text, p_day date)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if not private.leave_is_admin(me) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  delete from private.holidays where day = p_day;
end $$;

-- ----------------------------------------------------------- half days ---

alter table private.leave_requests add column if not exists half text;
alter table private.leave_requests drop constraint if exists leave_requests_half_check;
alter table private.leave_requests add constraint leave_requests_half_check
  check (half is null or (half in ('am', 'pm') and start_date = end_date));

-- The days leave takes: Monday to Friday without holidays; half for a
-- morning or an afternoon.
create or replace function private.leave_days(p_start date, p_end date, p_half text)
returns numeric language sql stable security definer set search_path = '' as $$
  select trim_scale(count(*) * case when p_half is null then 1 else 0.5 end)
    from generate_series(p_start, p_end, interval '1 day') d
   where extract(isodow from d) < 6
     and not exists (select 1 from private.holidays h where h.day = d::date);
$$;

-- Away all day (someone away for a morning still gets their reminders).
create or replace function private.on_leave(p_user bigint, p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.leave_requests r
                  where r.user_id = p_user and r.status = 'approved' and r.half is null
                    and p_day between r.start_date and r.end_date);
$$;

drop function if exists private.leave_days_in_year(bigint, text, text, int);
create function private.leave_days_in_year(
  p_user bigint, p_type text, p_status text, p_year int)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce(trim_scale(sum(private.leave_days(
           greatest(r.start_date, make_date(p_year, 1, 1)),
           least(r.end_date, make_date(p_year, 12, 31)), r.half))), 0)
    from private.leave_requests r
   where r.user_id = p_user and r.type = p_type and r.status = p_status
     and r.start_date <= make_date(p_year, 12, 31)
     and r.end_date >= make_date(p_year, 1, 1);
$$;

create or replace function private.leave_json(r private.leave_requests)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id, 'user_id', r.user_id,
    'name', (select full_name from private.app_users where id = r.user_id),
    'staff_id', (select staff_id from private.app_users where id = r.user_id),
    'type', r.type, 'start_date', r.start_date, 'end_date', r.end_date,
    'half', r.half,
    'days', private.leave_days(r.start_date, r.end_date, r.half),
    'note', r.note, 'status', r.status,
    'decided_by_name', (select full_name from private.app_users where id = r.decided_by),
    'decided_at', r.decided_at, 'decision_note', r.decision_note,
    'created_at', r.created_at);
$$;

-- The page's list (as 20270106100000), with halves and holidays.
create or replace function public.leave_list(p_token text, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_from date := coalesce(p_from, v_today - 31);
  v_to date := coalesce(p_to, v_today + 62);
begin
  if v_to < v_from or v_to - v_from > 400 then
    raise exception 'bad_dates' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'me', jsonb_build_object(
      'id', me,
      'admin', private.leave_is_admin(me),
      -- Whether anyone's leave could come to them.
      'approver', private.account_may(me, 'approve_leave') and (
        private.leave_is_admin(me)
        or exists (select 1 from private.app_users a
                    where a.id = me and a.active and a.report_access = 'head'
                      and a.department_id is not null))),
    'today', v_today,
    'mine', coalesce((
      select jsonb_agg(private.leave_json(r) order by r.start_date desc, r.id desc)
        from (select * from private.leave_requests
               where user_id = me
               order by start_date desc, id desc limit 100) r), '[]'::jsonb),
    'to_approve', coalesce((
      select jsonb_agg(private.leave_json(r)
               || jsonb_build_object('left',
                    private.leave_allowance(r.user_id, r.type)
                    - private.leave_days_in_year(r.user_id, r.type, 'approved',
                                                 extract(year from r.start_date)::int))
               order by r.start_date, r.id)
        from private.leave_requests r
        join private.app_users u on u.id = r.user_id and u.active
       where r.status = 'pending'
         -- (Their own only when they're the only admin.)
         and private.leave_approver_ok(me, r.user_id)), '[]'::jsonb),
    'team', coalesce((
      select jsonb_agg(
          case when r.user_id = me or private.leave_approver_ok(me, r.user_id)
            then jsonb_build_object('id', r.id, 'user_id', r.user_id,
                   'name', u.full_name, 'staff_id', u.staff_id,
                   'start_date', r.start_date, 'end_date', r.end_date,
                   'type', r.type, 'note', r.note, 'half', r.half)
            else jsonb_build_object('id', r.id, 'user_id', r.user_id,
                   'name', u.full_name, 'staff_id', u.staff_id,
                   'start_date', r.start_date, 'end_date', r.end_date,
                   'half', r.half) end
          order by r.start_date, u.full_name, r.id)
        from private.leave_requests r
        join private.app_users u on u.id = r.user_id and u.active
       where r.status = 'approved'
         and r.start_date <= v_to and r.end_date >= v_from), '[]'::jsonb),
    'holidays', private.holidays_json(v_from, v_to));
end $$;

-- Asking (as 20270106100000), also for half a day.
drop function if exists public.leave_request(text, text, date, date, text);
create or replace function public.leave_request(
  p_token text, p_type text, p_start date, p_end date, p_note text,
  p_half text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_note text := btrim(coalesce(p_note, ''));
  v_days numeric;
  v_half text := nullif(p_half, '');
  v_uid bigint;
  saved private.leave_requests;
begin
  if p_type is null or p_type not in ('annual', 'sick', 'other') then
    raise exception 'bad_type' using errcode = '22023';
  end if;
  if p_start is null or p_end is null or p_end < p_start then
    raise exception 'bad_dates' using errcode = '22023';
  end if;
  if v_half is not null and (v_half not in ('am', 'pm') or p_start <> p_end) then
    raise exception 'bad_half' using errcode = '22023';
  end if;
  if p_end - p_start >= 60 then
    raise exception 'too_long' using errcode = '22023';
  end if;
  if p_start > v_today + 366 then
    raise exception 'too_far' using errcode = '22023';
  end if;
  -- Sick days can be put in afterwards, but not long afterwards.
  if p_start < v_today - 60 then
    raise exception 'too_old' using errcode = '22023';
  end if;
  if length(v_note) > 500 then
    raise exception 'note_too_long' using errcode = '22023';
  end if;
  v_days := private.leave_days(p_start, p_end, v_half);
  if v_days = 0 then
    raise exception 'no_working_days' using errcode = '22023';
  end if;
  -- One request at a time per person (the overlap check holds).
  perform 1 from private.app_users where id = me for update;
  if exists (select 1 from private.leave_requests
              where user_id = me and status in ('pending', 'approved')
                and start_date <= p_end and end_date >= p_start
                -- A morning and an afternoon of one day go together.
                and not (half is not null and v_half is not null and half <> v_half)) then
    raise exception 'overlaps' using errcode = '22023';
  end if;
  if (select count(*) from private.leave_requests
       where user_id = me and status = 'pending') >= 20 then
    raise exception 'too_many' using errcode = '22023';
  end if;
  insert into private.leave_requests (user_id, type, start_date, end_date, note, half)
  values (me, p_type, p_start, p_end, v_note, v_half)
  returning * into saved;
  for v_uid in select * from private.leave_approvers(me) loop
    perform private.notify(v_uid, 'leave_request', null, me,
      private.leave_type_name(p_type) || ', '
        || private.leave_dates_text(p_start, p_end)
        || ' (' || case v_half when 'am' then 'the morning' when 'pm' then 'the afternoon'
             else v_days || ' working day' || case when v_days = 1 then '' else 's' end end
        || ')' || case when v_note <> '' then ': ' || v_note else '.' end,
      'leave_request:' || saved.id || ':' || v_uid);
  end loop;
  return private.leave_json(saved);
end $$;

-- The morning summary (as 20270106100000), not on a holiday.
create or replace function private.digest_run()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  u record;
  line text;
  n int := 0;
  local_now timestamp := now() at time zone 'Africa/Nairobi';
  m int := extract(hour from local_now) * 60 + extract(minute from local_now);
begin
  if extract(isodow from local_now) >= 6
     or private.is_holiday(local_now::date) then return 0; end if;
  for u in select id, digest_minute from private.app_users
            where active and digest_minute is not null
              and not ('digest' = any(notify_off))
              and m >= digest_minute and m < digest_minute + 15
              and not private.on_leave(id, local_now::date)
  loop
    line := private.digest_line(u.id);
    if line is null then continue; end if;
    perform private.notify(u.id, 'digest', null, null, line,
      'digest:' || u.id || ':' || local_now::date);
    n := n + 1;
  end loop;
  return n;
end $$;

-- ------------------------------------------------ days without a report ---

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
                   where extract(isodow from g) < 6
                     -- Nobody reports on a public holiday.
                     and not private.is_holiday(g::date)) d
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
      where extract(isodow from d) < 6
        and not private.is_holiday(d::date)),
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

-- ------------------------------------------------------- who may call ---

revoke all on function private.easter(int) from public, anon, authenticated;
revoke all on function private.holidays_of(int) from public, anon, authenticated;
revoke all on function private.is_holiday(date) from public, anon, authenticated;
revoke all on function private.holidays_json(date, date) from public, anon, authenticated;
revoke all on function private.leave_days(date, date, text) from public, anon, authenticated;
revoke all on function private.leave_days_in_year(bigint, text, text, int) from public, anon, authenticated;
revoke all on function public.holidays(text, date, date) from public;
revoke all on function public.holiday_save(text, date, text) from public;
revoke all on function public.holiday_remove(text, date) from public;
revoke all on function public.leave_request(text, text, date, date, text, text) from public;
grant execute on function public.holidays(text, date, date) to anon, authenticated;
grant execute on function public.holiday_save(text, date, text) to anon, authenticated;
grant execute on function public.holiday_remove(text, date) to anon, authenticated;
grant execute on function public.leave_request(text, text, date, date, text, text) to anon, authenticated;

-- The activity log names a holiday by its day.
do $do$
begin
  if position('holidays' in pg_get_functiondef('private.audit_row()'::regprocedure)) = 0 then
    perform private.patch_function('private.audit_row()'::regprocedure, array[
      array[$a$when 'day_notes' then 'day_id'$a$, $a$when 'day_notes' then 'day_id' when 'holidays' then 'day'$a$]]);
  end if;
end $do$;

drop trigger if exists audit_row on private.holidays;
create trigger audit_row after insert or update or delete on private.holidays
  for each row execute function private.audit_row();
