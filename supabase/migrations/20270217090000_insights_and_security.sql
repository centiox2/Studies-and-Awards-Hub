-- Insights and security (4.0, docs/app-insights.md): who opened what, alerts
-- on anything unusual, the devices the app runs on, a check-up of how safe
-- things are, someone leaving, and a summary every Monday.
-- Safe to run again. All of it is for admins only.

-- ---- 1. What is kept ---------------------------------------------------------

-- Who opened a client's file or a table, or saved a list as a file: a year.
create table if not exists private.opened_log (
  id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users (id) on delete cascade,
  kind text not null check (kind in ('client', 'table', 'export')),
  -- The client's or the table's id; nothing for a file.
  what text not null default '',
  name text not null default '',
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  times int not null default 1,
  -- Lines in a file that was saved.
  lines int not null default 0,
  device text not null default ''
);
create index if not exists opened_log_last on private.opened_log (last_at desc);
create index if not exists opened_log_user on private.opened_log (user_id, kind, what, last_at desc);

-- Something unusual: a year.
create table if not exists private.security_events (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  kind text not null,
  user_id bigint references private.app_users (id) on delete set null,
  title text not null,
  body text not null default '',
  dedupe text unique,
  seen_at timestamptz,
  seen_by text not null default ''
);
create index if not exists security_events_at on private.security_events (at desc);
create index if not exists security_events_user on private.security_events (user_id);

-- How often someone fetched whole tables and files, by the hour: a week.
create table if not exists private.read_counts (
  user_id bigint not null references private.app_users (id) on delete cascade,
  hour timestamptz not null,
  kind text not null,
  n int not null default 0,
  primary key (user_id, hour, kind)
);

-- What each device is and how well the app runs on it; gone with the device.
create table if not exists private.device_facts (
  device_id bigint primary key references private.user_devices (id) on delete cascade,
  at timestamptz not null default now(),
  platform text not null default '',
  system text not null default '',
  model text not null default '',
  processor text not null default '',
  cores int, memory_mb int, screen text not null default '',
  version text not null default '',
  -- The app itself: how long it took to start, its memory now and at most,
  -- and frames in a thousand that came late.
  start_ms int, app_mb int, app_peak_mb int, late_frames int
);

create table if not exists private.week_summaries (
  week date primary key,
  made_at timestamptz not null default now(),
  body jsonb not null
);

alter table private.opened_log enable row level security;
alter table private.security_events enable row level security;
alter table private.read_counts enable row level security;
alter table private.device_facts enable row level security;
alter table private.week_summaries enable row level security;
revoke all on private.opened_log, private.security_events, private.read_counts,
  private.device_facts, private.week_summaries from public, anon, authenticated;

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('security_alert', 'Something unusual happens',
   'Admins: a new device, many wrong passwords, a very large export', true, null, 33),
  ('app_week', 'Last week in the app',
   'Admins, on Monday mornings', true, null, 34)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- ---- 2. Alerts -----------------------------------------------------------------

-- Writes down something unusual, once for each [p_dedupe], and tells the
-- admins. The one it is about isn't told that they are being watched, nor
-- of their own new device twice.
create or replace function private.security_event(
  p_kind text, p_user bigint, p_title text, p_body text, p_dedupe text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  insert into private.security_events (kind, user_id, title, body, dedupe)
    values (p_kind, p_user, left(p_title, 200), left(p_body, 400), p_dedupe)
  on conflict (dedupe) do nothing returning id into v_id;
  if v_id is null then return; end if;
  perform private.notify_open(a.id, 'security_alert', null, p_title, p_body,
           'sahub://page/appInsights', 'security:' || v_id || ':' || a.id)
    from private.app_users a
   where a.active and a.role = 'admin' and a.id is distinct from p_user;
end $$;

create or replace function private.person(p_user bigint)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select coalesce(nullif(btrim(full_name), ''), username)
                     from private.app_users where id = p_user), 'Someone') $$;

