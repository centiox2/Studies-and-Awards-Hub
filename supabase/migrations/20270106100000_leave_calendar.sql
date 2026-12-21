-- Leave calendar: asking for leave, approving it, and yearly allowances.
--
-- * private.leave_requests: someone's leave (Annual, Sick or Other), from
--   one day to another, with a note. Pending until decided; approved or
--   declined (with an optional note); cancelled by its owner while
--   pending, or while approved and not yet started.
-- * Who approves: the head of the asker's department (an active account
--   with report_access 'head' in the same department_id). When the
--   department has no such head, the asker is a head themselves, or has no
--   department: an admin. Admins may always approve. Every approver also
--   needs the 'approve_leave' right (private.account_may; always true for
--   admins). Nobody approves their own leave, except an admin when there is
--   no other admin.
-- * Allowances: days a year per type: one default for everyone, which an
--   admin sets, and per-person overrides. Days used count working days
--   (Monday to Friday) of approved leave in that year.
-- * Everyone signed in sees the team calendar of approved leave (names and
--   days); the type and note only for their own leave, or the leave of
--   people they may approve.
-- * Notifications: 'leave_request' to the approver(s) (and to the one who
--   approved it, when approved leave is cancelled), 'leave_decision' to
--   the asker. Both pop up on phones.
-- * Someone on approved leave today isn't sent due-time alerts or the
--   morning summary.

create table if not exists private.leave_requests (
  id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users (id) on delete cascade,
  type text not null check (type in ('annual', 'sick', 'other')),
  start_date date not null,
  end_date date not null,
  note text not null default '' check (length(note) <= 500),
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'declined', 'cancelled')),
  decided_by bigint references private.app_users (id) on delete set null,
  decided_at timestamptz,
  decision_note text not null default '' check (length(decision_note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date),
  check (end_date - start_date < 60)
);
create index if not exists leave_requests_user_idx
  on private.leave_requests (user_id, start_date);
create index if not exists leave_requests_days_idx
  on private.leave_requests (start_date, end_date) where status = 'approved';
create index if not exists leave_requests_pending_idx
  on private.leave_requests (status) where status = 'pending';
alter table private.leave_requests enable row level security;
revoke all on private.leave_requests from public, anon, authenticated;

-- The days a year each type gives everyone, unless overridden below.
create table if not exists private.leave_allowance_defaults (
  type text primary key check (type in ('annual', 'sick', 'other')),
  days int not null check (days between 0 and 366)
);
alter table private.leave_allowance_defaults enable row level security;
revoke all on private.leave_allowance_defaults from public, anon, authenticated;
insert into private.leave_allowance_defaults (type, days)
values ('annual', 21), ('sick', 10), ('other', 5)
on conflict (type) do nothing;

-- One person's own number of days for a type.
create table if not exists private.leave_allowances (
  user_id bigint not null references private.app_users (id) on delete cascade,
  type text not null check (type in ('annual', 'sick', 'other')),
  days int not null check (days between 0 and 366),
  primary key (user_id, type)
);
alter table private.leave_allowances enable row level security;
revoke all on private.leave_allowances from public, anon, authenticated;

-- Monday to Friday between two days, both included.
create or replace function private.leave_working_days(p_start date, p_end date)
returns int language sql immutable set search_path = '' as $$
  select count(*)::int
    from generate_series(p_start, p_end, interval '1 day') d
   where extract(isodow from d) < 6;
$$;

-- "12 Jan 2027", or "12 Jan – 16 Jan 2027".
create or replace function private.leave_dates_text(p_start date, p_end date)
returns text language sql immutable set search_path = '' as $$
  select case when p_start = p_end then to_char(p_start, 'FMDD Mon YYYY')
    when extract(year from p_start) = extract(year from p_end)
      then to_char(p_start, 'FMDD Mon') || ' – ' || to_char(p_end, 'FMDD Mon YYYY')
    else to_char(p_start, 'FMDD Mon YYYY') || ' – ' || to_char(p_end, 'FMDD Mon YYYY') end;
$$;

create or replace function private.leave_type_name(p_type text)
returns text language sql immutable set search_path = '' as $$
  select case p_type when 'annual' then 'Annual leave'
    when 'sick' then 'Sick leave' else 'Other leave' end;
$$;

