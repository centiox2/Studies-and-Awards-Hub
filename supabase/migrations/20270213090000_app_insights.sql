-- App insights (3.55, docs/app-insights.md): which pages and parts of the
-- app are used, how people move through it, the steps of a visit, and
-- errors that are complete, grouped and can be marked as fixed.
-- Safe to run again.
--
-- What is kept is codes the app itself is made of ("revenue", "board-add"),
-- counts and seconds: never what anyone typed, a client or an amount. Who
-- is only a scrambled number, to count people, and is removed after 30
-- days; the admins see roles, and a role few people have is "Other".
-- Nothing is kept until an admin switches it on. (Errors always are, as
-- before, with the name of who met them.)

-- ---- 1. Usage --------------------------------------------------------------

create table if not exists private.usage_settings (
  one boolean primary key default true check (one),
  on_since timestamptz,
  changed_at timestamptz,
  changed_by text not null default '',
  -- Scrambles who.
  secret text not null default encode(extensions.gen_random_bytes(32), 'hex')
);
insert into private.usage_settings (one) values (true) on conflict do nothing;

create table if not exists private.usage_daily (
  day date not null,
  who text not null,
  role text not null,
  platform text not null,
  -- open: the app opened; page: a page (seconds on it); feature: a part of
  -- a page ("revenue/add"); move: one page to the next ("tasks>revenue");
  -- form / form_done: a form opened (seconds on it) and finished;
  -- hour: when ("1-14": Monday, 2 pm); people: how many, once who is gone.
  kind text not null check (kind in ('open', 'page', 'feature', 'move',
    'form', 'form_done', 'hour', 'people')),
  name text not null,
  uses int not null default 0,
  seconds int not null default 0,
  primary key (day, kind, name, role, platform, who)
);

create table if not exists private.usage_sessions (
  id bigint generated always as identity primary key,
  -- The app's own random code for a visit, in no error report.
  code text not null,
  who text not null,
  role text not null,
  platform text not null,
  version text not null default '',
  started timestamptz not null default now(),
  last timestamptz not null default now(),
  -- The last batch taken, so one sent twice counts once.
  batch int not null default 0,
  pages int not null default 0,
  errors int not null default 0,
  -- [[seconds since the start, what, name], …]
  steps jsonb not null default '[]',
  unique (who, code)
);
create index if not exists usage_sessions_started
  on private.usage_sessions (started desc);

create table if not exists private.usage_notes (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  user_id bigint references private.app_users (id) on delete cascade,
  page text not null default '',
  body text not null,
  platform text not null default '',
  version text not null default '',
  done_at timestamptz
);
create index if not exists usage_notes_user on private.usage_notes (user_id);

alter table private.usage_settings enable row level security;
alter table private.usage_daily enable row level security;
alter table private.usage_sessions enable row level security;
alter table private.usage_notes enable row level security;
revoke all on private.usage_settings, private.usage_daily,
  private.usage_sessions, private.usage_notes from public, anon, authenticated;