-- Signing in: a device nobody knew, and five wrong passwords in an hour.
create or replace function private.sign_in_log_look()
returns trigger language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if new.new_device then
    if tg_op = 'UPDATE' and old.new_device then return new; end if;
    perform private.security_event('new_device', new.user_id,
      private.person(new.user_id) || ' signed in on a new device',
      coalesce(new.device, 'Unknown device'), 'new-device:' || new.id);
  elsif tg_op = 'INSERT' and not new.ok then
    select count(*) into n from private.sign_in_log l
     where l.user_id = new.user_id and not l.ok and l.at > now() - interval '1 hour';
    if n >= 5 then
      perform private.security_event('wrong_passwords', new.user_id,
        'Many wrong passwords for ' || private.person(new.user_id),
        n || ' in the last hour. If it wasn’t them forgetting it, give them a new password.',
        'wrong-passwords:' || new.user_id || ':' || to_char(now(), 'YYYYMMDDHH24'));
    end if;
  end if;
  return new;
end $$;
drop trigger if exists sign_in_log_look on private.sign_in_log;
create trigger sign_in_log_look after insert or update of new_device on private.sign_in_log
  for each row execute function private.sign_in_log_look();

-- The password was right, but the authenticator's code wrong five times:
-- someone else may have the password.
create or replace function private.user_codes_look()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.locked_until is not null and new.locked_until is distinct from old.locked_until then
    perform private.security_event('wrong_codes', new.user_id,
      'Wrong codes for ' || private.person(new.user_id),
      'The password was right, the authenticator’s code wrong five times. Someone else may know the password: change it.',
      'wrong-codes:' || new.user_id || ':' || to_char(now(), 'YYYYMMDDHH24'));
  end if;
  return new;
end $$;
drop trigger if exists user_codes_look on private.user_codes;
create trigger user_codes_look after update of locked_until on private.user_codes
  for each row execute function private.user_codes_look();

-- A new admin.
create or replace function private.new_admin_look()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'admin' and new.active
     and (tg_op = 'INSERT' or old.role <> 'admin' or not old.active) then
    perform private.security_event('new_admin', new.id,
      private.person(new.id) || ' is an admin now',
      'Made by ' || coalesce(nullif(current_setting('app.actor', true), ''), 'someone')
        || '. Admins see and change everything.',
      'new-admin:' || new.id || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
  end if;
  return new;
end $$;
drop trigger if exists new_admin_look on private.app_users;
create trigger new_admin_look after insert or update of role, active on private.app_users
  for each row execute function private.new_admin_look();

-- ---- 3. How much is read --------------------------------------------------------

-- One more whole table or file fetched by someone: at [p_tell] in an hour the
-- admins hear of it, past [p_most] there is no more until the next. Far above
-- what working with the app takes; copying everything out runs into it.
create or replace function private.count_read(p_user bigint, p_kind text, p_tell int, p_most int)
returns void language plpgsql security definer set search_path = '' as $$
declare v_n int;
begin
  insert into private.read_counts as r (user_id, hour, kind, n)
    values (p_user, date_trunc('hour', now()), p_kind, 1)
  on conflict (user_id, hour, kind) do update set n = r.n + 1
  returning n into v_n;
  if v_n > p_most then
    raise exception 'too_much_read' using errcode = '54000';
  end if;
  if v_n = p_tell then
    perform private.security_event('much_read', p_user,
      private.person(p_user) || ' is fetching an unusual amount',
      v_n || case p_kind when 'table' then ' whole tables' else ' files' end
        || ' within an hour. It stops by itself at ' || p_most || '.',
      'much-read:' || p_kind || ':' || p_user || ':' || to_char(now(), 'YYYYMMDDHH24'));
  end if;
end $$;


create or replace function public.grid_read(
  p_token text, p_table bigint, p_since bigint default null, p_stamp text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
  g private.grid_versions;
  v_stamp text;
  v_since bigint;
begin
  -- Waits for a change being saved, so its version isn't skipped.
  select * into g from private.grid_versions where table_id = p_table for share;
  -- Airtable's changes are read while someone looks (grid_changes_next).
  -- After the version, as a copy takes them.
  update private.grid_imports i set seen_at = now()
    from (select x.table_id from private.grid_imports x
           where x.table_id = p_table
             and (x.seen_at is null or x.seen_at < now() - interval '30 seconds')
             for update skip locked) y
   where i.table_id = y.table_id;
  v_stamp := coalesce(g.schema_version, 0) || ':' || v_level;
  v_since := case when p_stamp = v_stamp and p_since <= g.version then p_since end;
  -- All of it, not only what changed: counted (private.count_read).
  if v_since is null then
    perform private.count_read(me, 'table', 150, 600);
  end if;
  return jsonb_build_object(
    'version', coalesce(g.version, 0), 'stamp', v_stamp, 'level', v_level,
    'full', v_since is null,
    'source', (select source from private.grid_tables where id = p_table),
    'fields', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name,
          'type', f.type, 'options', f.options, 'sensitive', f.sensitive)
          order by f.position, f.id)
        from private.grid_fields f
       where f.table_id = p_table and f.deleted_at is null
         and (v_level = 3 or not f.sensitive)), '[]'::jsonb),
    'views', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.name,
          'shared', w.user_id is null,
          'config', private.grid_view_visible(p_table, w.config, v_level))
          order by w.user_id is not null, w.position, lower(w.name), w.id)
        from private.grid_views w
       where w.table_id = p_table and (w.user_id is null or w.user_id = me)), '[]'::jsonb),
    'rows', coalesce((
      select jsonb_agg(private.grid_row_json(r, v_level) order by r.position, r.id)
        from private.grid_rows r
       where r.table_id = p_table and r.deleted_at is null
         and (v_since is null or r.version > v_since)), '[]'::jsonb),
    'gone', case when v_since is null then '[]'::jsonb else coalesce((
      select jsonb_agg(r.rec) from private.grid_rows r
       where r.table_id = p_table and r.deleted_at is not null
         and r.version > v_since), '[]'::jsonb) end);
