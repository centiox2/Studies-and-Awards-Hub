-- Tables in the app (docs/tables.md): general tables that take over from
-- Airtable's, each with its own columns, records, history and access.
--
-- * private.grid_tables / grid_fields / grid_rows: the tables, their
--   columns and their records. A record's cells are JSON by column id;
--   an empty cell isn't kept.
-- * private.grid_versions: a number per table that goes up with every
--   change, taken under a lock, so an app asks only for what's newer and
--   never misses a change that was saved out of order.
-- * private.grid_history: every change to a record, with the cells
--   before and after.
-- * private.grid_access: who may see (1), edit (2) or manage (3) a table:
--   a person, a role, a department or everyone. Nobody else sees that the
--   table exists. Admins manage them all; directors change nothing.
-- * private.grid_views: saved views, one's own or shared.
-- * Sensitive columns are left out of everything sent to people who don't
--   manage the table.
-- * A table Airtable is still in charge of (source 'airtable') can't be
--   changed here.
-- Safe to run again.

-- ---- 1. What is kept -------------------------------------------------------

create table if not exists private.grid_tables (
  id bigint generated always as identity primary key,
  name text not null check (length(trim(name)) between 1 and 80),
  grp text not null default '' check (length(grp) <= 60),
  icon text not null default '' check (length(icon) <= 40),
  position int not null default 0,
  source text not null default 'app' check (source in ('airtable', 'app')),
  airtable_id text unique,
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists private.grid_versions (
  table_id bigint primary key references private.grid_tables (id) on delete cascade,
  version bigint not null default 1,
  -- Goes up when the columns do: the app then reads the table afresh.
  schema_version bigint not null default 1
);

create table if not exists private.grid_fields (
  id bigint generated always as identity primary key,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 200),
  type text not null check (type in ('text', 'long_text', 'number', 'money',
    'date', 'datetime', 'checkbox', 'choice', 'choices', 'email', 'phone',
    'people', 'files', 'links')),
  -- choices: [{id, name, color, gone}]; money: currency; links: table.
  options jsonb not null default '{}'::jsonb
    check (jsonb_typeof(options) = 'object' and length(options::text) <= 200000),
  position int not null default 0,
  sensitive boolean not null default false,
  airtable_id text,
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (table_id, airtable_id)
);
create index if not exists grid_fields_table_idx on private.grid_fields (table_id);

create table if not exists private.grid_rows (
  id bigint generated always as identity primary key,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  -- An Airtable record keeps its id; a new one gets one of the same shape.
  rec text not null check (rec ~ '^rec[A-Za-z0-9]{14}$'),
  cells jsonb not null default '{}'::jsonb check (jsonb_typeof(cells) = 'object'),
  position double precision not null default 0,
  version bigint not null,
  created_at timestamptz not null default now(),
  created_by bigint references private.app_users (id) on delete set null,
  updated_at timestamptz not null default now(),
  updated_by bigint references private.app_users (id) on delete set null,
  deleted_at timestamptz,
  unique (table_id, rec)
);
create index if not exists grid_rows_version_idx
  on private.grid_rows (table_id, version);

create table if not exists private.grid_history (
  id bigint generated always as identity primary key,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  rec text not null,
  action text not null check (action in ('added', 'changed', 'deleted', 'restored')),
  user_id bigint references private.app_users (id) on delete set null,
  who text not null default '',
  at timestamptz not null default now(),
  -- Only the cells that changed.
  before jsonb not null default '{}'::jsonb,
  after jsonb not null default '{}'::jsonb
);
create index if not exists grid_history_rec_idx
  on private.grid_history (table_id, rec, id desc);

create table if not exists private.grid_access (
  id bigint generated always as identity primary key,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  user_id bigint references private.app_users (id) on delete cascade,
  role_id bigint references private.account_roles (id) on delete cascade,
  department_id bigint references public.departments (id) on delete cascade,
  everyone boolean not null default false,
  level smallint not null check (level between 1 and 3),
  check (num_nonnulls(user_id, role_id, department_id, nullif(everyone, false)) = 1)
);
create index if not exists grid_access_table_idx on private.grid_access (table_id);
create index if not exists grid_access_user_idx on private.grid_access (user_id);
create index if not exists grid_access_role_idx on private.grid_access (role_id);
create index if not exists grid_access_department_idx on private.grid_access (department_id);