-- Whether p_approver may approve or decline p_user's leave.
create or replace function private.leave_approver_ok(p_approver bigint, p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((
    select a.active and private.account_may(a.id, 'approve_leave') and (
        (a.id <> u.id and (
           a.role = 'admin'
           or (a.report_access = 'head'
               and u.department_id is not null
               and a.department_id = u.department_id
               and u.report_access is distinct from 'head')))
        -- The only admin: nobody else could.
        or (a.id = u.id and a.role = 'admin'
            and not exists (select 1 from private.app_users o
                             where o.active and o.role = 'admin' and o.id <> a.id)))
      from private.app_users a, private.app_users u
     where a.id = p_approver and u.id = p_user), false);
$$;

-- Who is told about p_user's request: the heads of their department who
-- may approve it; with none, the admins.
create or replace function private.leave_approvers(p_user bigint)
returns setof bigint language plpgsql stable security definer set search_path = '' as $$
begin
  return query
    select h.id from private.app_users h
      join private.app_users u on u.id = p_user
     where h.active and h.report_access = 'head' and h.id <> p_user
       and h.department_id = u.department_id
       and private.leave_approver_ok(h.id, p_user)
     order by h.id;
  if found then return; end if;
  return query
    select a.id from private.app_users a
     where a.active and a.role = 'admin'
       and private.leave_approver_ok(a.id, p_user)
     order by a.id;
end $$;

-- Whether someone is on approved leave on a day.
create or replace function private.on_leave(p_user bigint, p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.leave_requests r
                  where r.user_id = p_user and r.status = 'approved'
                    and p_day between r.start_date and r.end_date);
$$;

create or replace function private.leave_is_admin(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.app_users
                  where id = p_user and active and role = 'admin');
$$;

-- Days a year of each type for someone: their own number, else the default.
create or replace function private.leave_allowance(p_user bigint, p_type text)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select days from private.leave_allowances where user_id = p_user and type = p_type),
    (select days from private.leave_allowance_defaults where type = p_type),
    0);
$$;

-- Working days of someone's leave of a type and status in a year (leave
-- across the new year counts in each year for its own days).
create or replace function private.leave_days_in_year(
  p_user bigint, p_type text, p_status text, p_year int)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce(sum(private.leave_working_days(
           greatest(r.start_date, make_date(p_year, 1, 1)),
           least(r.end_date, make_date(p_year, 12, 31)))), 0)::int
    from private.leave_requests r
   where r.user_id = p_user and r.type = p_type and r.status = p_status
     and r.start_date <= make_date(p_year, 12, 31)
     and r.end_date >= make_date(p_year, 1, 1);
$$;

-- Someone's allowance, used, waiting and left per type for a year.
create or replace function private.leave_balance_json(p_user bigint, p_year int)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'user_id', p_user,
    'name', (select full_name from private.app_users where id = p_user),
    'year', p_year,
    'types', (select jsonb_agg(jsonb_build_object(
        'type', t.type,
        'allowance', t.allowance,
        'used', t.used,
        'pending', t.pending,
        'left', t.allowance - t.used) order by t.ord)
      from (
        select x.type, x.ord,
               private.leave_allowance(p_user, x.type) as allowance,
               private.leave_days_in_year(p_user, x.type, 'approved', p_year) as used,
               private.leave_days_in_year(p_user, x.type, 'pending', p_year) as pending
          from unnest(array['annual', 'sick', 'other']) with ordinality x(type, ord)) t));
$$;

-- One request, everything about it (for its owner and its approvers).
create or replace function private.leave_json(r private.leave_requests)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id, 'user_id', r.user_id,
    'name', (select full_name from private.app_users where id = r.user_id),
    'staff_id', (select staff_id from private.app_users where id = r.user_id),
    'type', r.type, 'start_date', r.start_date, 'end_date', r.end_date,
    'days', private.leave_working_days(r.start_date, r.end_date),
    'note', r.note, 'status', r.status,
    'decided_by_name', (select full_name from private.app_users where id = r.decided_by),
    'decided_at', r.decided_at, 'decision_note', r.decision_note,
    'created_at', r.created_at);
$$;

-- What the Leave page shows: the caller's own requests, the ones waiting
-- for them, and the team's approved leave between two days (at most about
-- 13 months apart). Others' type and note only when the caller may approve
-- their leave.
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
                   'type', r.type, 'note', r.note)
            else jsonb_build_object('id', r.id, 'user_id', r.user_id,
                   'name', u.full_name, 'staff_id', u.staff_id,
                   'start_date', r.start_date, 'end_date', r.end_date) end
          order by r.start_date, u.full_name, r.id)
        from private.leave_requests r
        join private.app_users u on u.id = r.user_id and u.active
       where r.status = 'approved'
         and r.start_date <= v_to and r.end_date >= v_from), '[]'::jsonb));