end $$;

-- (Changed where it stands: file storage made it over in the same way.)
do $$
declare
  src text := pg_get_functiondef('public.report_file_get(text,bigint,boolean)'::regprocedure);
  here constant text := E'  return private.report_file_json(f)';
begin
  if position('count_read' in src) > 0 then return; end if;
  if position(here in src) = 0 then
    raise exception 'report_file_get is not as expected';
  end if;
  execute replace(src, here, E'  perform private.count_read(me, ''file'', 200, 800);\n' || here);
end $$;

-- ---- 4. Who opened what -----------------------------------------------------------

-- The app says what was opened. Names come from here, never from the app; the
-- same thing within an hour is one line.
create or replace function public.opened_note(
  p_token text, p_kind text, p_what text, p_lines int default 0)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_what text := left(coalesce(p_what, ''), 120);
  v_name text;
  v_id bigint;
  v_lines int := greatest(0, least(coalesce(p_lines, 0), 10000000));
  v_device text;
begin
  if p_kind = 'client' then
    select name into v_name from private.students
     where rec_id = v_what and private.may_see_student(me, rec_id);
  elsif p_kind = 'table' then
    if v_what !~ '^[0-9]{1,15}$' then return; end if;
    select name into v_name from private.grid_tables
     where id = v_what::bigint and private.grid_level(me, id) > 0;
  elsif p_kind = 'export' then
    -- (The file's own name, as it was suggested.)
    v_name := btrim(regexp_replace(v_what, '[[:cntrl:]]', '', 'g'));
    v_what := '';
  end if;
  if coalesce(v_name, '') = '' then return; end if;
  if (select count(*) from private.opened_log
       where user_id = me and last_at > now() - interval '1 day') >= 2000 then
    return;
  end if;
  update private.opened_log set last_at = now(), times = times + 1
   where id = (select id from private.opened_log
                where user_id = me and kind = p_kind and what = v_what
                  and name = left(v_name, 200) and lines = v_lines
                  and last_at > now() - interval '1 hour'
                order by last_at desc limit 1)
  returning id into v_id;
  if v_id is null then
    select device into v_device from private.admin_tokens
     where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
    insert into private.opened_log (user_id, kind, what, name, lines, device)
      values (me, p_kind, v_what, left(v_name, 200), v_lines, coalesce(v_device, ''))
    returning id into v_id;
  end if;
  if p_kind = 'export' and v_lines >= 1000 then
    perform private.security_event('large_export', me,
      private.person(me) || ' saved a very large list',
      '“' || left(v_name, 120) || '”, ' || v_lines || ' lines.', 'large-export:' || v_id);
  end if;
end $$;

-- The newest first, before [p_before]; of one person, of one kind, or with
-- [p_query] in the name.
create or replace function public.opened_list(
  p_token text, p_user bigint default null, p_kind text default null,
  p_query text default null, p_before timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_q text := lower(btrim(left(coalesce(p_query, ''), 80)));
begin
  perform private.need_admin(p_token);
  return jsonb_build_object(
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', private.person(u.id))
                                         order by lower(private.person(u.id)))
      from private.app_users u
     where exists (select 1 from private.opened_log o where o.user_id = u.id)), '[]'),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'who', private.person(x.user_id),
               'user_id', x.user_id, 'kind', x.kind, 'what', x.what, 'name', x.name,
               'first', x.first_at, 'last', x.last_at, 'times', x.times,
               'lines', x.lines, 'device', x.device) order by x.last_at desc, x.id desc)
        from (select * from private.opened_log o
               where (p_user is null or o.user_id = p_user)
                 and (p_kind is null or o.kind = p_kind)
                 and (v_q = '' or strpos(lower(o.name), v_q) > 0)
                 and (p_before is null or o.last_at < p_before)
               order by o.last_at desc, o.id desc limit 60) x), '[]'));