create or replace function private.usage_admin(p_token text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if private.token_role(p_token) is distinct from 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;

-- Today, in Nairobi.
create or replace function private.usage_today()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Africa/Nairobi')::date $$;

-- The role shown for someone: "Other" when fewer than three have it.
create or replace function private.usage_role(p_user bigint)
returns text language sql stable security definer set search_path = '' as $$
  with named as (
    select u.id, coalesce(r.name, case u.role when 'admin' then 'Admin'
             when 'admin_team' then 'Admin team' when 'director' then 'Director'
             else 'Team' end) as name
      from private.app_users u
      left join private.account_roles r on r.id = u.role_id
     where u.active or u.id = p_user)
  select case when (select count(*) from named o where o.name = n.name) >= 3
              then n.name else 'Other' end
    from named n where n.id = p_user $$;

-- Whether the app should count at all.
create or replace function public.usage_state(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.token_user(p_token);
  return jsonb_build_object('on',
    (select on_since is not null from private.usage_settings));
end $$;

create or replace function public.usage_switch(p_token text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  update private.usage_settings
     set on_since = case when p_on then coalesce(on_since, now()) end,
         changed_at = now(),
         changed_by = coalesce(current_setting('app.actor', true), '')
   where one;
  return public.usage_state(p_token);
end $$;

-- A few minutes of use. [p_batch]: {code, n, platform, version, ago (seconds
-- since the visit began), counts: [[kind, name, uses, seconds], …],
-- steps: [[seconds, what, name], …]}. Anything that isn't a code of the
-- app's is left out.
create or replace function public.usage_add(p_token text, p_batch jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_code text := p_batch ->> 'code';
  v_n int;
  v_platform text := p_batch ->> 'platform';
  v_who text;
  v_role text;
  v_id bigint;
  v_new boolean := false;
  v_today date := private.usage_today();
  v_start timestamptz;
  v_steps jsonb;
  v_had int;
begin
  if (select on_since is null from private.usage_settings) then
    return jsonb_build_object('on', false);
  end if;
  if coalesce(v_code, '') !~ '^[a-z0-9]{8,24}$'
     or coalesce(v_platform, '') !~ '^[A-Za-z]{2,12}$'
     or coalesce(p_batch ->> 'n', '') !~ '^[0-9]{1,6}$'
     or coalesce(p_batch ->> 'ago', '') !~ '^[0-9]{1,7}$'
     or jsonb_typeof(p_batch -> 'counts') is distinct from 'array'
     or jsonb_typeof(p_batch -> 'steps') is distinct from 'array'
     or jsonb_array_length(p_batch -> 'counts') > 500
     or jsonb_array_length(p_batch -> 'steps') > 500 then
    raise exception 'bad_usage' using errcode = '22023';
  end if;
  v_n := (p_batch ->> 'n')::int;
  select encode(extensions.hmac(me::text, secret, 'sha256'), 'hex') into v_who
    from private.usage_settings;
  perform pg_advisory_xact_lock(hashtextextended('usage:' || v_who, 0));
  v_role := private.usage_role(me);

  select id into v_id from private.usage_sessions
   where who = v_who and code = v_code;
  if v_id is null then
    -- (Nobody opens the app this often.)
    if (select count(*) from private.usage_sessions
         where who = v_who and started > now() - interval '1 day') >= 60 then
      return jsonb_build_object('on', true);
    end if;
    v_start := now() - make_interval(secs => least((p_batch ->> 'ago')::int, 604800));
    insert into private.usage_sessions (code, who, role, platform, version, started)
    values (v_code, v_who, v_role, v_platform,
            left(coalesce(p_batch ->> 'version', ''), 20), v_start)
    returning id into v_id;
    v_new := true;
  end if;
  update private.usage_sessions set batch = v_n, last = now()
   where id = v_id and batch < v_n;
  if not found then return jsonb_build_object('on', true); end if;

  select count(*) into v_had from private.usage_daily
   where day = v_today and who = v_who;
  insert into private.usage_daily as d (day, who, role, platform, kind, name, uses, seconds)
  select v_today, v_who, v_role, v_platform, x.kind, x.name,
         sum(x.uses), sum(x.seconds)
    from (
      select e ->> 0 as kind, e ->> 1 as name,
             least(case when e ->> 2 ~ '^[0-9]{1,6}$' then (e ->> 2)::int else 0 end, 5000) as uses,
             least(case when e ->> 3 ~ '^[0-9]{1,6}$' then (e ->> 3)::int else 0 end, 7200) as seconds
        from jsonb_array_elements(p_batch -> 'counts') e
       where jsonb_typeof(e) = 'array'
         and e ->> 0 in ('page', 'feature', 'move', 'form', 'form_done')
         and e ->> 1 ~ '^[a-z][a-zA-Z0-9_./>-]{0,80}$'
      union all
      select 'open', '', 1, 0 where v_new
      union all
      -- When: the day of the week and the hour now.
      select 'hour', to_char(now() at time zone 'Africa/Nairobi', 'ID-HH24'), 1,
             least(coalesce(sum(case when e ->> 3 ~ '^[0-9]{1,6}$'
                                     then (e ->> 3)::int end), 0), 7200)::int
        from jsonb_array_elements(p_batch -> 'counts') e
       where jsonb_typeof(e) = 'array' and e ->> 0 = 'page'
    ) x
   where v_had < 1500
   group by x.kind, x.name
  on conflict (day, kind, name, role, platform, who) do update
    set uses = d.uses + excluded.uses, seconds = d.seconds + excluded.seconds;

  select coalesce(jsonb_agg(e order by o), '[]') into v_steps
    from jsonb_array_elements(p_batch -> 'steps') with ordinality t(e, o)
   where jsonb_typeof(e) = 'array' and jsonb_array_length(e) = 3
     and e ->> 0 ~ '^[0-9]{1,7}$'
     and e ->> 1 in ('page', 'tap', 'open', 'close', 'form', 'done',
                     'error', 'crash', 'slow', 'away', 'back')
     and e ->> 2 ~ '^([a-zA-Z0-9][a-zA-Z0-9_./-]{0,80})?$';
  update private.usage_sessions s
     set steps = case when jsonb_array_length(s.steps) < 1500
                      then s.steps || v_steps else s.steps end,
         pages = pages + (select count(*) from jsonb_array_elements(v_steps) e
                           where e ->> 1 = 'page'),
         errors = errors + (select count(*) from jsonb_array_elements(v_steps) e
                             where e ->> 1 in ('error', 'crash'))
   where id = v_id;
  return jsonb_build_object('on', true);
end $$;

-- Who is removed from days over 30 days ago (how many people stays), visits
-- go after 30 days, daily totals after two years.
create or replace function private.usage_tidy()
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_until date := private.usage_today() - 30;
  v_visits int;
begin
  insert into private.usage_daily (day, who, role, platform, kind, name, uses)
  select day, '', role, coalesce(platform, '*'), 'people', '', count(distinct who)
    from private.usage_daily where day < v_until and who <> ''
   group by grouping sets ((day, role), (day, role, platform))
  on conflict (day, kind, name, role, platform, who) do update
    set uses = greatest(usage_daily.uses, excluded.uses);
  insert into private.usage_daily as d (day, who, role, platform, kind, name, uses, seconds)
  select day, '', role, platform, kind, name, sum(uses), sum(seconds)
    from private.usage_daily where day < v_until and who <> ''
   group by day, role, platform, kind, name
  on conflict (day, kind, name, role, platform, who) do update
    set uses = d.uses + excluded.uses, seconds = d.seconds + excluded.seconds;
  delete from private.usage_daily where day < v_until and who <> '';
  delete from private.usage_daily where day < v_until - 700;
  delete from private.usage_sessions where started < now() - interval '30 days';
  get diagnostics v_visits = row_count;
  delete from private.usage_notes where done_at < now() - interval '1 year';
  return v_visits;
end $$;

-- ---- 2. Reading it: admins -------------------------------------------------

-- Everything the page shows but the visits, the errors and the notes, over
-- the last [p_days] days and the same time before.
create or replace function public.usage_overview(
  p_token text, p_days int default 30, p_role text default null,
  p_platform text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_days int := least(greatest(coalesce(p_days, 30), 1), 180);
  v_from date := private.usage_today() - v_days + 1;
  v_before date := private.usage_today() - 2 * v_days + 1;
begin
  perform private.usage_admin(p_token);
  return (
  with d as materialized (
    select * from private.usage_daily u
     where u.day >= v_before
       and (p_role is null or u.role = p_role)
       and (p_platform is null or u.platform = p_platform
            or u.kind = 'people')
  ), now_ as (select * from d where day >= v_from),
  people as (
    select day, sum(n)::int as n from (
      select day, count(distinct who) as n from d where who <> '' group by day
      union all
      select day, sum(uses) from d where kind = 'people'
         and platform = coalesce(p_platform, '*') group by day) x
     group by day
  )
  select jsonb_build_object(
    'on_since', s.on_since, 'changed_by', s.changed_by,
    'today', private.usage_today(), 'days', v_days,
    'people', (select count(distinct who) from now_ where who <> ''),
    'roles', (select coalesce(jsonb_agg(distinct role), '[]') from private.usage_daily
               where day >= v_before),
    'platforms', (select coalesce(jsonb_agg(distinct platform), '[]') from private.usage_daily
                   where day >= v_before and platform <> '*'),
    -- Both stretches, by day.
    'daily', (select coalesce(jsonb_agg(jsonb_build_array(x.day, coalesce(p.n, 0),
                       x.opens, x.seconds, x.forms, x.done) order by x.day), '[]')
      from (select day,
                   coalesce(sum(uses) filter (where kind = 'open'), 0) as opens,
                   coalesce(sum(seconds) filter (where kind = 'page'), 0) as seconds,
                   coalesce(sum(uses) filter (where kind = 'form'), 0) as forms,
                   coalesce(sum(uses) filter (where kind = 'form_done'), 0) as done
              from d group by day) x
      left join people p on p.day = x.day),
    'hours', (select coalesce(jsonb_agg(jsonb_build_array(name, n)), '[]')
      from (select name, sum(seconds) as n from now_ where kind = 'hour' group by name) x),
    -- [name, uses, seconds, people, uses before]
    'pages', (select coalesce(jsonb_agg(jsonb_build_array(name, n, s, who, before)
                       order by s desc, name), '[]')
      from (select name, coalesce(sum(uses) filter (where day >= v_from), 0) as n,
                   coalesce(sum(seconds) filter (where day >= v_from), 0) as s,
                   count(distinct who) filter (where who <> '' and day >= v_from) as who,
                   coalesce(sum(uses) filter (where day < v_from), 0) as before
              from d where kind = 'page' group by name) x),
    'features', (select coalesce(jsonb_agg(jsonb_build_array(name, n, who, before)
                       order by n desc, name), '[]')
      from (select name, coalesce(sum(uses) filter (where day >= v_from), 0) as n,
                   count(distinct who) filter (where who <> '' and day >= v_from) as who,
                   coalesce(sum(uses) filter (where day < v_from), 0) as before
              from d where kind = 'feature' group by name
             order by 2 desc, 1 limit 600) x),
    'moves', (select coalesce(jsonb_agg(jsonb_build_array(name, n) order by n desc, name), '[]')
      from (select name, sum(uses) as n from now_ where kind = 'move'
             group by name order by 2 desc, 1 limit 300) x),
    -- [name, opened, finished, seconds]
    'forms', (select coalesce(jsonb_agg(jsonb_build_array(name, n, done, s)
                       order by n desc, name), '[]')
      from (select name, coalesce(sum(uses) filter (where kind = 'form'), 0) as n,
                   coalesce(sum(uses) filter (where kind = 'form_done'), 0) as done,
                   coalesce(sum(seconds) filter (where kind = 'form'), 0) as s
              from now_ where kind in ('form', 'form_done') group by name) x))
  from private.usage_settings s);
end $$;

-- The latest visits. When: the hour, no closer.
create or replace function public.usage_visits(
  p_token text, p_role text default null, p_platform text default null,
  p_errors boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', x.id,
             'started', date_trunc('hour', x.started),
             'seconds', extract(epoch from x.last - x.started)::int,
             'role', x.role, 'platform', x.platform, 'version', x.version,
             'pages', x.pages, 'errors', x.errors,
             'steps', jsonb_array_length(x.steps),
             'route', (select jsonb_agg(p order by o) from (
                select e ->> 2 as p, o
                  from jsonb_array_elements(x.steps) with ordinality t(e, o)
                 where e ->> 1 = 'page' order by o limit 8) r))
             order by x.started desc, x.id desc)
      from (select * from private.usage_sessions s
             where (p_role is null or s.role = p_role)
               and (p_platform is null or s.platform = p_platform)
               and (not coalesce(p_errors, false) or s.errors > 0)
               and s.steps <> '[]'
             order by s.started desc, s.id desc limit 80) x), '[]');
end $$;

create or replace function public.usage_visit(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  return (select steps from private.usage_sessions where id = p_id);
end $$;

-- ---- 3. Notes from the team ------------------------------------------------

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('app_error', 'Something goes wrong in the app',
   'A problem that is new, or back after it was fixed (admins)', true, null, 40),
  ('app_note', 'Someone writes what could be better',
   'From “What could be better?” (admins)', false, null, 41)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

create or replace function private.tell_admins(
  p_kind text, p_title text, p_body text, p_dedupe text)
returns void language sql security definer set search_path = '' as $$
  select private.notify_open(u.id, p_kind, null, p_title, p_body,
           'sahub://page/appInsights', p_dedupe || ':' || u.id)
    from private.app_users u where u.active and u.role = 'admin' $$;

create or replace function public.app_note_add(
  p_token text, p_page text, p_body text, p_platform text default '',
  p_version text default '')
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_body text := btrim(coalesce(p_body, ''));
  v_id bigint;
begin
  if v_body = '' then raise exception 'empty_note' using errcode = '22023'; end if;
  if length(v_body) > 1000 then raise exception 'note_too_long' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('app_note:' || me, 0));
  if (select count(*) from private.usage_notes
       where user_id = me and at > now() - interval '1 day') >= 20 then
    raise exception 'too_many_notes' using errcode = '22023';
  end if;
  insert into private.usage_notes (user_id, page, body, platform, version)
  values (me, case when p_page ~ '^[a-z][a-zA-Z]{0,30}$' then p_page else '' end,
          v_body, left(coalesce(p_platform, ''), 20), left(coalesce(p_version, ''), 20))
  returning id into v_id;
  perform private.tell_admins('app_note',
    (select full_name from private.app_users where id = me) || ' wrote what could be better',
    v_body, 'app_note:' || v_id);
end $$;

create or replace function public.app_notes(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'at', n.at, 'who', u.full_name,
             'page', n.page, 'body', n.body, 'platform', n.platform,
             'version', n.version, 'done', n.done_at is not null)
             order by n.done_at is not null, n.at desc)
      from (select * from private.usage_notes
             order by done_at is not null, at desc limit 200) n
      join private.app_users u on u.id = n.user_id), '[]');
