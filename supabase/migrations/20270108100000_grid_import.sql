-- Copying Airtable's tables into the app's (docs/tables.md, step T2), and
-- checking the copies every night.
--
-- * private.grid_import_schema: the columns and choices, from Airtable. It
--   adds the tables it's given and keeps those already here up to date.
--   The Password Manager table is never read.
-- * private.grid_import: one table's records, all of them. They're read to
--   the end first, so a broken read never looks like deleted records; and
--   a read with far fewer records than before is refused.
-- * Then what was kept is turned back and compared with what Airtable
--   said, cell by cell (private.grid_checks: one line per table and day).
-- * private.grid_import_next: one table at a time, every minute from 3 am
--   in Kenya until all are done, or when an admin asks for one.
-- * Only tables Airtable is in charge of are touched. Nothing is written
--   to Airtable.
-- * Files: their names and sizes for now; the files themselves come later.
-- Safe to run again.

create table if not exists private.grid_staged (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  rec text not null,
  raw jsonb not null,
  cells jsonb,
  position int not null,
  created_at timestamptz,
  primary key (table_id, rec)
);

create table if not exists private.grid_imports (
  table_id bigint primary key references private.grid_tables (id) on delete cascade,
  wanted_at timestamptz,
  last_at timestamptz,
  last_ok_at timestamptz,
  tries int not null default 0,
  error text
);

create table if not exists private.grid_checks (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  day date not null,
  at timestamptz not null default now(),
  records int not null,
  cells int not null,
  differences int not null,
  -- The first few: [{rec, column}]. No values, they may be private.
  sample jsonb not null default '[]'::jsonb,
  primary key (table_id, day)
);

create table if not exists private.grid_import_state (
  id int primary key default 1 check (id = 1),
  schema_at timestamptz,
  schema_error text
);
insert into private.grid_import_state (id) values (1) on conflict do nothing;