end $$;

-- ---- 5. Devices -------------------------------------------------------------------

-- A short text, or a whole number that can be, out of what an app sent.
create or replace function private.fact_text(p jsonb, p_key text, p_long int)
returns text language sql immutable set search_path = '' as $$
  select left(btrim(regexp_replace(coalesce(p ->> p_key, ''), '[^[:alnum:] .,()@+/_:×·-]', '', 'g')), p_long) $$;
create or replace function private.fact_number(p jsonb, p_key text, p_most int)
returns int language sql immutable set search_path = '' as $$
  select case when p ->> p_key ~ '^[0-9]{1,9}$' then least((p ->> p_key)::int, p_most) end $$;

-- What the app says of the device it is on. Only for one that is known.
create or replace function public.device_facts(p_token text, p_facts jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_device bigint;
  f jsonb := case when jsonb_typeof(p_facts) = 'object' then p_facts else '{}' end;
begin
  select id into v_device from private.user_devices
   where user_id = me and device_hash = private.request_device();
  if v_device is null then return; end if;
  insert into private.device_facts as d
      (device_id, platform, system, model, processor, cores, memory_mb, screen,
       version, start_ms, app_mb, app_peak_mb, late_frames)
    select v_device, private.fact_text(f, 'platform', 20), private.fact_text(f, 'system', 80),
           private.fact_text(f, 'model', 80), private.fact_text(f, 'processor', 80),
           private.fact_number(f, 'cores', 1024), private.fact_number(f, 'memory_mb', 16777216),
           private.fact_text(f, 'screen', 40), private.fact_text(f, 'version', 20),
           private.fact_number(f, 'start_ms', 600000), private.fact_number(f, 'app_mb', 1048576),
           private.fact_number(f, 'app_peak_mb', 1048576), private.fact_number(f, 'late_frames', 1000)
  on conflict (device_id) do update set at = now(), platform = excluded.platform,
    system = excluded.system, model = excluded.model, processor = excluded.processor,
    cores = excluded.cores, memory_mb = excluded.memory_mb, screen = excluded.screen,
    version = excluded.version, start_ms = coalesce(excluded.start_ms, d.start_ms),
    app_mb = excluded.app_mb, app_peak_mb = excluded.app_peak_mb,
    late_frames = coalesce(excluded.late_frames, d.late_frames);
end $$;

-- Every device someone is or was signed in on, the newest seen first.
create or replace function public.devices_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.need_admin(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', d.id, 'who', private.person(d.user_id),
             'user_id', d.user_id, 'name', d.name, 'state', d.state,
             'first', d.first_seen, 'last', greatest(d.last_seen, t.seen),
             'signed_in', t.seen is not null, 'facts_at', f.at,
             'platform', f.platform, 'system', f.system, 'model', f.model,
             'processor', f.processor, 'cores', f.cores, 'memory_mb', f.memory_mb,
             'screen', f.screen, 'version', f.version, 'start_ms', f.start_ms,
             'app_mb', f.app_mb, 'app_peak_mb', f.app_peak_mb,
             'late_frames', f.late_frames)
             order by greatest(d.last_seen, t.seen) desc, d.id)
      from private.user_devices d
      join private.app_users u on u.id = d.user_id and u.active
      left join private.device_facts f on f.device_id = d.id
      left join lateral (select max(coalesce(k.last_seen, k.created_at)) as seen
                           from private.admin_tokens k
                          where k.user_id = d.user_id and k.device_hash = d.device_hash
                            and k.expires_at > now()) t on true), '[]');