create table if not exists private.grid_views (
  id bigint generated always as identity primary key,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  -- Null: shared with everyone who sees the table.
  user_id bigint references private.app_users (id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 80),
  config jsonb not null default '{}'::jsonb
    check (jsonb_typeof(config) = 'object' and length(config::text) <= 20000),
  position int not null default 0,
  updated_at timestamptz not null default now()
);
create index if not exists grid_views_table_idx on private.grid_views (table_id);
create index if not exists grid_views_user_idx on private.grid_views (user_id);

do $$
declare t text;
begin
  foreach t in array array['grid_tables', 'grid_versions', 'grid_fields',
    'grid_rows', 'grid_history', 'grid_access', 'grid_views'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated', t);
  end loop;
  -- The activity log notes tables, columns and access; records have their
  -- own history.
  foreach t in array array['grid_tables', 'grid_fields', 'grid_access'] loop
    execute format('drop trigger if exists audit_row on private.%I', t);
    execute format('create trigger audit_row after insert or update or delete on private.%I
                    for each row execute function private.audit_row()', t);
  end loop;
end $$;

-- ---- 2. Who may do what ----------------------------------------------------

-- What [p_user] may do with [p_table]: 0 nothing, 1 see, 2 edit, 3 manage.
create or replace function private.grid_level(p_user bigint, p_table bigint)
returns int language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case
      when u.role = 'admin' then 3
      -- A director sees, and changes nothing, whatever they were given.
      -- (least() skips a null: without the check they'd see every table.)
      when u.role = 'director' and a.level is not null then 1
      else a.level end
    from private.app_users u
    left join lateral (
      select max(g.level)::int as level from private.grid_access g
       where g.table_id = p_table
         and (g.everyone or g.user_id = u.id or g.role_id = u.role_id
              or g.department_id = u.department_id)) a on true
    where u.id = p_user and u.active), 0);
$$;

-- Refuses unless [p_user] has at least [p_level]. A table someone may not
-- see answers as one that doesn't exist.
create or replace function private.grid_require(
  p_user bigint, p_table bigint, p_level int)
returns int language plpgsql stable security definer set search_path = '' as $$
declare v int := private.grid_level(p_user, p_table);
begin
  if v = 0 or not exists (select 1 from private.grid_tables
       where id = p_table and (archived_at is null or v = 3)) then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
  if v < p_level then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return v;
end $$;

create or replace function private.grid_require_admin(p_user bigint)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.app_users
                  where id = p_user and active and role = 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;

-- ---- 3. Helpers ------------------------------------------------------------

-- The table's next version. Holds the table's lock until the change is
-- saved, so versions are seen in the order they were given.
create or replace function private.grid_bump(p_table bigint, p_schema boolean default false)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v bigint;
begin
  insert into private.grid_versions as g (table_id) values (p_table)
    on conflict (table_id) do update
      set version = g.version + 1,
          schema_version = g.schema_version + p_schema::int
    returning version into v;
  return v;
end $$;

-- [p] as it's kept in a cell of column [f]; null for an empty one. Refuses
-- what doesn't fit the column.
create or replace function private.grid_clean(f private.grid_fields, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_type text := jsonb_typeof(p);
  v_text text;
  v_out jsonb;
  v_max int;
begin
  if p is null or v_type = 'null' then return null; end if;
  if f.type in ('text', 'long_text', 'email', 'phone') then
    if v_type <> 'string' then raise exception 'bad_value' using errcode = '22023'; end if;
    v_text := p #>> '{}';
    if trim(v_text) = '' then return null; end if;
    v_max := case f.type when 'long_text' then 100000 when 'text' then 10000 else 320 end;
    if length(v_text) > v_max then raise exception 'too_long' using errcode = '22023'; end if;
    return p;
  elsif f.type in ('number', 'money') then
    if v_type <> 'number' then raise exception 'bad_value' using errcode = '22023'; end if;
    return p;
  elsif f.type = 'checkbox' then
    if v_type <> 'boolean' then raise exception 'bad_value' using errcode = '22023'; end if;
    return case when p = 'true'::jsonb then p end;
  elsif f.type in ('date', 'datetime') then
    v_text := p #>> '{}';
    if v_type <> 'string' or v_text !~ '^\d{4}-\d{2}-\d{2}' then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    begin
      if f.type = 'date' then
        if length(v_text) <> 10 then raise exception 'bad_value'; end if;
        return to_jsonb(to_char(v_text::date, 'YYYY-MM-DD'));
      end if;
      -- A time needs its zone, or it would mean another moment elsewhere.
      if v_text !~ '(Z|[+-]\d{2}:?\d{2})$' then raise exception 'bad_value'; end if;
      return to_jsonb(to_char(v_text::timestamptz at time zone 'UTC',
                              'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
    exception when others then
      raise exception 'bad_value' using errcode = '22023';
    end;
  elsif f.type = 'choice' then
    if v_type <> 'string' or not exists (
         select 1 from jsonb_array_elements(coalesce(f.options->'choices', '[]')) c
          where c->'id' = p) then
      raise exception 'unknown_choice' using errcode = '22023';
    end if;
    return p;
  elsif f.type in ('choices', 'people', 'links') then
    if v_type <> 'array' or jsonb_array_length(p) > 500 then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    -- Each once, in the order given.
    select jsonb_agg(e order by n) into v_out
      from (select e, min(n) n from jsonb_array_elements(p) with ordinality x(e, n)
             group by e) y;
    if v_out is null then return null; end if;
    if f.type = 'choices' and exists (
         select 1 from jsonb_array_elements(v_out) e where not exists (
           select 1 from jsonb_array_elements(coalesce(f.options->'choices', '[]')) c
            where c->'id' = e)) then
      raise exception 'unknown_choice' using errcode = '22023';
    elsif f.type = 'people' and exists (
         select 1 from jsonb_array_elements(v_out) e
          where jsonb_typeof(e) <> 'number' or not exists (
            select 1 from private.app_users u where to_jsonb(u.id) = e)) then
      raise exception 'unknown_person' using errcode = '22023';
    elsif f.type = 'links' and exists (
         select 1 from jsonb_array_elements(v_out) e where not exists (
           select 1 from private.grid_rows r
            where to_jsonb(r.table_id) = f.options->'table'
              and to_jsonb(r.rec) = e)) then
      raise exception 'unknown_record' using errcode = '22023';
    end if;
    return v_out;
  end if;
  -- Files are added and taken off by their own calls.
  raise exception 'read_only' using errcode = '22023';
end $$;

-- [p_cells] without what [p_level] may not see.
create or replace function private.grid_visible(p_table bigint, p_cells jsonb, p_level int)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(c.k, c.v), '{}'::jsonb)
    from jsonb_each(p_cells) c(k, v)
    join private.grid_fields f on f.table_id = p_table and f.id::text = c.k
   where f.deleted_at is null and (p_level = 3 or not f.sensitive);
$$;

create or replace function private.grid_row_json(r private.grid_rows, p_level int)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('rec', r.rec, 'v', r.version, 'pos', r.position,
    'cells', private.grid_visible(r.table_id, r.cells, p_level),
    'created_at', r.created_at, 'updated_at', r.updated_at,
    'updated_by', r.updated_by);
$$;

create or replace function private.grid_note(
  p_table bigint, p_rec text, p_action text, p_user bigint,
  p_before jsonb default '{}', p_after jsonb default '{}')
returns void language sql security definer set search_path = '' as $$
  insert into private.grid_history (table_id, rec, action, user_id, who, before, after)
  values (p_table, p_rec, p_action, p_user,
          coalesce((select coalesce(full_name, username) from private.app_users
                     where id = p_user), 'Airtable'),
          coalesce(p_before, '{}'), coalesce(p_after, '{}'));
$$;

-- The table's lock, and whether it can be changed here.
create or replace function private.grid_open(p_table bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if (select source from private.grid_tables where id = p_table for share)
       is distinct from 'app' then
    raise exception 'table_read_only' using errcode = '22023';
  end if;
end $$;

-- ---- 4. Reading ------------------------------------------------------------

-- The tables the caller may see (none: the app shows no Tables page).
create or replace function public.grid_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'group', t.grp, 'icon', t.icon,
        'source', t.source, 'level', l.level, 'archived', t.archived_at is not null,
        'records', (select count(*) from private.grid_rows r
                     where r.table_id = t.id and r.deleted_at is null))
      order by t.position, lower(t.name), t.id)
    from private.grid_tables t
    cross join lateral (select private.grid_level(me, t.id) as level) l
    where l.level > 0 and (t.archived_at is null or l.level = 3)), '[]'::jsonb);
