-- Moving a table from Airtable to the app, and back (docs/tables.md).
-- Nothing moves by itself: an admin asks for it, table by table.
--
-- * Tables that link to each other go together: a link can't have one end
--   here and the other in Airtable.
-- * A table is ready after 7 nights without a difference, with nothing in it
--   only Airtable can work out, and every file in Google Drive.
-- * Right before, all of it is copied once more, and what it held then is
--   kept (grid_backups).
-- * For a month after, what changes here is sent to Airtable, so its copy
--   stays complete and the table can be moved back. Nothing is ever deleted
--   there: a record deleted here stays there.
-- * Each night the two are compared. Someone still typing in Airtable shows
--   as a difference; it isn't written over, unless that cell changes here.
-- Safe to run again.

create table if not exists private.grid_backups (
  id bigint generated always as identity primary key,
  table_id bigint references private.grid_tables (id) on delete set null,
  name text not null,
  made_at timestamptz not null default now(),
  made_by bigint references private.app_users (id) on delete set null,
  records int not null,
  -- {fields: [...], rows: [{rec, cells, position, created_at}]}
  body jsonb not null
);
create index if not exists grid_backups_table_idx on private.grid_backups (table_id);
create index if not exists grid_backups_by_idx on private.grid_backups (made_by);

create table if not exists private.grid_moves (
  table_id bigint primary key references private.grid_tables (id) on delete cascade,
  moved_at timestamptz not null default now(),
  moved_by bigint references private.app_users (id) on delete set null,
  -- Changes go to Airtable until then.
  until timestamptz not null default now() + interval '1 month',
  backup_id bigint references private.grid_backups (id) on delete set null,
  -- The table's version when all of it had been sent.
  sent_version bigint,
  tried_at timestamptz,
  error text,
  -- The nightly compare: last begun (null: wanted now), last finished.
  check_at timestamptz,
  checked_at timestamptz,
  checked_version bigint,
  check_error text,
  differences int,
  sample jsonb not null default '[]'
);
create index if not exists grid_moves_by_idx on private.grid_moves (moved_by);
create index if not exists grid_moves_backup_idx on private.grid_moves (backup_id);

-- What Airtable is known to have of each record.
create table if not exists private.grid_mirror (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  rec text not null,
  -- Its id there: another one when the record was made here.
  air_rec text,
  cells jsonb not null default '{}',
  tried_at timestamptz,
  error text,
  -- It was added there, or not: Airtable didn't answer.
  unsure boolean not null default false,
  primary key (table_id, rec),
  unique (table_id, air_rec)
);