end $$;

create or replace function public.app_note_done(p_token text, p_id bigint, p_done boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  update private.usage_notes set done_at = case when p_done then now() end
   where id = p_id;
end $$;

-- ---- 4. Errors -------------------------------------------------------------

-- The same problem in every version: what it says and the first places in
-- the code, without their line numbers.
create or replace function private.error_group(p_message text, p_stack text)
returns text language sql immutable set search_path = '' as $$
  select encode(extensions.digest(coalesce(p_message, '') || '|' || regexp_replace(
    array_to_string((string_to_array(coalesce(p_stack, ''), E'\n'))[1:4], E'\n'),
    ':[0-9]+', '', 'g'), 'sha256'), 'hex') $$;

create or replace function private.version_number(p text)
returns int[] language sql immutable set search_path = '' as $$
  select case when p ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,3}'
    then string_to_array(substring(p from '^[0-9]{1,6}(?:\.[0-9]{1,6}){0,3}'), '.')::int[]
    else '{0}' end $$;

alter table private.error_reports add column if not exists grp text;
update private.error_reports set grp = private.error_group(message, stack) where grp is null;
create index if not exists error_reports_grp on private.error_reports (grp);

-- Everyone who met it.
create table if not exists private.error_people (
  grp text not null,
  user_id bigint not null references private.app_users (id) on delete cascade,
  last timestamptz not null default now(),
  primary key (grp, user_id)
);
create index if not exists error_people_user on private.error_people (user_id);