end $$;

-- ---- 6. The check-up --------------------------------------------------------------

-- Each line: key, state (good, look, bad) and what it counted. The app has
-- the words.
create or replace function private.security_checkup()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  r private.sign_in_rules;
  v jsonb := '[]';
  n int;
  v_all int;
  v_names jsonb;
  v_audit jsonb;
  v_at timestamptz;
begin
  select * into r from private.sign_in_rules where id = 1;

  -- Admins and their authenticator.
  select count(*), count(*) filter (where c.on_at is null),
         coalesce(jsonb_agg(private.person(u.id) order by u.id) filter (where c.on_at is null), '[]')
    into v_all, n, v_names
    from private.app_users u left join private.user_codes c on c.user_id = u.id
   where u.active and u.role = 'admin';
  v := v || jsonb_build_object('key', 'authenticator', 'n', n, 'of', v_all, 'names', v_names,
    'state', case when n = 0 then 'good' else 'bad' end);
  v := v || jsonb_build_object('key', 'authenticator_rule',
    'state', case when r.admins_need_code then 'good' else 'look' end);
  select count(*), coalesce(jsonb_agg(private.person(c.user_id)), '[]') into n, v_names
    from private.user_codes c join private.app_users u on u.id = c.user_id and u.active
   where c.on_at is not null and cardinality(c.recovery) < 3;
  v := v || jsonb_build_object('key', 'recovery', 'n', n, 'names', v_names,
    'state', case when n = 0 then 'good' else 'look' end);
  -- One admin: nobody to help when they are locked out. Many: too many keys.
  v := v || jsonb_build_object('key', 'admins', 'n', v_all,
    'state', case when v_all between 2 and 4 then 'good' else 'look' end);

  v := v || jsonb_build_object('key', 'new_devices',
    'state', case when r.approve_devices then 'good' else 'look' end,
    'n', (select count(*) from private.user_devices d join private.app_users u on u.id = d.user_id
           where u.active and d.state = 'waiting'));
  v := v || jsonb_build_object('key', 'oldest_version', 'version', r.min_version,
    'state', case when r.min_version <> '' then 'good' else 'look' end);

  select count(*), coalesce(jsonb_agg(private.person(u.id) order by u.id), '[]') into n, v_names
    from private.app_users u where u.active and u.must_change;
  v := v || jsonb_build_object('key', 'given_passwords', 'n', n, 'names', v_names,
    'state', case when n = 0 then 'good' else 'look' end);
  select count(*), coalesce(jsonb_agg(private.person(u.id) order by u.id), '[]') into n, v_names
    from private.app_users u
   where u.active and not u.must_change
     and coalesce(u.last_sign_in, u.created_at) < now() - interval '60 days'
     and not exists (select 1 from private.admin_tokens t
                      where t.user_id = u.id and t.expires_at > now());
  v := v || jsonb_build_object('key', 'unused', 'n', n, 'names', v_names,
    'state', case when n = 0 then 'good' else 'look' end);

  -- Columns whose name says they hold something private, open to everyone
  -- who sees the table.
  select count(*), coalesce(jsonb_agg(x.t || ' › ' || x.f) filter (where x.i <= 12), '[]')
    into n, v_names
    from (select g.name as t, f.name as f, row_number() over (order by g.position, f.position) as i
            from private.grid_fields f join private.grid_tables g on g.id = f.table_id
           where f.deleted_at is null and g.archived_at is null and g.practice_of is null
             and not f.sensitive
             and f.name ~* '(passport|national id|\mid (no|number)|\mpassword|\mpin\M|bank|account (no|number)|\miban|salary|medical|date of birth|\mdob\M|birth ?date)') x;
  v := v || jsonb_build_object('key', 'private_columns', 'n', n, 'names', v_names,
    'state', case when n = 0 then 'good' else 'look' end);

  v_audit := private.audit_check();
  v := v || jsonb_build_object('key', 'activity_log',
    'state', case when (v_audit->>'ok')::boolean then 'good' else 'bad' end,
    'at', v_audit->'sealed_to');
  select max(at) into v_at from private.backup_runs where ok;
  v := v || jsonb_build_object('key', 'backup', 'at', v_at,
    'state', case when v_at is null then 'bad'
                  when v_at < now() - interval '26 hours' then 'bad' else 'good' end);
  return v;