do $$
declare t text;
begin
  foreach t in array array['grid_backups', 'grid_moves', 'grid_mirror'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---- 1. What goes together, and whether it's ready --------------------------

-- [p_table] and every table it's linked to, near or far, that is in the
-- same place.
create or replace function private.grid_move_group(p_table bigint)
returns bigint[] language sql stable security definer set search_path = '' as $$
  with recursive can as (
    select t.id from private.grid_tables t
     where t.airtable_id is not null and t.practice_of is null and t.archived_at is null
       and t.source = (select source from private.grid_tables where id = p_table)
  ), links as (
    select f.table_id as a, (f.options->>'table')::bigint as b
      from private.grid_fields f
     where f.type = 'links' and f.deleted_at is null and f.airtable_id is not null
       and f.options->>'table' is not null
  ), found as (
    select id from can where id = p_table
    union
    select c.id from found g
      join links l on g.id in (l.a, l.b)
      join can c on c.id in (l.a, l.b)
  )
  select coalesce(array_agg(id order by id), '{}') from found;
$$;

create or replace function private.grid_clean_days(p_table bigint)
returns int language sql stable security definer set search_path = '' as $$
  select count(*)::int from private.grid_checks c
   where c.table_id = p_table and c.differences = 0
     and c.day > coalesce((select max(b.day) from private.grid_checks b
                            where b.table_id = p_table and b.differences > 0), '-infinity');
$$;

-- What still keeps [p_group] in Airtable: [{code, table, n}].
create or replace function private.grid_move_blocks(p_group bigint[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'table', t.name, 'n', b.n)
                            order by t.position, t.id, b.code), '[]')
    from private.grid_tables t
    left join private.grid_imports i on i.table_id = t.id
    cross join lateral (
      select 'days' as code, 7 - private.grid_clean_days(t.id) as n
       where private.grid_clean_days(t.id) < 7
      union all
      -- The last copy failed, or there was none for two nights.
      select 'copy', 1 where i.last_ok_at is null or i.error is not null or t.airtable_gone
         or i.last_ok_at < now() - interval '2 days'
      union all
      select 'columns', count(*)::int from private.grid_fields f
       where f.table_id = t.id and f.deleted_at is null and f.type <> 'files'
         and private.grid_locked(f) having count(*) > 0
      union all
      select 'files', count(*)::int from private.grid_files_missing() m
       where m.table_id = t.id having count(*) > 0
      union all
      select 'drive', 1 from private.grid_fields f
       where f.table_id = t.id and f.deleted_at is null and f.type = 'files'
         and not exists (select 1 from private.drive_account where secret_id is not null)
       having count(*) > 0) b
   where t.id = any (p_group);
$$;

-- ---- 2. The copy that is kept ----------------------------------------------

create or replace function private.grid_backup(p_table bigint, p_user bigint)
returns bigint language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  insert into private.grid_backups (table_id, name, made_by, records, body)
    select t.id, t.name, p_user, r.n, jsonb_build_object('rows', r.rows, 'fields', (
             select coalesce(jsonb_agg(to_jsonb(f) order by f.position, f.id), '[]')
               from private.grid_fields f where f.table_id = t.id))
      from private.grid_tables t
      cross join lateral (
        select count(*)::int as n, coalesce(jsonb_agg(jsonb_build_object(
                 'rec', x.rec, 'cells', x.cells, 'position', x.position,
                 'created_at', x.created_at) order by x.position, x.id), '[]') as rows
          from private.grid_rows x where x.table_id = t.id and x.deleted_at is null) r
     where t.id = p_table
    returning id into v_id;
  return v_id;
end $$;

-- Puts the records of a backup back as they were; returns how many weren't.
-- Records made since stay. Not for the app: run by hand when it's needed.
create or replace function private.grid_backup_put_back(p_backup bigint)
returns int language plpgsql security definer set search_path = '' as $$
declare
  b private.grid_backups;
  x record;
  v_version bigint;
  v_n int := 0;
begin
  select * into b from private.grid_backups where id = p_backup;
  perform private.grid_open(b.table_id);
  v_version := private.grid_bump(b.table_id);
  for x in
    select e->>'rec' as rec, e->'cells' as cells, (e->>'position')::float8 as position,
           (e->>'created_at')::timestamptz as created_at, r.id, r.cells as had, r.deleted_at
      from jsonb_array_elements(b.body->'rows') e
      left join private.grid_rows r on r.table_id = b.table_id and r.rec = e->>'rec'
     where r.id is null or r.deleted_at is not null or r.cells <> e->'cells'
  loop
    insert into private.grid_rows (table_id, rec, cells, position, version, created_at)
      values (b.table_id, x.rec, x.cells, x.position, v_version, x.created_at)
      on conflict (table_id, rec) do update
        set cells = excluded.cells, deleted_at = null, version = v_version,
            updated_at = now(), updated_by = null;
    perform private.grid_note(b.table_id, x.rec, 'restored', b.made_by,
      coalesce(x.had, '{}'), x.cells);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---- 3. Sending what changed to Airtable -----------------------------------