create table if not exists private.error_fixed (
  grp text primary key,
  at timestamptz not null default now(),
  by_name text not null default '',
  -- The newest version it was seen in by then: in a newer one it is back.
  version text not null default ''
);
alter table private.error_people enable row level security;
alter table private.error_fixed enable row level security;
revoke all on private.error_people, private.error_fixed from public, anon, authenticated;

-- As before, and: who met it, a report that waited on the device keeps its
-- own time (at), and the admins are told of a problem that is new or back.
create or replace function public.report_error(p_token text, p_report jsonb)
returns void language plpgsql security definer set search_path to '' as $$
declare
  msg text := left(coalesce(p_report ->> 'message', ''), 2000);
  stk text := left(coalesce(p_report ->> 'stack', ''), 8000);
  ver text := left(coalesce(p_report ->> 'version', ''), 40);
  ctx text := left(coalesce(p_report ->> 'context', ''), 8000);
  src text := left(coalesce(p_report ->> 'source', ''), 40);
  fp text;
  v_grp text;
  v_who text := '';
  v_user bigint;
  v_at timestamptz := now();
  v_fixed private.error_fixed;
  v_known boolean;
  v_back boolean;
begin
  if msg = '' then return; end if;
  begin
    if p_token is not null then
      perform private.token_role(p_token);
      v_who := coalesce(current_setting('app.actor', true), '');
      select user_id into v_user from private.admin_tokens
       where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
    end if;
  exception when others then v_who := '';
  end;
  -- Accept shared diagnostics only from authenticated sessions.
  if v_who = '' then return; end if;
  if p_report ->> 'at' ~ '^[0-9]{9,11}$' then
    v_at := least(now(), greatest(now() - interval '14 days',
                                  to_timestamp((p_report ->> 'at')::bigint)));
  end if;
  perform pg_advisory_xact_lock(157050401);
  fp := encode(extensions.digest(msg || '|' || left(stk, 600) || '|' || ver, 'sha256'), 'hex');
  v_grp := private.error_group(msg, stk);
  select * into v_fixed from private.error_fixed where grp = v_grp;
  select exists (select 1 from private.error_reports where grp = v_grp) into v_known;
  -- Seen in a version after the one it was fixed in, for the first time.
  v_back := v_fixed.grp is not null and v_at > v_fixed.at
    and private.version_number(ver) > private.version_number(v_fixed.version)
    and not exists (select 1 from private.error_reports
                     where grp = v_grp and last_seen > v_fixed.at
                       and private.version_number(app_version)
                           > private.version_number(v_fixed.version));
  update private.error_reports
    set count = error_reports.count + 1,
        last_seen = greatest(error_reports.last_seen, v_at),
        who = coalesce(nullif(v_who, ''), error_reports.who),
        context = case when ctx <> '' then ctx else error_reports.context end
    where fingerprint = fp;
  if not found then
    if (select count(*) from private.error_reports
        where who <> '' and first_seen > now() - interval '1 day') >= 300 then
      return;
    end if;
    insert into private.error_reports (fingerprint, message, stack, app_version,
                                       platform, who, context, source, grp,
                                       first_seen, last_seen)
    values (fp, msg, stk, ver, left(coalesce(p_report ->> 'platform', ''), 40),
            v_who, ctx, src, v_grp, v_at, v_at);
  end if;
  if v_user is not null then
    insert into private.error_people (grp, user_id, last) values (v_grp, v_user, v_at)
    on conflict (grp, user_id) do update
      set last = greatest(error_people.last, excluded.last);
  end if;
  -- New or back: the admins are told, of ten a day at most. (Not of the app
  -- having closed or stood still: a computer that is switched off looks the
  -- same.)
  if src not in ('ended', 'frozen') and (v_back or not v_known and v_fixed.grp is null)
     and (select count(distinct split_part(dedupe, ':', 2))
            from public.report_notifications
           where kind = 'app_error' and created_at > now() - interval '1 day') < 10 then
    perform private.tell_admins('app_error',
      case when v_back then 'A fixed problem is back in the app'
           else 'A new problem in the app' end,
      left(split_part(msg, ' · while ', 1), 200) || case when ver = '' then ''
        else ' (version ' || ver || ')' end,
      'app_error:' || v_grp || ':' || coalesce(v_fixed.version, ''));
  end if;