end $$;

-- Asks for leave. Returns the request.
create or replace function public.leave_request(
  p_token text, p_type text, p_start date, p_end date, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_note text := btrim(coalesce(p_note, ''));
  v_days int;
  v_uid bigint;
  saved private.leave_requests;
begin
  if p_type is null or p_type not in ('annual', 'sick', 'other') then
    raise exception 'bad_type' using errcode = '22023';
  end if;
  if p_start is null or p_end is null or p_end < p_start then
    raise exception 'bad_dates' using errcode = '22023';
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
  v_days := private.leave_working_days(p_start, p_end);
  if v_days = 0 then
    raise exception 'no_working_days' using errcode = '22023';
  end if;
  -- One request at a time per person (the overlap check holds).
  perform 1 from private.app_users where id = me for update;
  if exists (select 1 from private.leave_requests
              where user_id = me and status in ('pending', 'approved')
                and start_date <= p_end and end_date >= p_start) then
    raise exception 'overlaps' using errcode = '22023';
  end if;
  if (select count(*) from private.leave_requests
       where user_id = me and status = 'pending') >= 20 then
    raise exception 'too_many' using errcode = '22023';
  end if;
  insert into private.leave_requests (user_id, type, start_date, end_date, note)
  values (me, p_type, p_start, p_end, v_note)
  returning * into saved;
  for v_uid in select * from private.leave_approvers(me) loop
    perform private.notify(v_uid, 'leave_request', null, me,
      private.leave_type_name(p_type) || ', '
        || private.leave_dates_text(p_start, p_end)
        || ' (' || v_days || ' working day' || case when v_days = 1 then '' else 's' end
        || ')' || case when v_note <> '' then ': ' || v_note else '.' end,
      'leave_request:' || saved.id || ':' || v_uid);
  end loop;
  return private.leave_json(saved);
end $$;

-- Cancels one's own leave: while waiting, or approved and not yet begun.
-- Returns the request.
create or replace function public.leave_cancel(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  r private.leave_requests;
  saved private.leave_requests;
begin
  select * into r from private.leave_requests where id = p_id for update;
  if r.id is null or r.user_id <> me then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (r.status = 'pending' or (r.status = 'approved' and r.start_date > v_today)) then
    raise exception 'cannot_cancel' using errcode = '22023';
  end if;
  update private.leave_requests
     set status = 'cancelled', updated_at = now()
   where id = p_id
   returning * into saved;
  -- Approved leave taken back: the one who approved it hears.
  if r.status = 'approved' and r.decided_by is not null then
    perform private.notify(r.decided_by, 'leave_request', null, me,
      'Cancelled: ' || private.leave_type_name(r.type) || ', '
        || private.leave_dates_text(r.start_date, r.end_date) || '.',
      'leave_cancel:' || r.id);
  end if;
  return private.leave_json(saved);
end $$;

-- Approves (p_approve) or declines a waiting request, with an optional
-- note. Returns the request.
create or replace function public.leave_decide(
  p_token text, p_id bigint, p_approve boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_note text := btrim(coalesce(p_note, ''));
  r private.leave_requests;
  saved private.leave_requests;
begin
  if p_approve is null then
    raise exception 'bad_decision' using errcode = '22023';
  end if;
  if length(v_note) > 500 then
    raise exception 'note_too_long' using errcode = '22023';
  end if;
  select * into r from private.leave_requests where id = p_id for update;
  if r.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not private.leave_approver_ok(me, r.user_id) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if r.status = 'cancelled' then
    raise exception 'cancelled' using errcode = '22023';
  end if;
  if r.status <> 'pending' then
    raise exception 'already_decided' using errcode = '22023';
  end if;
  update private.leave_requests
     set status = case when p_approve then 'approved' else 'declined' end,
         decided_by = me, decided_at = now(), decision_note = v_note,
         updated_at = now()
   where id = p_id
   returning * into saved;
  perform private.notify(r.user_id, 'leave_decision', null, me,
    case when p_approve then 'Approved: ' else 'Declined: ' end
      || private.leave_type_name(r.type) || ', '
      || private.leave_dates_text(r.start_date, r.end_date)
      || case when v_note <> '' then ' – ' || v_note else '.' end,
    'leave_decision:' || r.id);
  return private.leave_json(saved);
end $$;

-- Someone's balances for a year (this year when null): one's own; an admin
-- or their approver may read anyone's.
create or replace function public.leave_balances(p_token text, p_user bigint, p_year int)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_user bigint := coalesce(p_user, me);
  v_year int := coalesce(p_year,
    extract(year from (now() at time zone 'Africa/Nairobi'))::int);
begin
  if v_year not between 2000 and 2100 then
    raise exception 'bad_year' using errcode = '22023';
  end if;
  if not exists (select 1 from private.app_users where id = v_user) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if v_user <> me and not private.leave_is_admin(me)
     and not private.leave_approver_ok(me, v_user) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return private.leave_balance_json(v_user, v_year);
end $$;

-- The allowances, for an admin: the defaults and each active person's own
-- numbers (null: the default).
create or replace function private.leave_allowances_json()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'defaults', (select jsonb_object_agg(type, days) from private.leave_allowance_defaults),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
          'user_id', u.id, 'name', u.full_name,
          'annual', (select days from private.leave_allowances where user_id = u.id and type = 'annual'),
          'sick', (select days from private.leave_allowances where user_id = u.id and type = 'sick'),
          'other', (select days from private.leave_allowances where user_id = u.id and type = 'other'))
          order by lower(u.full_name), u.id)
        from private.app_users u where u.active), '[]'::jsonb));