end $$;

-- A table's columns, saved views and records. With [p_since] (the version
-- the app has) and its [p_stamp], only what changed since; the stamp
-- changes with the columns or the caller's access, and then it's all sent.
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
  v_stamp := coalesce(g.schema_version, 0) || ':' || v_level;
  v_since := case when p_stamp = v_stamp and p_since <= g.version then p_since end;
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
          'shared', w.user_id is null, 'config', w.config)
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

-- A record's history, newest first (200 at most).
create or replace function public.grid_record_history(
  p_token text, p_table bigint, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', x.id, 'action', x.action,
        'who', x.who, 'user_id', x.user_id, 'at', x.at,
        'before', x.b, 'after', x.a) order by x.id desc)
      from (select h.*, private.grid_visible(p_table, h.before, v_level) b,
                   private.grid_visible(p_table, h.after, v_level) a
              from private.grid_history h
             where h.table_id = p_table and h.rec = p_rec
             order by h.id desc limit 200) x
     -- A change only to columns the caller can't see isn't mentioned.
     where x.action <> 'changed' or x.a <> '{}' or x.b <> '{}'), '[]'::jsonb);
end $$;

-- Deleted records, newest first (200 at most), to put back.
create or replace function public.grid_deleted(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
begin
  return coalesce((
    select jsonb_agg(private.grid_row_json(r, v_level)
                     || jsonb_build_object('deleted_at', r.deleted_at)
                     order by r.deleted_at desc, r.id desc)
      from (select * from private.grid_rows
             where table_id = p_table and deleted_at is not null
             order by deleted_at desc, id desc limit 200) r), '[]'::jsonb);
end $$;

-- ---- 5. Changing records ---------------------------------------------------

-- Changes cells: [p_changes] is {column id: {from, to}}, from being what
-- the person saw. A cell someone changed meanwhile is left alone and
-- listed in 'conflicts' with what it holds now; the others are saved.
create or replace function public.grid_save(
  p_token text, p_table bigint, p_rec text, p_changes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
  r private.grid_rows;
  f private.grid_fields;
  k text;
  c jsonb;
  v_now jsonb;
  v_to jsonb;
  v_cells jsonb;
  v_before jsonb := '{}';
  v_after jsonb := '{}';
  v_conflicts jsonb := '{}';
begin
  if jsonb_typeof(p_changes) is distinct from 'object' then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.grid_open(p_table);
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec for update;
  if r.id is null or r.deleted_at is not null then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
  v_cells := r.cells;
  for k, c in select * from jsonb_each(p_changes) loop
    select * into f from private.grid_fields
     where table_id = p_table and id::text = k and deleted_at is null
       and (v_level = 3 or not sensitive);
    if f.id is null then
      raise exception 'unknown_column' using errcode = '22023';
    end if;
    v_now := r.cells->k;
    v_to := private.grid_clean(f, c->'to');
    continue when v_now is not distinct from v_to;
    -- An unticked box is an empty cell.
    if v_now is distinct from nullif(nullif(c->'from', 'null'), 'false') then
      v_conflicts := v_conflicts || jsonb_build_object(k, v_now);
      continue;
    end if;
    v_before := v_before || jsonb_strip_nulls(jsonb_build_object(k, v_now));
    v_after := v_after || jsonb_strip_nulls(jsonb_build_object(k, v_to));
    v_cells := case when v_to is null then v_cells - k
                    else v_cells || jsonb_build_object(k, v_to) end;
  end loop;
  if v_cells <> r.cells then
    if length(v_cells::text) > 1000000 then
      raise exception 'too_long' using errcode = '22023';
    end if;
    update private.grid_rows
       set cells = v_cells, version = private.grid_bump(p_table),
           updated_at = now(), updated_by = me
     where id = r.id returning * into r;
    perform private.grid_note(p_table, r.rec, 'changed', me, v_before, v_after);
  end if;
  return jsonb_build_object('row', private.grid_row_json(r, v_level),
                            'conflicts', v_conflicts);
end $$;

-- Adds a record with [p_cells] ({column id: value}). [p_rec] is the id the
-- app chose, so one sent twice (a lost connection) is added once.
create or replace function public.grid_add(
  p_token text, p_table bigint, p_rec text, p_cells jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
  r private.grid_rows;
  f private.grid_fields;
  k text;
  c jsonb;
  v_cells jsonb := '{}';
  v_version bigint;
begin
  if jsonb_typeof(p_cells) is distinct from 'object'
     or coalesce(p_rec, '') !~ '^rec[A-Za-z0-9]{14}$' then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.grid_open(p_table);
  for k, c in select * from jsonb_each(p_cells) loop
    select * into f from private.grid_fields
     where table_id = p_table and id::text = k and deleted_at is null
       and (v_level = 3 or not sensitive);
    if f.id is null then
      raise exception 'unknown_column' using errcode = '22023';
    end if;
    v_cells := v_cells || jsonb_strip_nulls(
      jsonb_build_object(k, private.grid_clean(f, c)));
  end loop;
  if length(v_cells::text) > 1000000 then
    raise exception 'too_long' using errcode = '22023';
  end if;
  v_version := private.grid_bump(p_table);
  insert into private.grid_rows
      (table_id, rec, cells, position, version, created_by, updated_by)
    values (p_table, p_rec, v_cells,
      coalesce((select max(position) from private.grid_rows
                 where table_id = p_table), 0) + 1, v_version, me, me)
    on conflict (table_id, rec) do nothing returning * into r;
  if r.id is null then
    select * into r from private.grid_rows where table_id = p_table and rec = p_rec;
    if r.created_by is distinct from me then
      raise exception 'record_exists' using errcode = '23505';
    end if;
  else
    perform private.grid_note(p_table, r.rec, 'added', me, '{}', v_cells);
  end if;
  return private.grid_row_json(r, v_level);
end $$;

-- Deletes a record ([p_on] true) or puts a deleted one back. Nothing is
-- lost: it's only hidden.
create or replace function public.grid_delete(
  p_token text, p_table bigint, p_rec text, p_on boolean default true)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
  r private.grid_rows;
begin
  if p_on is null then raise exception 'bad_value' using errcode = '22023'; end if;
  perform private.grid_open(p_table);
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec for update;
  if r.id is null then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
  if (r.deleted_at is not null) <> p_on then
    update private.grid_rows
       set deleted_at = case when p_on then now() end,
           version = private.grid_bump(p_table),
           updated_at = now(), updated_by = me
     where id = r.id returning * into r;
    perform private.grid_note(p_table, r.rec,
      case when p_on then 'deleted' else 'restored' end, me);
  end if;
  return private.grid_row_json(r, v_level);
end $$;

-- ---- 6. Tables, columns, access and views ----------------------------------

-- Adds a table (admins; no id) or renames, groups, orders, archives one.
create or replace function public.grid_table_save(p_token text, p jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_id bigint := (p->>'id')::bigint;
  v_name text := trim(coalesce(p->>'name', ''));
begin
  if v_id is null then
    perform private.grid_require_admin(me);
  else
    perform private.grid_require(me, v_id, 3);
  end if;
  if (v_id is null or p ? 'name') and length(v_name) not between 1 and 80 then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  if v_id is null then
    insert into private.grid_tables (name, grp, icon, position)
      values (v_name, left(trim(coalesce(p->>'group', '')), 60),
              left(coalesce(p->>'icon', ''), 40),
              coalesce((select max(position) from private.grid_tables), 0) + 1)
      returning id into v_id;
    insert into private.grid_fields (table_id, name, type) values (v_id, 'Name', 'text');
  else
    update private.grid_tables
       set name = case when p ? 'name' then v_name else name end,
           grp = case when p ? 'group' then left(trim(coalesce(p->>'group', '')), 60) else grp end,
           icon = case when p ? 'icon' then left(coalesce(p->>'icon', ''), 40) else icon end,
           position = coalesce((p->>'position')::int, position),
           archived_at = case when not p ? 'archived' then archived_at
                              when (p->>'archived')::boolean then coalesce(archived_at, now()) end,
           updated_at = now()
     where id = v_id;
  end if;
  perform private.grid_bump(v_id);
  return v_id;
end $$;

-- Adds a column (no id) or changes one: its name, order, whether it's
-- sensitive, its choices, or takes it away (deleted true; false puts it
-- back). Its type stays. A choice left out is kept for the records that
-- have it, marked gone. While Airtable is in charge only 'sensitive' may
-- change here.
create or replace function public.grid_field_save(p_token text, p_table bigint, p jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  f private.grid_fields;
  v_name text := trim(coalesce(p->>'name', ''));
  v_type text;
  v_options jsonb;
  v_choices jsonb;
begin
  perform private.grid_require(me, p_table, 3);
  if exists (select 1 from jsonb_object_keys(p) k where k not in ('id', 'sensitive')) then
    perform private.grid_open(p_table);
  end if;
  if p ? 'id' then
    select * into f from private.grid_fields
     where id = (p->>'id')::bigint and table_id = p_table for update;
    if f.id is null then
      raise exception 'unknown_column' using errcode = '22023';
    end if;
  elsif not p ? 'name' then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  if p ? 'name' and length(v_name) not between 1 and 200 then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  v_type := coalesce(f.type, p->>'type', 'text');
  if p ? 'type' and p->>'type' is distinct from v_type then
    raise exception 'type_fixed' using errcode = '22023';
  end if;
  v_options := coalesce(f.options, '{}');
  if v_type in ('choice', 'choices') and p ? 'choices' then
    if jsonb_typeof(p->'choices') <> 'array' or jsonb_array_length(p->'choices') > 1000
       or exists (select 1 from jsonb_array_elements(p->'choices') c
                   where length(trim(coalesce(c->>'name', ''))) not between 1 and 200) then
      raise exception 'bad_choices' using errcode = '22023';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object(
        'id', case when exists (select 1 from jsonb_array_elements(v_options->'choices') o
                                 where o->'id' = c->'id')
                   then c->>'id'
                   else 'sel' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 14) end,
        'name', trim(c->>'name'), 'color', left(coalesce(c->>'color', ''), 30)) order by n), '[]')
      into v_choices from jsonb_array_elements(p->'choices') with ordinality x(c, n);
    if (select count(*) <> count(distinct c->>'id') from jsonb_array_elements(v_choices) c) then
      raise exception 'bad_choices' using errcode = '22023';
    end if;
    v_choices := v_choices || coalesce((
      select jsonb_agg(o || '{"gone": true}') from jsonb_array_elements(v_options->'choices') o
       where not exists (select 1 from jsonb_array_elements(v_choices) c
                          where c->'id' = o->'id')), '[]');
    v_options := v_options || jsonb_build_object('choices', v_choices);
  end if;
  if v_type = 'money' and p ? 'currency' then
    v_options := v_options || jsonb_build_object('currency', left(coalesce(p->>'currency', ''), 8));
  end if;
  if v_type = 'links' and f.id is null then
    -- Only to a table the caller may see.
    perform private.grid_require(me, coalesce((p->>'table')::bigint, 0), 1);
    v_options := jsonb_build_object('table', (p->>'table')::bigint);
  end if;
  if f.id is null then
    if (select count(*) from private.grid_fields
         where table_id = p_table and deleted_at is null) >= 200 then
      raise exception 'too_many_columns' using errcode = '22023';
    end if;
    begin
      insert into private.grid_fields (table_id, name, type, options, position, sensitive)
        values (p_table, v_name, v_type, v_options,
          coalesce((select max(position) from private.grid_fields where table_id = p_table), 0) + 1,
          coalesce((p->>'sensitive')::boolean, false))
        returning * into f;
    exception when check_violation then
      raise exception 'bad_type' using errcode = '22023';
    end;
  else
    update private.grid_fields
       set name = case when p ? 'name' then v_name else name end,
           options = v_options,
           position = coalesce((p->>'position')::int, position),
           sensitive = coalesce((p->>'sensitive')::boolean, sensitive),
           deleted_at = case when not p ? 'deleted' then deleted_at
                             when (p->>'deleted')::boolean then coalesce(deleted_at, now()) end,
           updated_at = now()
     where id = f.id;
  end if;
  perform private.grid_bump(p_table, true);
  return f.id;
end $$;

-- Who has access to a table (for those who manage it).
create or replace function public.grid_access_list(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require(me, p_table, 3);
  return coalesce((
    select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('user', a.user_id,
        'role', a.role_id, 'department', a.department_id,
        'everyone', nullif(a.everyone, false), 'level', a.level)) order by a.id)
      from private.grid_access a where a.table_id = p_table), '[]'::jsonb);
end $$;

-- Sets who has access: the whole list, [{user | role | department |
-- everyone, level}]. Admins only: someone given a table to manage can't
-- pass it on.
create or replace function public.grid_access_set(p_token text, p_table bigint, p_rules jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  perform private.grid_require(me, p_table, 3);
  if jsonb_typeof(p_rules) is distinct from 'array' or jsonb_array_length(p_rules) > 500 then
    raise exception 'bad_access' using errcode = '22023';
  end if;
  perform private.grid_bump(p_table);
  delete from private.grid_access where table_id = p_table;
  begin
    insert into private.grid_access (table_id, user_id, role_id, department_id, everyone, level)
      select p_table, (r->>'user')::bigint, (r->>'role')::bigint,
             (r->>'department')::bigint, coalesce((r->>'everyone')::boolean, false),
             (r->>'level')::smallint
        from jsonb_array_elements(p_rules) r;
  exception when others then
    raise exception 'bad_access' using errcode = '22023';
  end;
end $$;

-- Saves a view: one's own, or (managers) a shared one.
create or replace function public.grid_view_save(p_token text, p_table bigint, p jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
  v_shared boolean := coalesce((p->>'shared')::boolean, false);
  v_name text := trim(coalesce(p->>'name', ''));
  v_id bigint;
  w private.grid_views;
begin
  if length(v_name) not between 1 and 80 then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  if jsonb_typeof(p->'config') is distinct from 'object'
     or length((p->'config')::text) > 20000 then
    raise exception 'bad_view' using errcode = '22023';
  end if;
  if p ? 'id' then
    select * into w from private.grid_views
     where id = (p->>'id')::bigint and table_id = p_table
       and (user_id is null or user_id = me) for update;
    if w.id is null then
      raise exception 'unknown_view' using errcode = '22023';
    end if;
  elsif (select count(*) from private.grid_views
          where table_id = p_table and user_id is not distinct from
                case when v_shared then null else me end) >= 50 then
    raise exception 'too_many_views' using errcode = '22023';
  end if;
  if (v_shared or (w.id is not null and w.user_id is null)) and v_level < 3 then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if w.id is null then
    insert into private.grid_views (table_id, user_id, name, config)
      values (p_table, case when v_shared then null else me end, v_name, p->'config')
      returning id into v_id;
  else
    update private.grid_views
       set name = v_name, config = p->'config', updated_at = now(),
           user_id = case when v_shared then null else me end
     where id = w.id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function public.grid_view_delete(p_token text, p_table bigint, p_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
begin
  delete from private.grid_views
   where id = p_id and table_id = p_table
     and (user_id = me or (user_id is null and v_level = 3));
  if not found then
    raise exception 'unknown_view' using errcode = '22023';
  end if;
end $$;

-- ---- 7. Who may call what --------------------------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.proname like 'grid\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