end $$;

-- The problems of the last 30 days, each once whatever the version.
create or replace function public.error_groups(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  return coalesce((
    select jsonb_agg(x.j order by x.last desc) from (
      select max(e.last_seen) as last, jsonb_build_object(
        'grp', e.grp,
        'message', (array_agg(e.message order by e.last_seen desc))[1],
        'source', (array_agg(e.source order by e.last_seen desc))[1],
        'stack', (array_agg(e.stack order by e.last_seen desc))[1],
        'context', (array_agg(e.context order by e.last_seen desc))[1],
        'count', sum(e.count),
        'first', min(e.first_seen), 'last', max(e.last_seen),
        'versions', to_jsonb(array(select v from unnest(array_agg(distinct e.app_version)) v
                       where v <> '' order by private.version_number(v) desc)),
        'platforms', to_jsonb(array_agg(distinct e.platform)),
        'people', greatest((select count(*) from private.error_people p where p.grp = e.grp), 1),
        'who', coalesce((select jsonb_agg(u.full_name order by p.last desc)
                  from private.error_people p
                  join private.app_users u on u.id = p.user_id where p.grp = e.grp),
                jsonb_build_array(max(e.who))),
        'fixed_at', f.at, 'fixed_by', f.by_name, 'fixed_version', f.version,
        'back', coalesce(bool_or(e.last_seen > f.at
          and private.version_number(e.app_version) > private.version_number(f.version)), false)) as j
      from private.error_reports e
      left join private.error_fixed f on f.grp = e.grp
     group by e.grp, f.grp, f.at, f.by_name, f.version
     order by 1 desc limit 200) x), '[]');
end $$;

create or replace function public.error_fix(p_token text, p_grp text, p_fixed boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.usage_admin(p_token);
  if not p_fixed then
    delete from private.error_fixed where grp = p_grp;
    return;
  end if;
  insert into private.error_fixed (grp, by_name, version)
  select e.grp, coalesce(current_setting('app.actor', true), ''), e.app_version
    from private.error_reports e where e.grp = p_grp
   order by private.version_number(e.app_version) desc limit 1
  on conflict (grp) do update set at = now(), by_name = excluded.by_name,
    version = excluded.version;
end $$;

-- ---- 5. Every night --------------------------------------------------------

-- As before, and the usage and what was fixed.
create or replace function private.housekeeping()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_errors int;
  v_runs int;
  v_news int;
  v_notes int;
  v_tokens int;
  v_jobs int;
  v_audit int;
  v_visits int;
begin
  delete from private.error_reports where last_seen < now() - interval '30 days';
  get diagnostics v_errors = row_count;
  delete from private.error_people p where not exists (
    select 1 from private.error_reports e where e.grp = p.grp);
  delete from private.error_fixed f where f.at < now() - interval '180 days'
    and not exists (select 1 from private.error_reports e where e.grp = f.grp);
  v_visits := private.usage_tidy();
  delete from cron.job_run_details where start_time < now() - interval '14 days';
  get diagnostics v_runs = row_count;
  delete from private.news_runs where started_at < now() - interval '60 days';
  get diagnostics v_news = row_count;
  -- Notifications someone has read, after 90 days (unread ones stay).
  delete from public.report_notifications
   where read_at is not null and created_at < now() - interval '90 days';
  get diagnostics v_notes = row_count;
  -- Sign-ins that ran out a week ago.
  delete from private.admin_tokens where expires_at < now() - interval '7 days';
  get diagnostics v_tokens = row_count;
  -- The figures an AI report was written from: the report itself is kept,
  -- the input copy only for 30 days.
  update private.ai_summary_jobs set input_snapshot = null
   where input_snapshot is not null
     and status not in ('queued', 'running')
     and created_at < now() - interval '30 days';
  get diagnostics v_jobs = row_count;
  -- Who changed what: one year.
  delete from private.audit_log where at < now() - interval '1 year';
  get diagnostics v_audit = row_count;
  return jsonb_build_object(
    'errors', v_errors, 'scheduler_runs', v_runs, 'news_runs', v_news,
    'read_notifications', v_notes, 'expired_sign_ins', v_tokens,
    'ai_inputs', v_jobs, 'audit', v_audit, 'visits', v_visits);
end $$;

-- ---- 6. Who may call what --------------------------------------------------

revoke all on function private.usage_admin(text), private.usage_today(),
  private.usage_role(bigint), private.usage_tidy(), private.housekeeping(),
  private.tell_admins(text, text, text, text), private.error_group(text, text),
  private.version_number(text) from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['usage_state(text)', 'usage_switch(text, boolean)',
    'usage_add(text, jsonb)', 'usage_overview(text, int, text, text)',
    'usage_visits(text, text, text, boolean)', 'usage_visit(text, bigint)',
    'app_note_add(text, text, text, text, text)', 'app_notes(text)',
    'app_note_done(text, bigint, boolean)', 'report_error(text, jsonb)',
    'error_groups(text)', 'error_fix(text, text, boolean)'] loop
    execute 'revoke all on function public.' || f || ' from public';
    execute 'grant execute on function public.' || f || ' to anon, authenticated';
  end loop;
end $$;