$$;

create or replace function public.leave_allowances(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if not private.leave_is_admin(me) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  return private.leave_allowances_json();
end $$;

-- Saves the defaults ({"annual": 21, ...}; types left out stay) and the
-- people given ([{"user_id": 3, "annual": 25, "sick": null, ...}]: a number
-- is their own, null goes back to the default; types left out stay).
-- Admins only. Returns the allowances.
create or replace function public.leave_allowances_save(
  p_token text, p_defaults jsonb, p_people jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_type text;
  p jsonb;
  v_user bigint;
  v_num numeric;
begin
  if not private.leave_is_admin(me) then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if p_defaults is not null and jsonb_typeof(p_defaults) <> 'object' then
    raise exception 'bad_allowance' using errcode = '22023';
  end if;
  if p_people is not null and (jsonb_typeof(p_people) <> 'array'
                               or jsonb_array_length(p_people) > 500) then
    raise exception 'bad_allowance' using errcode = '22023';
  end if;
  foreach v_type in array array['annual', 'sick', 'other'] loop
    if p_defaults ? v_type then
      if jsonb_typeof(p_defaults -> v_type) <> 'number' then
        raise exception 'bad_allowance' using errcode = '22023';
      end if;
      v_num := (p_defaults ->> v_type)::numeric;
      if v_num not between 0 and 366 or v_num <> trunc(v_num) then
        raise exception 'bad_allowance' using errcode = '22023';
      end if;
      update private.leave_allowance_defaults set days = v_num::int where type = v_type;
    end if;
  end loop;
  for p in select * from jsonb_array_elements(coalesce(p_people, '[]'::jsonb)) loop
    if jsonb_typeof(p) <> 'object' or jsonb_typeof(p -> 'user_id') <> 'number' then
      raise exception 'bad_allowance' using errcode = '22023';
    end if;
    v_user := (p ->> 'user_id')::bigint;
    if not exists (select 1 from private.app_users where id = v_user) then
      raise exception 'not_found' using errcode = 'P0002';
    end if;
    foreach v_type in array array['annual', 'sick', 'other'] loop
      continue when not (p ? v_type);
      if jsonb_typeof(p -> v_type) = 'null' then
        delete from private.leave_allowances where user_id = v_user and type = v_type;
        continue;
      end if;
      if jsonb_typeof(p -> v_type) <> 'number' then
        raise exception 'bad_allowance' using errcode = '22023';
      end if;
      v_num := (p ->> v_type)::numeric;
      if v_num not between 0 and 366 or v_num <> trunc(v_num) then
        raise exception 'bad_allowance' using errcode = '22023';
      end if;
      insert into private.leave_allowances (user_id, type, days)
      values (v_user, v_type, v_num::int)
      on conflict (user_id, type) do update set days = excluded.days;
    end loop;
  end loop;
  return private.leave_allowances_json();
end $$;

-- ---------------------------------------------- reminders while away ---

-- Due-time alerts (as 20261219090000_tasks_checklists_waiting.sql), not to
-- someone on approved leave today.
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
    -- Away on leave today: not told (told when back, while it's still
    -- within the two days).
    if not private.on_leave(r.user_id, private.today()) then
      perform private.notify(r.user_id, 'overdue', r.id, null,
        'Not sent for review by ' || v_when || ': ' || r.description,
        'due:' || r.id || ':' || v_at);
    end if;
    if r.assigned_by is not null and r.assigned_by <> r.user_id
       and not private.on_leave(r.assigned_by, private.today()) then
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

-- The morning summary (as 20261225090000_notification_settings.sql), not
-- to someone on approved leave today.
create or replace function private.digest_run()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  u record;
  line text;
  n int := 0;
  local_now timestamp := now() at time zone 'Africa/Nairobi';
  m int := extract(hour from local_now) * 60 + extract(minute from local_now);
begin
  if extract(isodow from local_now) >= 6 then return 0; end if;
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

-- ------------------------------------------------- the new kinds ---

-- As 20270105100000_client_timeline_expiry.sql, with 'leave_request' and
-- 'leave_decision'.
alter table public.report_notifications
  drop constraint if exists report_notifications_kind_check;
alter table public.report_notifications
  add constraint report_notifications_kind_check check (kind = any (array[
    'assigned', 'submitted', 'approved', 'returned', 'comment', 'blocked',
    'due_today', 'overdue', 'reminder', 'reassigned', 'mention',
    'follow_up', 'doc_expiry', 'digest', 'leave_request', 'leave_decision']));

create or replace function private.notify_kinds()
returns text[] language sql immutable set search_path = '' as $$
  select array['assigned','reassigned','submitted','approved','returned',
    'comment','mention','blocked','due_today','overdue','reminder',
    'follow_up','doc_expiry','digest','leave_request','leave_decision']
$$;

create or replace function private.push_wake()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows
                 where kind in ('assigned', 'returned', 'mention', 'overdue',
                                'follow_up', 'doc_expiry', 'digest',
                                'leave_request', 'leave_decision')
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
                      'follow_up', 'doc_expiry', 'digest',
                      'leave_request', 'leave_decision')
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

revoke all on function private.leave_working_days(date, date) from public, anon, authenticated;
revoke all on function private.leave_dates_text(date, date) from public, anon, authenticated;
revoke all on function private.leave_type_name(text) from public, anon, authenticated;
revoke all on function private.leave_approver_ok(bigint, bigint) from public, anon, authenticated;
revoke all on function private.leave_approvers(bigint) from public, anon, authenticated;
revoke all on function private.on_leave(bigint, date) from public, anon, authenticated;
revoke all on function private.leave_is_admin(bigint) from public, anon, authenticated;
revoke all on function private.leave_allowance(bigint, text) from public, anon, authenticated;
revoke all on function private.leave_days_in_year(bigint, text, text, int) from public, anon, authenticated;
revoke all on function private.leave_balance_json(bigint, int) from public, anon, authenticated;
revoke all on function private.leave_json(private.leave_requests) from public, anon, authenticated;
revoke all on function private.leave_allowances_json() from public, anon, authenticated;
revoke all on function private.due_alerts() from public, anon, authenticated;
revoke all on function private.digest_run() from public, anon, authenticated;
revoke all on function public.leave_list(text, date, date) from public;
revoke all on function public.leave_request(text, text, date, date, text) from public;
revoke all on function public.leave_cancel(text, bigint) from public;
revoke all on function public.leave_decide(text, bigint, boolean, text) from public;
revoke all on function public.leave_balances(text, bigint, int) from public;
revoke all on function public.leave_allowances(text) from public;
revoke all on function public.leave_allowances_save(text, jsonb, jsonb) from public;
grant execute on function public.leave_list(text, date, date) to anon, authenticated;
grant execute on function public.leave_request(text, text, date, date, text) to anon, authenticated;
grant execute on function public.leave_cancel(text, bigint) to anon, authenticated;
grant execute on function public.leave_decide(text, bigint, boolean, text) to anon, authenticated;
grant execute on function public.leave_balances(text, bigint, int) to anon, authenticated;
grant execute on function public.leave_allowances(text) to anon, authenticated;
grant execute on function public.leave_allowances_save(text, jsonb, jsonb) to anon, authenticated;

-- The activity log notes leave asked for, decided and cancelled, and
-- changes to the days a year.
do $$
declare t text;
begin
  foreach t in array array['leave_requests', 'leave_allowance_defaults',
                           'leave_allowances']
  loop
    execute format('drop trigger if exists audit_row on private.%I', t);
    execute format(
      'create trigger audit_row after insert or update or delete on private.%I '
      'for each row execute function private.audit_row()', t);
  end loop;
end $$;