-- [p], a cell of column [f], as Airtable takes it: links by Airtable's ids.
-- Null (no JSON at all): a linked record isn't there yet, so it waits.
create or replace function private.grid_mirror_value(f private.grid_fields, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_other bigint := (f.options->>'table')::bigint;
begin
  if f.type <> 'links' then return private.grid_to_airtable(f, p); end if;
  -- (One in a table that wasn't moved, or that isn't here, has Airtable's.)
  if not exists (select 1 from private.grid_moves where table_id = v_other) then
    return coalesce(p, '[]');
  end if;
  if exists (select 1 from jsonb_array_elements_text(coalesce(p, '[]')) e
               join private.grid_rows r on r.table_id = v_other and r.rec = e and r.deleted_at is null
               left join private.grid_mirror m on m.table_id = v_other and m.rec = e
              where m.air_rec is null) then
    return null;
  end if;
  return (select coalesce(jsonb_agg(coalesce(m.air_rec, x.e) order by n), '[]')
            from jsonb_array_elements_text(coalesce(p, '[]')) with ordinality x(e, n)
            left join private.grid_mirror m on m.table_id = v_other and m.rec = x.e
           -- Made and deleted here before it was sent: nowhere there.
           where m.air_rec is not null or not exists (
             select 1 from private.grid_rows r where r.table_id = v_other and r.rec = x.e));
end $$;

-- The records Airtable doesn't have as they are now, and in which columns.
-- Files and people can't be sent.
create or replace function private.grid_mirror_waiting(p_table bigint)
returns table (rec text, air_rec text, cells jsonb, keys text[], tried_at timestamptz,
               error text, unsure boolean, created_at timestamptz, updated_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.rec, m.air_rec, r.cells, k.keys, m.tried_at, m.error, coalesce(m.unsure, false),
         r.created_at, r.updated_at
    from private.grid_rows r
    left join private.grid_mirror m on m.table_id = r.table_id and m.rec = r.rec
    cross join lateral (
      select coalesce(array_agg(f.id::text order by f.position, f.id), '{}') as keys
        from private.grid_fields f
       where f.table_id = p_table and f.deleted_at is null and f.airtable_id is not null
         and f.type not in ('files', 'people')
         and r.cells->f.id::text is distinct from m.cells->f.id::text) k
   where r.table_id = p_table and r.deleted_at is null
     and (m.air_rec is null or r.cells <> m.cells and k.keys <> '{}');
$$;

-- Sends up to 25 changed records of [p_table]. What stops it all is
-- returned; what's wrong with one record is noted with that one.
create or replace function private.grid_mirror_send(p_table bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare
  x record;
  f private.grid_fields;
  v jsonb;
  v_path text;
  v_resp jsonb;
  v_status text;
  v_fields jsonb;
  v_keys text[];
  v_cells jsonb;
  v_start timestamptz;
begin
  select a.base_id || '/' || t.airtable_id into v_path
    from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
  for x in
    select * from private.grid_mirror_waiting(p_table) w
     where not w.unsure
       -- Refused: again once it's changed, or the next day.
       and (w.tried_at is null or w.updated_at > w.tried_at
            or w.tried_at < now() - interval '1 day')
       -- A new record is mostly filled in right after it's made.
       and (w.air_rec is not null or w.created_at < now() - interval '2 minutes')
     -- New ones first: others may link to them.
     order by w.air_rec is not null, w.updated_at limit 25
  loop
    v_start := clock_timestamp();
    v_fields := '{}';
    v_keys := '{}';
    for f in select * from private.grid_fields where id::text = any (x.keys)
              order by position, id loop
      v := private.grid_mirror_value(f, x.cells->f.id::text);
      continue when v is null;
      v_keys := v_keys || f.id::text;
      if x.air_rec is not null or x.cells ? f.id::text then
        v_fields := v_fields || jsonb_build_object(f.airtable_id, v);
      end if;
    end loop;
    continue when x.air_rec is not null and v_fields = '{}';
    -- What Airtable has when this goes well.
    select coalesce(jsonb_object_agg(k, c), '{}') into v_cells
      from jsonb_each(x.cells) e(k, c) where k = any (v_keys);
    begin
      v_resp := private.grid_call(case when x.air_rec is null then 'POST' else 'PATCH' end,
        v_path || coalesce('/' || x.air_rec, ''),
        -- (typecast: an option that's new here is made there too.)
        jsonb_build_object('fields', v_fields, 'typecast', true, 'returnFieldsByFieldId', true));
      v_status := v_resp->>'status';
    exception when others then
      if sqlerrm <> 'airtable_unsure' then return left(sqlerrm, 200); end if;
      v_status := 'none';
    end;
    if v_status = '200' then
      insert into private.grid_mirror as m (table_id, rec, air_rec, cells)
        values (p_table, x.rec, v_resp#>>'{body,id}', v_cells)
        on conflict (table_id, rec) do update
          set air_rec = coalesce(m.air_rec, excluded.air_rec),
              cells = (m.cells - v_keys) || excluded.cells, tried_at = null, error = null;
    elsif v_status in ('403', '404', '422') then
      insert into private.grid_mirror as m (table_id, rec, tried_at, error)
        values (p_table, x.rec, v_start,
                case v_status when '422' then 'airtable_bad_value' else 'airtable_gone' end)
        on conflict (table_id, rec) do update
          set tried_at = excluded.tried_at, error = excluded.error;
    elsif x.air_rec is null and v_status not in ('401', '429') then
      -- Made there or not? The compare finds out; never twice.
      insert into private.grid_mirror as m (table_id, rec, cells, tried_at, unsure)
        values (p_table, x.rec, v_cells, v_start, true)
        on conflict (table_id, rec) do update
          set cells = excluded.cells, tried_at = excluded.tried_at, unsure = true;
      update private.grid_moves set check_at = null where table_id = p_table;
      return 'airtable_unreachable';
    else
      return case v_status when '401' then 'airtable_write_denied'
        when '429' then 'airtable_limit' else 'airtable_unreachable' end;
    end if;
    perform pg_sleep(0.25); -- Airtable takes 5 a second.
  end loop;
  return null;
end $$;

-- ---- 4. Comparing ----------------------------------------------------------

-- Whether what Airtable says ([p]) is what cell [p_cell] says here.
create or replace function private.grid_mirror_same(f private.grid_fields, p jsonb, p_cell jsonb)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if f.type <> 'links' then return private.grid_same(f, p, p_cell); end if;
  v := private.grid_mirror_value(f, p_cell);
  -- The order of links is Airtable's own.
  return v is null or (v @> coalesce(p, '[]') and v <@ coalesce(p, '[]'));
end $$;

-- Reads all of [p_table] from Airtable and compares it, changing nothing on
-- either side.
create or replace function private.grid_mirror_check(p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_start timestamptz := clock_timestamp();
  v_version bigint := (select version from private.grid_versions where table_id = p_table);
  v_path text;
  v_offset text;
  v_resp jsonb;
  v_calls int := 0;
  v_error text;
  v_n int;
  v_sample jsonb;
  m private.grid_mirror;
  v_found text;
begin
  update private.grid_moves set check_at = v_start where table_id = p_table;
  begin
    select a.base_id || '/' || t.airtable_id into v_path
      from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
    delete from private.grid_staged where table_id = p_table;
    loop
      v_calls := v_calls + 1;
      v_resp := private.grid_call('GET', v_path || '?pageSize=100&returnFieldsByFieldId=true'
        || coalesce('&offset=' || extensions.urlencode(v_offset), ''));
      perform private.grid_call_check(v_resp);
      insert into private.grid_staged (table_id, rec, raw, position, created_at)
        select p_table, x->>'id', coalesce(x->'fields', '{}'), v_calls * 100 + n::int,
               (x->>'createdTime')::timestamptz
          from jsonb_array_elements(v_resp#>'{body,records}') with ordinality y(x, n)
        on conflict (table_id, rec) do update set raw = excluded.raw;
      v_offset := v_resp#>>'{body,offset}';
      exit when v_offset is null;
      if v_calls >= 100 then
        raise exception 'airtable_too_many_pages' using errcode = 'P0001';
      end if;
      perform pg_sleep(0.25);
    end loop;

    -- Added without an answer: there after all, or to be sent again.
    for m in select * from private.grid_mirror
              where table_id = p_table and unsure and tried_at <= v_start loop
      select g.rec into v_found from private.grid_staged g
       where g.table_id = p_table and g.created_at > m.tried_at - interval '1 minute'
         and not exists (select 1 from private.grid_mirror o
                          where o.table_id = p_table and o.air_rec = g.rec)
         and not exists (select 1 from private.grid_fields f
                          where f.table_id = p_table and m.cells ? f.id::text
                            and private.grid_mirror_same(f, g.raw->f.airtable_id,
                                                         m.cells->f.id::text) is not true)
       order by g.created_at limit 1;
      update private.grid_mirror
         set air_rec = v_found, unsure = false, tried_at = null,
             cells = case when v_found is null then '{}' else cells end
       where table_id = p_table and rec = m.rec;
    end loop;

    with waiting as materialized (
      select w.rec from private.grid_mirror_waiting(p_table) w
    ), known as materialized (
      select k.rec, k.air_rec, r.cells, g.raw, g.rec is null as gone
        from private.grid_mirror k
        join private.grid_rows r on r.table_id = p_table and r.rec = k.rec and r.deleted_at is null
        left join private.grid_staged g on g.table_id = p_table and g.rec = k.air_rec
       where k.table_id = p_table and k.air_rec is not null
         -- Changed while Airtable was read, or on its way there.
         and r.updated_at < v_start
         and not exists (select 1 from waiting w where w.rec = k.rec)
    ), wrong as (
      select k.rec, f.name as col, f.position as pos from known k
        join private.grid_fields f on f.table_id = p_table and f.deleted_at is null
         and f.airtable_id is not null and f.type not in ('files', 'people')
       where not k.gone
         and private.grid_mirror_same(f, k.raw->f.airtable_id, k.cells->f.id::text) is not true
      union all
      select k.rec, 'not in Airtable any more', 0 from known k where k.gone
      union all
      select g.rec, 'only in Airtable', 0 from private.grid_staged g
       where g.table_id = p_table and not exists (
         select 1 from private.grid_mirror k where k.table_id = p_table and k.air_rec = g.rec)
    )
    select count(*), coalesce((select jsonb_agg(jsonb_build_object('rec', y.rec, 'column', y.col))
                                 from (select * from wrong order by rec, pos limit 20) y), '[]')
      into v_n, v_sample from wrong;
    update private.grid_moves
       set checked_at = v_start, checked_version = v_version, check_error = null,
           differences = v_n, sample = v_sample
     where table_id = p_table;
    delete from private.grid_staged where table_id = p_table;
  exception when others then
    v_error := left(sqlerrm, 200);
    update private.grid_moves set check_at = v_start, check_error = v_error
     where table_id = p_table;
  end;
  return jsonb_build_object('differences', v_n, 'error', v_error);
end $$;

-- Every minute: what changed goes to Airtable; at night, or when it's
-- wanted, one table is compared. Mostly there's nothing to do.
create or replace function private.grid_mirror_next()
returns int language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_version bigint;
  v_error text;
  v_n int := 0;
  v_local timestamp := now() at time zone 'Africa/Nairobi';
  v_table bigint;
begin
  if not exists (select 1 from private.grid_moves where until > now())
     or private.airtable_calls_this_month() >=
        coalesce((private.airtable_budget()->>'stop_changes')::int, 85000)
     or not pg_try_advisory_xact_lock(hashtext('grid_mirror')) then
    return 0;
  end if;
  for t in select m.table_id, m.sent_version from private.grid_moves m
             join private.grid_tables g on g.id = m.table_id and g.source = 'app'
            where m.until > now()
              and (m.error is null or m.tried_at < now() - interval '5 minutes')
            order by m.table_id loop
    v_version := (select version from private.grid_versions where table_id = t.table_id);
    continue when v_version is not distinct from t.sent_version;
    v_error := private.grid_mirror_send(t.table_id);
    v_n := v_n + 1;
    update private.grid_moves
       set tried_at = now(), error = v_error,
           sent_version = case when v_error is null and not exists (
             select 1 from private.grid_mirror_waiting(t.table_id)) then v_version end
     where table_id = t.table_id;
  end loop;
  select m.table_id into v_table from private.grid_moves m
    join private.grid_tables g on g.id = m.table_id and g.source = 'app'
   where m.until > now()
     and (m.check_at is null
          or extract(hour from v_local) between 3 and 5
             and m.check_at < (date_trunc('day', v_local) + interval '3 hours')
                              at time zone 'Africa/Nairobi')
   order by m.check_at nulls first, m.table_id limit 1;
  -- One table is read at a time, copies too.
  if v_table is not null and pg_try_advisory_xact_lock(hashtext('grid_import')) then
    perform private.grid_mirror_check(v_table);
  end if;
  return v_n;
end $$;

-- ---- 5. For admins ---------------------------------------------------------

-- What still keeps [p_group] from going back: [{code, table, n}].
create or replace function private.grid_back_blocks(p_group bigint[])
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', b.code, 'table', t.name, 'n', b.n)
                            order by t.position, t.id, b.code), '[]')
    from private.grid_tables t
    left join private.grid_moves m on m.table_id = t.id
    cross join lateral (
      select 'late' as code, 1 as n where m.table_id is null or m.until <= now()
      union all
      select 'waiting', count(*)::int from private.grid_mirror_waiting(t.id)
       having count(*) > 0
      union all
      select 'differences', m.differences where m.differences > 0
      union all
      select 'compare', 1 where m.check_error is not null
      union all
      -- Columns made here, and files put here, aren't in Airtable.
      select 'new_columns', count(*)::int from private.grid_fields f
       where f.table_id = t.id and f.deleted_at is null and f.airtable_id is null
       having count(*) > 0
      union all
      select 'new_files', count(*)::int
        from private.grid_rows r
        join private.grid_fields f on f.table_id = t.id and f.type = 'files' and f.deleted_at is null
        left join private.grid_backups k on k.id = m.backup_id
        left join lateral (select e->'cells' as cells from jsonb_array_elements(k.body->'rows') e
                            where e->>'rec' = r.rec) o on true
       where r.table_id = t.id and r.deleted_at is null
         and r.cells->f.id::text is distinct from o.cells->f.id::text
       having count(*) > 0) b
   where t.id = any (p_group);
$$;

-- How [p_table] stands: in Airtable (what still keeps it there) or moved
-- (how sending goes, and what would keep it from going back).
create or replace function public.grid_move_status(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_source text;
  v_group bigint[];
begin
  perform private.grid_require_admin(me);
  select source into v_source from private.grid_tables
   where id = p_table and airtable_id is not null and practice_of is null;
  if v_source is null then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
  v_group := private.grid_move_group(p_table);
  return jsonb_build_object('source', v_source,
    'group', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name)
                                        order by t.id <> p_table, t.position, t.id), '[]')
                from private.grid_tables t where t.id = any (v_group)),
    'blocks', case v_source when 'airtable' then private.grid_move_blocks(v_group)
              else private.grid_back_blocks(v_group) end,
    -- Whether people still work in Airtable.
    'changed_there', (select max(h.at) from private.grid_history h
                       where h.table_id = any (v_group) and h.user_id is null and h.who = 'Airtable'),
    'move', (select jsonb_build_object('at', m.moved_at, 'until', m.until,
                 'who', (select coalesce(u.full_name, u.username) from private.app_users u
                          where u.id = m.moved_by),
                 'waiting', (select count(*) from private.grid_mirror_waiting(p_table)),
                 'refused', (select count(*) from private.grid_mirror_waiting(p_table) w
                              where w.error is not null),
                 'error', m.error, 'checked_at', m.checked_at, 'check_error', m.check_error,
                 'checking', m.check_at is null,
                 'differences', m.differences, 'sample', m.sample,
                 'backup', (select b.records from private.grid_backups b where b.id = m.backup_id))
               from private.grid_moves m where m.table_id = p_table and v_source = 'app'));
end $$;

-- The tables that were moved and still send to Airtable: {table, wrong}.
create or replace function public.grid_moves(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.grid_require_admin(private.token_user(p_token));
  return coalesce((select jsonb_agg(jsonb_build_object('table', m.table_id,
             'wrong', coalesce(m.error, m.check_error) is not null or m.differences > 0)
             order by m.table_id)
    from private.grid_moves m join private.grid_tables t on t.id = m.table_id
   where m.until > now() and t.source = 'app'), '[]');
end $$;

-- Puts the app in charge of [p_group] (what grid_move_status called the
-- group of [p_table]). {waiting: true}: Airtable is being read one last
-- time; ask again. {done: true}: it's done.
create or replace function public.grid_move(p_token text, p_table bigint, p_group bigint[])
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  t private.grid_tables;
  v_group bigint[];
begin
  perform private.grid_require_admin(me);
  perform private.grid_require(me, p_table, 3);
  -- Sent twice: it's done.
  if exists (select 1 from private.grid_moves where table_id = p_table) then
    return '{"done": true}';
  end if;
  -- Not while Airtable is being read.
  if not pg_try_advisory_xact_lock(hashtext('grid_import')) then
    return '{"waiting": true}';
  end if;
  perform 1 from private.grid_tables where id = any (p_group) order by id for update;
  v_group := private.grid_move_group(p_table);
  if v_group = '{}' or (select source from private.grid_tables where id = p_table) <> 'airtable' then
    raise exception 'table_not_airtable' using errcode = '22023';
  end if;
  if v_group is distinct from (select array_agg(distinct x order by x) from unnest(p_group) x) then
    raise exception 'group_changed' using errcode = '22023';
  end if;
  if private.grid_move_blocks(v_group) <> '[]' then
    raise exception 'not_ready' using errcode = '22023';
  end if;
  if exists (select 1 from private.grid_imports where table_id = any (v_group)
                and (wanted_at is not null or last_ok_at < now() - interval '15 minutes')) then
    update private.grid_imports set wanted_at = coalesce(wanted_at, now()), tries = 0
     where table_id = any (v_group) and last_ok_at < now() - interval '15 minutes';
    return '{"waiting": true}';
  end if;
  for t in select * from private.grid_tables where id = any (v_group) order by id loop
    perform private.grid_bump(t.id, true);
    delete from private.grid_mirror where table_id = t.id;
    insert into private.grid_mirror (table_id, rec, air_rec, cells)
      select t.id, r.rec, r.rec, r.cells from private.grid_rows r
       where r.table_id = t.id and r.deleted_at is null;
    insert into private.grid_moves (table_id, moved_by, backup_id)
      values (t.id, me, private.grid_backup(t.id, me));
    update private.grid_tables set source = 'app', updated_at = now() where id = t.id;
  end loop;
  return '{"done": true}';
end $$;

-- Compares [p_table] with Airtable again (within a minute).
create or replace function public.grid_move_check(p_token text, p_table bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.grid_require_admin(private.token_user(p_token));
  update private.grid_moves set check_at = null where table_id = p_table;
end $$;

-- A record made here gets the id Airtable gave it, wherever it's named.
create or replace function private.grid_rename_rec(p_from text, p_to text)
returns void language plpgsql security definer set search_path = '' as $$
declare c record;
begin
  for c in select a.attrelid::regclass as tab, a.attname as col
             from pg_attribute a join pg_class k on k.oid = a.attrelid
            where k.relnamespace = 'private'::regnamespace and k.relkind = 'r'
              and a.attname in ('rec', 'rec_id') and not a.attisdropped loop
    execute format('update %s set %I = $1 where %I = $2', c.tab, c.col, c.col) using p_to, p_from;
  end loop;
  -- (An id is long and by chance: it's nowhere else in the text.)
  update private.grid_rows set cells = replace(cells::text, p_from, p_to)::jsonb
   where strpos(cells::text, p_from) > 0;
end $$;

-- Puts Airtable in charge again. A record deleted here meanwhile is still
-- there, so it comes back.
create or replace function public.grid_move_back(p_token text, p_table bigint, p_group bigint[])
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  m private.grid_mirror;
  v_group bigint[];
  v_table bigint;
begin
  perform private.grid_require_admin(me);
  perform private.grid_require(me, p_table, 3);
  if (select source from private.grid_tables where id = p_table) = 'airtable' then
    return '{"done": true}';
  end if;
  if not pg_try_advisory_xact_lock(hashtext('grid_mirror')) then
    return '{"waiting": true}';
  end if;
  perform 1 from private.grid_tables where id = any (p_group) order by id for update;
  v_group := private.grid_move_group(p_table);
  if v_group is distinct from (select array_agg(distinct x order by x) from unnest(p_group) x) then
    raise exception 'group_changed' using errcode = '22023';
  end if;
  if private.grid_back_blocks(v_group) <> '[]' then
    raise exception 'not_ready' using errcode = '22023';
  end if;
  -- Compared since the last change?
  if exists (select 1 from private.grid_moves x join private.grid_versions v on v.table_id = x.table_id
              where x.table_id = any (v_group)
                and (x.check_at is null or x.checked_version is distinct from v.version)) then
    update private.grid_moves x set check_at = null
      from private.grid_versions v
     where v.table_id = x.table_id and x.table_id = any (v_group)
       and x.checked_version is distinct from v.version;
    return '{"waiting": true}';
  end if;
  foreach v_table in array v_group loop
    perform private.grid_backup(v_table, me);
  end loop;
  for m in select * from private.grid_mirror
            where table_id = any (v_group) and air_rec <> rec loop
    perform private.grid_rename_rec(m.rec, m.air_rec);
  end loop;
  foreach v_table in array v_group loop
    perform private.grid_bump(v_table, true);
    update private.grid_tables set source = 'airtable', updated_at = now() where id = v_table;
    update private.grid_imports set wanted_at = now(), tries = 0, changes_from = null
     where table_id = v_table;
    delete from private.grid_moves where table_id = v_table;
    delete from private.grid_mirror where table_id = v_table;
  end loop;
  return '{"done": true}';
end $$;

-- ---- 6. Who may call what, and when it runs --------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_move_group', 'grid_clean_days',
                    'grid_move_blocks', 'grid_backup', 'grid_backup_put_back',
                    'grid_mirror_value', 'grid_mirror_waiting', 'grid_mirror_send',
                    'grid_mirror_same', 'grid_mirror_check', 'grid_mirror_next',
                    'grid_back_blocks', 'grid_rename_rec')
               or n.nspname = 'public' and p.proname in ('grid_move_status', 'grid_moves', 'grid_move',
                    'grid_move_check', 'grid_move_back')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
  if to_regnamespace('cron') is not null then
    perform cron.schedule('grid-mirror', '* * * * *', 'select private.grid_mirror_next()');
  end if;
end $$;