end $$;

create or replace function public.security_overview(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.need_admin(p_token);
  return jsonb_build_object(
    'checks', private.security_checkup(),
    'unseen', (select count(*) from private.security_events where seen_at is null),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('id', e.id, 'at', e.at, 'kind', e.kind,
               'user_id', e.user_id, 'title', e.title, 'body', e.body,
               'seen', e.seen_at is not null, 'seen_by', e.seen_by) order by e.at desc, e.id desc)
        from (select * from private.security_events order by at desc, id desc limit 60) e), '[]'));
end $$;

-- Only how many there are, for the page's tabs.
create or replace function public.security_unseen(p_token text)
returns int language plpgsql security definer set search_path = '' as $$
begin
  perform private.need_admin(p_token);
  return (select count(*) from private.security_events where seen_at is null);
end $$;

-- Looked at: one, or all up to the newest the admin saw.
create or replace function public.security_seen(p_token text, p_id bigint, p_all boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.need_admin(p_token);
begin
  update private.security_events set seen_at = now(), seen_by = private.person(me)
   where seen_at is null and (id = p_id or (p_all and id <= p_id));
end $$;

-- ---- 7. Someone leaves --------------------------------------------------------------

insert into private.confirm_actions (name) values ('admin_leaver') on conflict do nothing;

-- Ends everything someone is signed in with, at once. Nothing of theirs is
-- deleted; handing their work over is a step of its own (hand_over_do).
create or replace function public.admin_leaver(p_token text, p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.need_admin(p_token);
  v_ins int;
  v_devices int;
  v_name text;
begin
  if p_user = me then
    raise exception 'own_account' using errcode = '42501';
  end if;
  update private.app_users set active = false, updated_at = now()
   where id = p_user returning private.person(id) into v_name;
  if v_name is null then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  delete from private.admin_tokens where user_id = p_user;
  get diagnostics v_ins = row_count;
  -- (Coming back later, each is a new device again.)
  delete from private.user_devices where user_id = p_user;
  get diagnostics v_devices = row_count;
  delete from private.push_devices where user_id = p_user;
  delete from private.user_codes where user_id = p_user;
  insert into private.security_events (kind, user_id, title, body)
    values ('left', p_user, v_name || ' was shut out',
            'By ' || private.person(me) || ', as someone who leaves.');
  return jsonb_build_object('sign_ins', v_ins, 'devices', v_devices);
end $$;

-- ---- 8. More of the figures --------------------------------------------------------

-- What the page shows beside usage_overview: by role, kind of device and
-- version, on how many days people come, and how many are in it now.
create or replace function public.usage_more(
  p_token text, p_days int default 30, p_role text default null,
  p_platform text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_days int := least(greatest(coalesce(p_days, 30), 1), 180);
  v_from date := private.usage_today() - v_days + 1;
begin
  perform private.usage_admin(p_token);
  return (
  with d as materialized (
    select * from private.usage_daily u
     where u.day >= v_from and u.kind in ('open', 'page')
       and (p_role is null or u.role = p_role)
       and (p_platform is null or u.platform = p_platform))
  select jsonb_build_object(
    'now', (select count(*) from private.usage_sessions s
             where s.last > now() - interval '5 minutes'
               and (p_role is null or s.role = p_role)
               and (p_platform is null or s.platform = p_platform)),
    -- [name, people, opens, seconds]
    'roles', (select coalesce(jsonb_agg(jsonb_build_array(role, who, n, s) order by s desc, role), '[]')
      from (select role, count(distinct who) filter (where who <> '') as who,
                   coalesce(sum(uses) filter (where kind = 'open'), 0) as n,
                   coalesce(sum(seconds) filter (where kind = 'page'), 0) as s
              from d group by role) x),
    'platforms', (select coalesce(jsonb_agg(jsonb_build_array(platform, who, n, s) order by s desc, platform), '[]')
      from (select platform, count(distinct who) filter (where who <> '') as who,
                   coalesce(sum(uses) filter (where kind = 'open'), 0) as n,
                   coalesce(sum(seconds) filter (where kind = 'page'), 0) as s
              from d group by platform) x),
    -- [version, visits], the last 30 days at most.
    'versions', (select coalesce(jsonb_agg(jsonb_build_array(version, n)
                          order by private.version_rank(version) desc nulls last, version), '[]')
      from (select s.version, count(*) as n from private.usage_sessions s
             where s.started >= v_from and s.version <> ''
               and (p_role is null or s.role = p_role)
               and (p_platform is null or s.platform = p_platform)
             group by s.version) x),
    -- [days somebody came, how many people]: in the last 30 at most, as who
    -- is not known longer than that.
    'regular', (select coalesce(jsonb_agg(jsonb_build_array(days, n) order by days), '[]')
      from (select days, count(*) as n from (
              select who, count(distinct day) as days from d where who <> ''
                 and day > private.usage_today() - 30 group by who) y
             group by days) x)));
end $$;

-- ---- 9. Every Monday --------------------------------------------------------------------

-- The week that ended on Sunday, in figures.
create or replace function private.week_body(p_week date)
returns jsonb language sql stable security definer set search_path = '' as $$
  with u as (
    select day >= p_week as now_, kind, who, uses, seconds from private.usage_daily
     where day >= p_week - 7 and day < p_week + 7)
  select jsonb_build_object(
    'people', (select count(distinct who) from u where now_ and who <> ''),
    'people_before', (select count(distinct who) from u where not now_ and who <> ''),
    'opens', (select coalesce(sum(uses), 0) from u where now_ and kind = 'open'),
    'opens_before', (select coalesce(sum(uses), 0) from u where not now_ and kind = 'open'),
    'seconds', (select coalesce(sum(seconds), 0) from u where now_ and kind = 'page'),
    'seconds_before', (select coalesce(sum(seconds), 0) from u where not now_ and kind = 'page'),
    -- The errors most people met, and where the app stood still.
    'errors', coalesce((select jsonb_agg(jsonb_build_object('message', x.m, 'people', x.p, 'grp', x.grp) order by x.p desc, x.m)
      from (select e.grp, left(split_part(min(e.message), ' · while ', 1), 160) as m,
                   greatest(1, (select count(*) from private.error_people p
                                 where p.grp = e.grp and p.last >= p_week)) as p
              from private.error_reports e
             where e.last_seen >= p_week and e.last_seen < p_week + 7
               and e.source not in ('ended', 'frozen')
               and not exists (select 1 from private.error_fixed f
                                where f.grp = e.grp and f.at >= e.last_seen)
             group by e.grp order by 3 desc, 2 limit 3) x), '[]'),
    'new_errors', (select count(distinct e.grp) from private.error_reports e
      where e.source not in ('ended', 'frozen') and e.first_seen >= p_week and e.first_seen < p_week + 7
        and not exists (select 1 from private.error_reports o where o.grp = e.grp and o.first_seen < p_week)),
    'frozen', (select count(distinct e.grp) from private.error_reports e
      where e.source = 'frozen' and e.last_seen >= p_week and e.last_seen < p_week + 7),
    -- The devices the app is slowest on.
    'devices', coalesce((select jsonb_agg(jsonb_build_object('who', x.who, 'name', x.name,
               'start_ms', x.start_ms, 'late_frames', x.late_frames, 'memory_mb', x.memory_mb) order by x.bad desc, x.who)
      from (select private.person(d.user_id) as who, d.name, f.start_ms, f.late_frames, f.memory_mb,
                   coalesce(f.start_ms, 0) / 1000.0 + coalesce(f.late_frames, 0) / 10.0 as bad
              from private.device_facts f join private.user_devices d on d.id = f.device_id
              join private.app_users a on a.id = d.user_id and a.active
             where f.at >= p_week and (f.start_ms > 6000 or f.late_frames > 50)
             order by 6 desc limit 3) x), '[]'),
    'alerts', (select count(*) from private.security_events s
      where s.kind <> 'left' and s.at >= p_week and s.at < p_week + 7),
    'checks', (select count(*) from jsonb_array_elements(private.security_checkup()) c
      where c->>'state' <> 'good')) $$;

create or replace function private.week_summary_run()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_week date := date_trunc('week', private.usage_today())::date - 7;
  b jsonb := private.week_body(v_week);
  v_errors int := (b->>'new_errors')::int;
  v_alerts int := (b->>'alerts')::int;
begin
  insert into private.week_summaries (week, body) values (v_week, b)
  on conflict (week) do update set body = excluded.body, made_at = now();
  perform private.tell_admins('app_week', 'Last week in the app',
    concat_ws(' · ',
      case when (b->>'people')::int > 0 then b->>'people'
        || case when (b->>'people')::int = 1 then ' person used it' else ' people used it' end end,
      case v_errors when 0 then 'no new problems' when 1 then '1 new problem'
        else v_errors || ' new problems' end,
      case v_alerts when 0 then 'no security alerts' when 1 then '1 security alert'
        else v_alerts || ' security alerts' end),
    'app-week:' || v_week);
end $$;

create or replace function public.week_summaries(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.need_admin(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object('week', w.week, 'made_at', w.made_at, 'body', w.body)
                                    order by w.week desc)
    from (select * from private.week_summaries order by week desc limit 12) w), '[]');
end $$;

-- ---- 10. Kept only so long ----------------------------------------------------------------

create or replace function private.insights_tidy()
returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from private.opened_log where last_at < now() - interval '1 year';
  delete from private.security_events where at < now() - interval '1 year';
  delete from private.week_summaries where week < current_date - 366;
  delete from private.read_counts where hour < now() - interval '7 days';
end $$;

do $$ begin
  -- (Nairobi is three hours ahead: 8 in the morning there.)
  perform cron.schedule('insights-week', '0 5 * * 1', 'select private.week_summary_run()');
  perform cron.schedule('insights-tidy', '35 0 * * *', 'select private.insights_tidy()');
end $$;

-- ---- 11. Who may call what --------------------------------------------------------------------

revoke all on all functions in schema private from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array[
    'public.opened_note(text, text, text, int)',
    'public.opened_list(text, bigint, text, text, timestamptz)',
    'public.device_facts(text, jsonb)', 'public.devices_list(text)',
    'public.security_overview(text)', 'public.security_unseen(text)',
    'public.security_seen(text, bigint, boolean)', 'public.admin_leaver(text, bigint)',
    'public.usage_more(text, int, text, text)', 'public.week_summaries(text)']
  loop
    execute 'revoke all on function ' || f || ' from public';
    execute 'grant execute on function ' || f || ' to anon, authenticated';
  end loop;
end $$;