do $$
declare t text;
begin
  foreach t in array array['grid_staged', 'grid_imports', 'grid_checks',
                           'grid_import_state'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---- 1. Columns ------------------------------------------------------------

create or replace function private.grid_type_of(p_airtable text)
returns text language sql immutable set search_path = '' as $$
  select case p_airtable
    when 'multilineText' then 'long_text' when 'aiText' then 'long_text'
    when 'richText' then 'long_text'
    when 'number' then 'number' when 'currency' then 'money'
    when 'date' then 'date'
    when 'dateTime' then 'datetime' when 'createdTime' then 'datetime'
    when 'checkbox' then 'checkbox'
    when 'singleSelect' then 'choice' when 'multipleSelects' then 'choices'
    when 'email' then 'email' when 'phoneNumber' then 'phone'
    when 'multipleAttachments' then 'files'
    when 'multipleRecordLinks' then 'links'
    -- Airtable's own people aren't the app's: kept by name.
    else 'text' end;
$$;

create or replace function private.grid_options_of(p_field jsonb)
returns jsonb language sql stable set search_path = '' as $$
  select case p_field->>'type'
    when 'currency' then jsonb_build_object('currency',
      trim(coalesce(p_field#>>'{options,symbol}', '')),
      'precision', coalesce(p_field#>'{options,precision}', '2'))
    when 'number' then jsonb_build_object('precision',
      coalesce(p_field#>'{options,precision}', '0'))
    when 'multipleRecordLinks' then jsonb_strip_nulls(jsonb_build_object(
      'airtable_table', p_field#>'{options,linkedTableId}',
      'inverse', p_field#>'{options,inverseLinkFieldId}',
      'single', p_field#>'{options,prefersSingleRecordLink}'))
    else case when p_field->>'type' in ('singleSelect', 'multipleSelects') then
      jsonb_build_object('choices', coalesce((
        select jsonb_agg(jsonb_build_object('id', c->>'id', 'name', c->>'name',
                         'color', coalesce(c->>'color', '')) order by n)
          from jsonb_array_elements(p_field#>'{options,choices}') with ordinality x(c, n)),
        '[]'::jsonb))
      else '{}'::jsonb end end;
$$;

-- Takes the columns and choices from Airtable's own description of the
-- base ([p_meta]: its 'tables'), for the tables already here and those in
-- [p_add] (Airtable table ids). Returns how many tables were added.
create or replace function private.grid_apply_schema(p_meta jsonb, p_add text[] default '{}')
returns int language plpgsql security definer set search_path = '' as $$
declare
  t jsonb;
  g private.grid_tables;
  v_added int := 0;
  v_changed int;
  v_n int;
begin
  for t in select x from jsonb_array_elements(p_meta) x loop
    continue when t->>'name' ~* 'password';
    select * into g from private.grid_tables where airtable_id = t->>'id';
    if g.id is null then
      continue when not (t->>'id' = any (coalesce(p_add, '{}')));
      insert into private.grid_tables (name, source, airtable_id, position)
        values (left(trim(t->>'name'), 80), 'airtable', t->>'id',
                coalesce((select max(position) from private.grid_tables), 0) + 1)
        returning * into g;
      insert into private.grid_imports (table_id, wanted_at) values (g.id, now());
      v_added := v_added + 1;
    end if;
    continue when g.source <> 'airtable';
    -- New columns, or changed ones. Bank account numbers, cards and
    -- balances start as sensitive; an admin's later choice stays.
    insert into private.grid_fields as f
        (table_id, airtable_id, name, type, options, position, sensitive)
      select g.id, x->>'id', left(coalesce(nullif(trim(x->>'name'), ''), 'Column'), 200),
             private.grid_type_of(x->>'type'), private.grid_options_of(x), n::int,
             x->>'name' ~* '(account|a/c) *(no|num)|balance|bal$|bank card'
        from jsonb_array_elements(t->'fields') with ordinality y(x, n)
      on conflict (table_id, airtable_id) do update
        set name = excluded.name, type = excluded.type, options = excluded.options,
            position = excluded.position, deleted_at = null, updated_at = now()
        -- ('table', set below, isn't Airtable's.)
        where (f.name, f.type, f.options - 'table', f.position, f.deleted_at) is distinct from
              (excluded.name, excluded.type, excluded.options, excluded.position, null);
    get diagnostics v_changed = row_count;
    update private.grid_fields f set deleted_at = now(), updated_at = now()
     where f.table_id = g.id and f.deleted_at is null and f.airtable_id is not null
       and not exists (select 1 from jsonb_array_elements(t->'fields') x
                        where x->>'id' = f.airtable_id);
    get diagnostics v_n = row_count;
    if v_changed + v_n > 0 then
      perform private.grid_bump(g.id, true);
    end if;
  end loop;
  -- Links point at the app's own table, once it's here too.
  update private.grid_fields f
     set options = f.options || jsonb_build_object('table', o.id)
    from private.grid_tables o
   where f.type = 'links' and o.airtable_id = f.options->>'airtable_table'
     and f.options->'table' is distinct from to_jsonb(o.id);
  return v_added;
end $$;

create or replace function private.grid_import_schema(p_add text[] default '{}')
returns int language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  r := private.airtable_get('meta/bases/' ||
    (select base_id from private.airtable_config where id = 1) || '/tables');
  if r->>'status' <> '200' then
    raise exception 'airtable_error_%', r->>'status' using errcode = 'P0001';
  end if;
  return private.grid_apply_schema(r#>'{body,tables}', p_add);
end $$;

-- ---- 2. Cells --------------------------------------------------------------

-- What Airtable says ([p]) as it's kept in column [f].
create or replace function private.grid_from_airtable(f private.grid_fields, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  k text := jsonb_typeof(p);
  v jsonb;
begin
  if p is null or k = 'null' then return null; end if;
  case f.type
    when 'choice' then
      select c->'id' into v from jsonb_array_elements(f.options->'choices') c
       where c->'name' = p limit 1;
      return v;
    when 'choices' then
      if k <> 'array' then return null; end if;
      select jsonb_agg(c->'id' order by n) into v
        from jsonb_array_elements(p) with ordinality x(e, n)
        join jsonb_array_elements(f.options->'choices') c on c->'name' = x.e;
      return v;
    when 'datetime' then
      return to_jsonb(to_char((p #>> '{}')::timestamptz at time zone 'UTC',
                              'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
    when 'files' then
      if k <> 'array' then return null; end if;
      -- Not the links: Airtable's stop working after a few hours.
      select jsonb_agg(jsonb_build_object('id', e->>'id', 'name', e->>'filename',
                       'size', e->'size', 'type', e->>'type') order by n) into v
        from jsonb_array_elements(p) with ordinality x(e, n);
      return v;
    when 'links' then
      if k <> 'array' then return null; end if;
      select jsonb_agg(case when jsonb_typeof(e) = 'object' then e->'id' else e end
                       order by n) into v
        from jsonb_array_elements(p) with ordinality x(e, n);
      return v;
    when 'number', 'money' then
      return case when k = 'number' then p end;
    when 'checkbox' then
      return case when p = 'true'::jsonb then p end;
    else
      -- An AI summary is {state, value}; a person {id, email, name}.
      v := case when k = 'object' then coalesce(p->'value', p->'name', p->'email')
                when k = 'string' then p else to_jsonb(p #>> '{}') end;
      return case when coalesce(v #>> '{}', '') <> '' then v end;
  end case;
end $$;

-- Whether what's kept ([p_cell]) still says what Airtable did ([p]). It's
-- turned back the other way round, so a mistake in copying shows.
create or replace function private.grid_same(f private.grid_fields, p jsonb, p_cell jsonb)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if p_cell is null then
    -- Nothing there, an unticked box, no text or an empty list.
    return p is null or p in ('null', 'false', '""', '[]')
        or (jsonb_typeof(p) = 'object'
            and coalesce(p->>'value', p->>'name', p->>'email', '') = '');
  end if;
  if p is null then return false; end if;
  case f.type
    when 'choice' then
      return exists (select 1 from jsonb_array_elements(f.options->'choices') c
                      where c->'id' = p_cell and c->'name' = p);
    when 'choices' then
      select jsonb_agg((select c->'name' from jsonb_array_elements(f.options->'choices') c
                         where c->'id' = e) order by n) into v
        from jsonb_array_elements(p_cell) with ordinality x(e, n);
      return v = p;
    when 'datetime' then
      return date_trunc('second', (p #>> '{}')::timestamptz) = (p_cell #>> '{}')::timestamptz;
    when 'files' then
      return (select jsonb_agg(e->'id' order by n) from jsonb_array_elements(p) with ordinality x(e, n))
           = (select jsonb_agg(e->'id' order by n) from jsonb_array_elements(p_cell) with ordinality x(e, n));
    when 'links' then
      select jsonb_agg(case when jsonb_typeof(e) = 'object' then e->'id' else e end order by n)
        into v from jsonb_array_elements(p) with ordinality x(e, n);
      return v = p_cell;
    else
      return p = p_cell or p #>> '{}' = p_cell #>> '{}'
          or (jsonb_typeof(p) = 'object'
              and p_cell in (p->'value', p->'name', p->'email'));
  end case;
end $$;

-- ---- 3. Records ------------------------------------------------------------

-- Puts the staged records of [p_table] in place, then checks them. Returns
-- {records, added, changed, deleted, differences}.
create or replace function private.grid_apply_staged(p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_new int;
  v_old int;
  v_first boolean;
  v_version bigint;
  v_added int := 0;
  v_changed int := 0;
  v_deleted int := 0;
  v_cells int;
  v_bad int;
  v_sample jsonb;
  s record;
begin
  if (select source from private.grid_tables where id = p_table for update)
       is distinct from 'airtable' then
    raise exception 'table_not_airtable' using errcode = 'P0001';
  end if;
  select count(*) into v_new from private.grid_staged where table_id = p_table;
  select count(*) into v_old from private.grid_rows
   where table_id = p_table and deleted_at is null;
  if v_old >= 20 and v_new < v_old / 2 or v_old > 0 and v_new = 0 then
    raise exception 'airtable_too_few' using errcode = 'P0001';
  end if;
  v_first := not exists (select 1 from private.grid_rows where table_id = p_table);

  update private.grid_staged g
     set cells = coalesce((
       select jsonb_object_agg(f.id::text, x.v)
         from private.grid_fields f
         cross join lateral (select private.grid_from_airtable(f, g.raw->f.airtable_id) v) x
        where f.table_id = p_table and f.deleted_at is null and x.v is not null), '{}')
   where g.table_id = p_table;

  for s in
    select g.rec, g.cells, g.position, g.created_at, r.id, r.cells as old_cells,
           r.deleted_at, r.position as old_position
      from private.grid_staged g
      full join (select * from private.grid_rows where table_id = p_table) r
        on r.rec = g.rec
     where (g.table_id = p_table or g.table_id is null)
  loop
    if s.rec is null then continue; end if;
    if s.id is null then
      v_version := coalesce(v_version, private.grid_bump(p_table));
      insert into private.grid_rows (table_id, rec, cells, position, version, created_at)
        values (p_table, s.rec, s.cells, s.position, v_version, coalesce(s.created_at, now()));
      v_added := v_added + 1;
      -- The first copy isn't hundreds of changes.
      if not v_first then
        perform private.grid_note(p_table, s.rec, 'added', null, '{}', s.cells);
      end if;
    elsif s.cells <> s.old_cells or s.deleted_at is not null
          or s.position <> s.old_position then
      v_version := coalesce(v_version, private.grid_bump(p_table));
      update private.grid_rows
         set cells = s.cells, position = s.position, deleted_at = null,
             version = v_version,
             updated_at = case when s.cells <> s.old_cells then now() else updated_at end,
             updated_by = null
       where id = s.id;
      if s.deleted_at is not null then
        perform private.grid_note(p_table, s.rec, 'restored', null);
      end if;
      if s.cells <> s.old_cells then
        v_changed := v_changed + 1;
        perform private.grid_note(p_table, s.rec, 'changed', null,
          (select jsonb_object_agg(k, v) from jsonb_each(s.old_cells) e(k, v)
            where s.cells->k is distinct from v),
          (select jsonb_object_agg(k, v) from jsonb_each(s.cells) e(k, v)
            where s.old_cells->k is distinct from v));
      end if;
    end if;
  end loop;
  for s in
    select r.id, r.rec from private.grid_rows r
     where r.table_id = p_table and r.deleted_at is null
       and not exists (select 1 from private.grid_staged g
                        where g.table_id = p_table and g.rec = r.rec)
  loop
    v_version := coalesce(v_version, private.grid_bump(p_table));
    update private.grid_rows
       set deleted_at = now(), version = v_version, updated_at = now(), updated_by = null
     where id = s.id;
    perform private.grid_note(p_table, s.rec, 'deleted', null);
    v_deleted := v_deleted + 1;
  end loop;

  -- The check: what's kept, read again, against what Airtable said.
  with c as (
    select g.rec, f.name, f.position,
           private.grid_same(f, g.raw->f.airtable_id, r.cells->f.id::text) as ok
      from private.grid_staged g
      join private.grid_fields f on f.table_id = p_table and f.deleted_at is null
                                and f.airtable_id is not null
      left join private.grid_rows r on r.table_id = p_table and r.rec = g.rec
                                   and r.deleted_at is null
     where g.table_id = p_table)
  select count(*), count(*) filter (where ok is not true),
         coalesce((select jsonb_agg(jsonb_build_object('rec', y.rec, 'column', y.name))
                     from (select rec, name from c where ok is not true
                            order by rec, position limit 20) y), '[]')
    into v_cells, v_bad, v_sample from c;
  -- Nor may there be records Airtable doesn't have.
  v_bad := v_bad + abs(v_new - (select count(*)::int from private.grid_rows
                                 where table_id = p_table and deleted_at is null));
  insert into private.grid_checks as k
      (table_id, day, records, cells, differences, sample)
    values (p_table, (now() at time zone 'Africa/Nairobi')::date,
            v_new, v_cells, v_bad, v_sample)
    on conflict (table_id, day) do update
      set at = now(), records = excluded.records, cells = excluded.cells,
          -- The day's worst: a later good read doesn't hide a bad one.
          sample = case when excluded.differences >= k.differences
                        then excluded.sample else k.sample end,
          differences = greatest(k.differences, excluded.differences);
  delete from private.grid_staged where table_id = p_table;
  return jsonb_build_object('records', v_new, 'added', v_added,
    'changed', v_changed, 'deleted', v_deleted, 'differences', v_bad);
end $$;

-- Reads all of [p_table] from Airtable and puts it in place. What went
-- wrong is kept in grid_imports, and nothing else changes.
create or replace function private.grid_import(p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables;
  v_base text;
  v_offset text;
  v_resp jsonb;
  v_calls int := 0;
  v_pos int := 0;
  v_out jsonb;
  v_error text;
begin
  select * into t from private.grid_tables where id = p_table;
  select base_id into v_base from private.airtable_config where id = 1;
  begin
    if t.source is distinct from 'airtable' or t.airtable_id is null then
      raise exception 'table_not_airtable' using errcode = 'P0001';
    end if;
    delete from private.grid_staged where table_id = p_table;
    loop
      v_calls := v_calls + 1;
      v_resp := private.airtable_get(v_base || '/' || t.airtable_id
        || '?pageSize=100&returnFieldsByFieldId=true'
        || coalesce('&offset=' || extensions.urlencode(v_offset), ''));
      if v_resp->>'status' <> '200' then
        raise exception '%', case v_resp->>'status'
          when '401' then 'airtable_token_rejected' when '403' then 'airtable_token_rejected'
          when '404' then 'airtable_not_found' when '429' then 'airtable_limit'
          else 'airtable_error_' || coalesce(v_resp->>'status', 'none') end
          using errcode = 'P0001';
      end if;
      insert into private.grid_staged (table_id, rec, raw, position, created_at)
        select p_table, x->>'id', coalesce(x->'fields', '{}'), v_pos + n::int,
               (x->>'createdTime')::timestamptz
          from jsonb_array_elements(v_resp#>'{body,records}') with ordinality y(x, n)
        -- A record can move between pages while they're read.
        on conflict (table_id, rec) do update set raw = excluded.raw;
      v_pos := v_pos + 100;
      v_offset := v_resp#>>'{body,offset}';
      exit when v_offset is null;
      if v_calls >= 100 then
        raise exception 'airtable_too_many_pages' using errcode = 'P0001';
      end if;
      perform pg_sleep(0.25); -- Airtable takes 5 a second.
    end loop;
    v_out := private.grid_apply_staged(p_table);
  exception when others then
    v_error := left(sqlerrm, 200);
    -- The calls were made, though all else was taken back.
    insert into private.airtable_usage as u (month, calls)
      values (date_trunc('month', now() at time zone 'Africa/Nairobi')::date, v_calls)
      on conflict (month) do update set calls = u.calls + excluded.calls;
  end;
  insert into private.grid_imports as i (table_id, last_at, last_ok_at, tries, error)
    values (p_table, now(), case when v_error is null then now() end, 1, v_error)
    on conflict (table_id) do update
      set wanted_at = null, last_at = now(),
          last_ok_at = case when v_error is null then now() else i.last_ok_at end,
          tries = case when v_error is null then 0 else i.tries + 1 end,
          error = v_error;
  return coalesce(v_out, jsonb_build_object('error', v_error));
end $$;

-- One step, every minute: an admin's request first; from 3 to 6 am in
-- Kenya the columns, then each table not yet copied that night (tried 3
-- times at most). Mostly there's nothing to do.
create or replace function private.grid_import_next()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := now() at time zone 'Africa/Nairobi';
  v_night boolean := extract(hour from v_local) between 3 and 5;
  v_from timestamptz := (date_trunc('day', v_local) + interval '3 hours')
                        at time zone 'Africa/Nairobi';
  v_table bigint;
  v_error text;
begin
  select i.table_id into v_table
    from private.grid_imports i join private.grid_tables t on t.id = i.table_id
   where t.source = 'airtable' and t.archived_at is null
     and (i.wanted_at is not null
          or v_night and (i.last_at is null or i.last_at < v_from
                          or i.error is not null and i.tries < 3))
   order by i.wanted_at nulls last, i.last_at nulls first, i.table_id limit 1;
  if v_table is null then return null; end if;
  if private.airtable_calls_this_month() >= (private.airtable_budget()->>'stop_changes')::int then
    return jsonb_build_object('skipped', 'budget');
  end if;
  -- The last minute's may still be going.
  if not pg_try_advisory_xact_lock(hashtext('grid_import')) then
    return jsonb_build_object('skipped', 'busy');
  end if;
  if coalesce((select schema_at from private.grid_import_state where id = 1),
              '-infinity') < now() - interval '1 hour' then
    begin
      perform private.grid_import_schema();
    exception when others then
      v_error := left(sqlerrm, 200);
    end;
    -- Tried again in an hour; records are still copied with the columns
    -- known, and what doesn't fit shows in the check.
    update private.grid_import_state
       set schema_at = now(), schema_error = v_error where id = 1;
  end if;
  return private.grid_import(v_table) || jsonb_build_object('table', v_table);
end $$;

-- ---- 4. For admins ---------------------------------------------------------

-- Each copied table: when it was last read, what went wrong, the last
-- check, and how many days in a row had no differences.
create or replace function public.grid_import_status(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  return coalesce((
    select jsonb_agg(jsonb_build_object('table', t.id, 'name', t.name,
        'last_ok_at', i.last_ok_at, 'error', i.error,
        'waiting', i.wanted_at is not null,
        'checked_at', k.at, 'records', k.records, 'cells', k.cells,
        'differences', k.differences, 'sample', coalesce(k.sample, '[]'),
        'clean_days', (
          select count(*) from private.grid_checks c
           where c.table_id = t.id and c.differences = 0
             and c.day > coalesce((select max(b.day) from private.grid_checks b
                                    where b.table_id = t.id and b.differences > 0),
                                  '-infinity'))) order by t.position, t.id)
      from private.grid_tables t
      left join private.grid_imports i on i.table_id = t.id
      left join lateral (select * from private.grid_checks c
                          where c.table_id = t.id order by c.day desc limit 1) k on true
     where t.source = 'airtable'), '[]'::jsonb);
end $$;

-- Asks for a table to be copied again now (within a minute or so).
create or replace function public.grid_import_now(p_token text, p_table bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  if not exists (select 1 from private.grid_tables
                  where id = p_table and source = 'airtable') then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
  insert into private.grid_imports as i (table_id, wanted_at) values (p_table, now())
    on conflict (table_id) do update set wanted_at = coalesce(i.wanted_at, now()), tries = 0;
end $$;

-- ---- 5. Who may call what, and when it runs --------------------------------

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
  if to_regnamespace('cron') is not null then
    perform cron.schedule('grid-import', '* * * * *', 'select private.grid_import_next()');
  end if;
end $$;
