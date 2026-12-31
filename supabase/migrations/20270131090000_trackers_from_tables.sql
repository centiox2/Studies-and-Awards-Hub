-- Applications and Student tracker come from the app's own tables.
--
-- Until now each asked Airtable by itself, every five minutes and again in
-- full, for records the Tables page already keeps. Now they're filled from
-- those tables:
--   * what changes in a table shows in its tracker within a minute, with
--     nothing asked of Airtable,
--   * while Airtable is still in charge of a table (its "source"), the
--     table is read from there as before, once for both, and a change made
--     in Student tracker goes there first, the way it does on Tables,
--   * once a table is the app's own (source 'app'), its tracker needs
--     nothing from Airtable at all.
-- The names and shapes the apps already in use ask for stay the same.

alter table private.student_state add column if not exists table_version text;
alter table private.airtable_state add column if not exists table_version text;

-- ---- 1. A tracker's table ---------------------------------------------------

-- The table known as [p_airtable] in Airtable; nothing when it's gone.
create or replace function private.tracker_table(p_airtable text)
returns private.grid_tables language sql stable security definer set search_path = '' as $$
  select t from private.grid_tables t
   where t.airtable_id = p_airtable and t.practice_of is null and t.archived_at is null
   order by t.id limit 1;
$$;

-- Changes whenever something in the table does; null when there's none.
create or replace function private.tracker_version(p_table bigint)
returns text language sql stable security definer set search_path = '' as $$
  select concat_ws(':', p_table, v.version, v.schema_version)
    from private.grid_versions v where v.table_id = p_table;
$$;

-- What Student tracker can't do without, even in a column that only those
-- who manage the table see on Tables.
create or replace function private.tracker_basics()
returns text[] language sql immutable set search_path = '' as $$
  select array['Student Name', 'POC', 'Assigned department', 'Status'];
$$;

-- The records of [p_table] in its order, each cell as Airtable says it:
-- options by name, and nothing for an empty one. [p_only]: just these
-- columns, called by their Airtable id; without it all of them, by name.
create or replace function private.tracker_rows(
  p_table bigint, p_only text[] default null, p_recs text[] default null)
returns table (rec text, pos int, fields jsonb)
language sql stable security definer set search_path = '' as $$
  select r.rec, (row_number() over (order by r.position, r.id) - 1)::int,
         coalesce((
           select jsonb_object_agg(case when p_only is null then f.name else f.airtable_id end, x.v)
             from jsonb_each(r.cells) e
             join private.grid_fields f
               on f.table_id = p_table and f.deleted_at is null and f.id::text = e.key
             cross join lateral (select private.grid_to_airtable(f, e.value) as v) x
            where x.v not in ('null', 'false', '""', '[]')
              and case when p_only is null
                       then not f.sensitive or f.name = any (private.tracker_basics())
                       else f.airtable_id = any (p_only) end), '{}')
    from private.grid_rows r
   where r.table_id = p_table and r.deleted_at is null
     and (p_recs is null or r.rec = any (p_recs));
$$;

-- The table's columns as Student tracker knows them.
create or replace function private.tracker_columns(p_table bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'name', f.name,
           'type', case f.type
             when 'text' then 'singleLineText'
             when 'long_text' then 'multilineText'
             when 'choice' then 'singleSelect'
             when 'choices' then 'multipleSelects'
             when 'datetime' then 'dateTime'
             when 'money' then 'currency'
             when 'phone' then 'phoneNumber'
             when 'files' then 'multipleAttachments'
             when 'links' then 'multipleRecordLinks'
             else f.type end,
           'choices', case when f.type in ('choice', 'choices') then (
             select jsonb_agg(jsonb_build_object('name', c->>'name', 'color', c->>'color') order by n)
               from jsonb_array_elements(f.options->'choices') with ordinality x(c, n)) end))
         order by f.position, f.id), '[]')
    from private.grid_fields f
   where f.table_id = p_table and f.deleted_at is null
     and (not f.sensitive or f.name = any (private.tracker_basics()));
$$;

create or replace function private.airtable_error_code(p_error text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_error is null then null
    when split_part(p_error, ':', 1) in (
      'airtable_token_rejected', 'no_airtable_token', 'airtable_not_found',
      'airtable_limit', 'airtable_budget', 'airtable_empty', 'airtable_too_many_pages',
      'airtable_unreachable', 'tracker_table_missing'
    ) then split_part(p_error, ':', 1)
    else 'airtable_sync_failed' end;
$$;

-- When what the table holds was last known to be right.
create or replace function private.tracker_fresh(t private.grid_tables)
returns timestamptz language sql stable security definer set search_path = '' as $$
  select case when t.source = 'app' then now() else (
    select greatest(i.changes_from, i.last_ok_at)
      from private.grid_imports i where i.table_id = t.id) end;
$$;

-- What's wrong with reading the table from Airtable, if anything.
create or replace function private.tracker_trouble(t private.grid_tables)
returns text language sql stable security definer set search_path = '' as $$
  select case
    when t.source = 'app' then null
    when i.error is not null then private.airtable_error_code(i.error)
    when i.changes_tried_at > coalesce(greatest(i.changes_from, i.last_ok_at), '-infinity')
                              + interval '15 minutes' then 'airtable_sync_failed' end
    from (select 1) one left join private.grid_imports i on i.table_id = t.id;
$$;

-- ---- 2. Student tracker -----------------------------------------------------

create or replace function private.students_fetch(p_full boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables;
  -- Before the records are read: what changes meanwhile is read next time.
  v_version text;
  v_changed int;
  v_total int;
begin
  t := private.tracker_table((select table_id from private.student_config where id = 1));
  if t.id is null then
    raise exception 'tracker_table_missing' using errcode = 'P0001';
  end if;
  v_version := private.tracker_version(t.id);
  if not exists (select 1 from private.grid_rows where table_id = t.id and deleted_at is null)
     and exists (select 1 from private.students) then
    -- A table that's suddenly empty never wipes the tracker.
    raise exception 'airtable_empty' using errcode = 'P0001';
  end if;
  -- The columns first: the students' own summary goes by them.
  update private.student_state s set columns = c.columns
    from (select private.tracker_columns(t.id) as columns) c
   where s.id = 1 and s.columns is distinct from c.columns;
  with now_rows as materialized (
    select * from private.tracker_rows(t.id)
  ), before as materialized (
    select rec_id, st.fields from private.students st
  ), written as (
    insert into private.students as st (rec_id, fields, position, read_at)
      select n.rec, n.fields, n.pos, now() from now_rows n
      on conflict (rec_id) do update
        set fields = excluded.fields, position = excluded.position, read_at = excluded.read_at
        where st.fields is distinct from excluded.fields
           or st.position is distinct from excluded.position
  )
  select count(*) filter (where b.fields is distinct from n.fields), count(*)
    into v_changed, v_total
    from now_rows n left join before b on b.rec_id = n.rec;
  delete from private.students st where not exists (
    select 1 from private.grid_rows r
     where r.table_id = t.id and r.rec = st.rec_id and r.deleted_at is null);
  update private.student_state set table_version = v_version where id = 1;
  return jsonb_build_object('calls', 0, 'full', p_full, 'total', v_total,
    'read', case when p_full then v_total else v_changed end);
end $$;

-- How it went, for the page and Settings: [p_error] of filling it in, or
-- else what's wrong with reading the table. Written only when it differs.
create or replace function private.students_note(p_error text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables;
  v_error text;
  v_ok timestamptz;
begin
  t := private.tracker_table((select table_id from private.student_config where id = 1));
  v_error := coalesce(private.airtable_error_code(p_error),
                      case when t.id is not null then private.tracker_trouble(t) end);
  v_ok := case when p_error is null and t.id is not null then private.tracker_fresh(t) end;
  update private.student_state s
     set last_error = v_error,
         last_error_at = case when v_error is null then s.last_error_at
                              when s.last_error is distinct from v_error then now()
                              else s.last_error_at end,
         last_ok_at = greatest(s.last_ok_at, v_ok),
         last_full_at = coalesce((select i.last_ok_at from private.grid_imports i
                                   where i.table_id = t.id and t.source = 'airtable'),
                                 s.last_full_at)
   where s.id = 1 and (s.last_error is distinct from v_error
                       or s.last_ok_at is null or v_ok > s.last_ok_at);
end $$;

create or replace function private.students_run(p_full boolean, p_manual boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r jsonb;
  v_error text;
begin
  -- One at a time; what waited finds the work done.
  perform pg_advisory_xact_lock(hashtext('students_sync'));
  begin
    r := private.students_fetch(p_full);
  exception when others then
    get stacked diagnostics v_error = message_text;
    perform private.students_note(v_error);
    return jsonb_build_object('error', private.airtable_error_code(v_error));
  end;
  perform private.students_note(null);
  perform private.student_stage_snapshot();
  return r;
end $$;

-- ---- 3. Applications --------------------------------------------------------

create or replace function private.airtable_fetch(p_full boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.airtable_config;
  t private.grid_tables;
  v_version text;
  v_changed int;
  v_total int;
  v_who text;
begin
  select * into c from private.airtable_config where id = 1;
  t := private.tracker_table(c.table_id);
  if t.id is null then
    raise exception 'tracker_table_missing' using errcode = 'P0001';
  end if;
  v_version := private.tracker_version(t.id);
  if not exists (select 1 from private.grid_rows where table_id = t.id and deleted_at is null)
     and exists (select 1 from private.airtable_records) then
    raise exception 'airtable_empty' using errcode = 'P0001';
  end if;
  v_who := c.fields->>'status_editor';
  with now_rows as materialized (
    -- Airtable gives a person as {name}; the table keeps the name.
    select r.rec, r.pos, case when jsonb_typeof(r.fields->v_who) = 'string'
        then r.fields || jsonb_build_object(v_who, jsonb_build_object('name', r.fields->v_who))
        else r.fields end as fields
      from private.tracker_rows(t.id,
             array(select value from jsonb_each_text(c.fields))) r
  ), before as materialized (
    select rec_id, a.fields from private.airtable_records a
  ), written as (
    insert into private.airtable_records as a (rec_id, fields, position, read_at)
      select n.rec, n.fields, n.pos, now() from now_rows n
      on conflict (rec_id) do update
        set fields = excluded.fields, position = excluded.position, read_at = excluded.read_at
        where a.fields is distinct from excluded.fields
           or a.position is distinct from excluded.position
  )
  select count(*) filter (where b.fields is distinct from n.fields), count(*)
    into v_changed, v_total
    from now_rows n left join before b on b.rec_id = n.rec;
  delete from private.airtable_records a where not exists (
    select 1 from private.grid_rows r
     where r.table_id = t.id and r.rec = a.rec_id and r.deleted_at is null);
  update private.airtable_state set table_version = v_version where id = 1;
  return jsonb_build_object('calls', 0, 'read', v_changed, 'full', p_full);
end $$;

create or replace function private.applications_note(p_error text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables;
  v_error text;
  v_ok timestamptz;
begin
  t := private.tracker_table((select table_id from private.airtable_config where id = 1));
  v_error := coalesce(private.airtable_error_code(p_error),
                      case when t.id is not null then private.tracker_trouble(t) end);
  v_ok := case when p_error is null and t.id is not null then private.tracker_fresh(t) end;
  update private.airtable_state s
     set last_error = v_error,
         last_error_at = case when v_error is null then s.last_error_at
                              when s.last_error is distinct from v_error then now()
                              else s.last_error_at end,
         last_ok_at = greatest(s.last_ok_at, v_ok),
         last_full_at = coalesce((select i.last_ok_at from private.grid_imports i
                                   where i.table_id = t.id and t.source = 'airtable'),
                                 s.last_full_at)
   where s.id = 1 and (s.last_error is distinct from v_error
                       or s.last_ok_at is null or v_ok > s.last_ok_at);
end $$;

create or replace function private.airtable_run(p_kind text, p_label text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_fetch jsonb;
  v_result jsonb;
  v_error text;
begin
  if not coalesce((select enabled from private.airtable_config where id = 1), false) then
    return jsonb_build_object('skipped', 'disabled');
  end if;
  if not pg_try_advisory_xact_lock(hashtext('airtable_sync')) then
    return jsonb_build_object('skipped', 'busy');
  end if;
  update private.airtable_state set last_run_at = now(), last_kind = p_kind where id = 1;
  begin
    v_fetch := private.airtable_fetch(p_kind = 'full');
    v_result := private.applications_apply(p_label) || v_fetch;
    update private.airtable_state set last_result = v_result where id = 1;
  exception when others then
    get stacked diagnostics v_error = message_text;
    perform private.applications_note(v_error);
    return jsonb_build_object('error', v_error);
  end;
  perform private.applications_note(null);
  return v_result;
end $$;

-- ---- 4. When ----------------------------------------------------------------

-- Each minute: a tracker whose table changed is filled in again. In
-- working hours (8 am to 7 pm in Kenya, Monday to Saturday) the tables
-- still read from Airtable are looked at every five minutes, as if someone
-- had them open.
create or replace function private.trackers_refresh()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_apps private.grid_tables;
  v_students private.grid_tables;
begin
  v_apps := private.tracker_table((select table_id from private.airtable_config
                                    where id = 1 and enabled));
  v_students := private.tracker_table((select table_id from private.student_config where id = 1));
  if extract(isodow from now() at time zone 'UTC') <= 6
     and extract(hour from now() at time zone 'UTC') between 5 and 15 then
    -- "Seen" for one more minute only: that's one read, not three.
    update private.grid_imports i
       set seen_at = greatest(i.seen_at, now() - interval '50 seconds')
      from private.grid_tables g
     where g.id = i.table_id and g.source = 'airtable' and g.id in (v_apps.id, v_students.id)
       and (i.changes_tried_at is null or i.changes_tried_at < now() - interval '270 seconds');
  end if;
  if private.tracker_version(v_students.id) is distinct from
     (select table_version from private.student_state where id = 1)
     or v_students.id is null then
    perform private.students_run(false);
  else
    perform private.students_note(null);
    -- The history of how many are where has every day, changed or not.
    if not exists (select 1 from private.student_stage_days where day = private.today()) then
      perform private.student_stage_snapshot();
    end if;
  end if;
  if exists (select 1 from private.airtable_config where id = 1 and enabled) then
    if private.tracker_version(v_apps.id) is distinct from
       (select table_version from private.airtable_state where id = 1)
       or v_apps.id is null then
      perform private.airtable_run('changes',
        case when v_apps.source = 'app' then 'Applications Tracker' else 'Airtable' end);
    else
      perform private.applications_note(null);
    end if;
  end if;
end $$;

-- "Sync now": reads what changed in Airtable, when it's still in charge;
-- [p_full] asks for all of it, which follows within minutes. False when
-- Airtable couldn't be read.
create or replace function private.tracker_read_now(p_airtable text, p_full boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables := private.tracker_table(p_airtable);
  v_tried timestamptz;
  v_ok boolean;
begin
  if t.id is null or t.source <> 'airtable' then return true; end if;
  select changes_tried_at into v_tried from private.grid_imports where table_id = t.id;
  update private.grid_imports
     set seen_at = now(),
         changes_tried_at = case when changes_tried_at > now() - interval '10 seconds'
                                 then changes_tried_at end
   where table_id = t.id;
  perform private.grid_changes_next();
  select i.changes_tried_at is null or i.changes_tried_at is not distinct from v_tried
         or i.wanted_at is not null
         or greatest(i.changes_from, i.last_ok_at) >= i.changes_tried_at into v_ok
    from private.grid_imports i where i.table_id = t.id;
  if p_full then
    update private.grid_imports set wanted_at = coalesce(wanted_at, now()), tries = 0
     where table_id = t.id;
  end if;
  return coalesce(v_ok, true);
end $$;

create or replace function public.students_sync_now(p_token text, p_full boolean default false)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '30s' as $$
declare
  a record;
  v_table text := (select table_id from private.student_config where id = 1);
  v_ok boolean;
  r jsonb;
begin
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'no_access' using errcode = '42501';
  end if;
  if (private.tracker_table(v_table)).source = 'airtable'
     and private.airtable_calls_this_month() >=
         (private.airtable_budget()->>'students_manual')::int then
    return jsonb_build_object('skipped', 'budget',
                              'calls_this_month', private.airtable_calls_this_month());
  end if;
  v_ok := private.tracker_read_now(v_table, p_full);
  r := private.students_run(p_full, true);
  if not v_ok and not r ? 'error' then
    return jsonb_build_object('error', 'airtable_sync_failed');
  end if;
  return r || jsonb_build_object('tables', true);
end $$;

create or replace function public.airtable_sync_now(p_token text, p_full boolean default false)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '30s' as $$
declare
  r text := private.token_role(p_token);
  v_table text := (select table_id from private.airtable_config where id = 1);
  v_theirs boolean := coalesce((private.tracker_table(v_table)).source = 'airtable', false);
  v_ok boolean;
  result jsonb;
begin
  if r not in ('admin', 'admin_team') or (p_full and r <> 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_theirs and private.airtable_calls_this_month() >=
                  (private.airtable_budget()->>'stop_manual')::int then
    raise exception 'airtable_budget' using errcode = 'P0001';
  end if;
  if v_theirs and p_full then
    begin
      perform private.airtable_refresh_status_fields();
    exception when others then
      -- Metadata is optional. A metadata outage must never prevent a sync.
      null;
    end;
  end if;
  v_ok := private.tracker_read_now(v_table, p_full);
  result := private.airtable_run(case when p_full then 'full' else 'changes' end,
    case when v_theirs then 'Airtable (Sync now)' else 'Applications Tracker' end);
  if result ? 'error' then
    return jsonb_build_object('error', private.airtable_error_code(result->>'error'));
  end if;
  if not v_ok then
    return jsonb_build_object('error', 'airtable_sync_failed');
  end if;
  return result || jsonb_build_object('tables', true);
end $$;

-- ---- 5. Changing a student --------------------------------------------------

-- grid_save's own part, for those already allowed ([p_level]) to change a
-- table that's the app's own.
create or replace function private.grid_save_here(
  p_user bigint, p_level int, p_table bigint, p_rec text, p_changes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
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
  perform private.grid_open(p_table);
  p_changes := private.grid_new_in_changes(p_table, p_level, p_changes, true);
  perform private.grid_hold(p_table, array(select jsonb_object_keys(p_changes)));
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec for update;
  if r.id is null or r.deleted_at is not null then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
  v_cells := r.cells;
  for k, c in select * from jsonb_each(p_changes) loop
    select * into f from private.grid_fields
     where table_id = p_table and id::text = k and deleted_at is null
       and (p_level = 3 or not sensitive);
    if f.id is null then
      raise exception 'unknown_column' using errcode = '22023';
    end if;
    v_now := r.cells->k;
    v_to := case when f.type = 'files'
                 then private.grid_files_clean(p_table, p_rec, k, v_now, c->'to')
                 else private.grid_clean(f, c->'to') end;
    continue when v_now is not distinct from v_to;
    -- An unticked box is an empty cell.
    if v_now is distinct from nullif(nullif(c->'from', 'null'), 'false') then
      v_conflicts := v_conflicts || jsonb_build_object(k, v_now);
      continue;
    end if;
    if f.type = 'links' then
      perform private.grid_require_link(p_user, f);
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
           updated_at = now(), updated_by = p_user
     where id = r.id;
    perform private.grid_note(p_table, r.rec, 'changed', p_user, v_before, v_after);
    for f in select * from private.grid_fields
              where table_id = p_table and type = 'links'
                and (v_before ? id::text or v_after ? id::text) order by id loop
      perform private.grid_link_back(f, r.rec, v_before->f.id::text, v_after->f.id::text, p_user);
    end loop;
    -- A table linked to itself may have changed this record again.
    select * into r from private.grid_rows where id = r.id;
  end if;
  return jsonb_build_object('row', private.grid_row_json(r, p_level),
                            'conflicts', v_conflicts);
end $$;

create or replace function public.grid_save(
  p_token text, p_table bigint, p_rec text, p_changes jsonb)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
begin
  if jsonb_typeof(p_changes) is distinct from 'object' then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  if (select source from private.grid_tables where id = p_table) = 'airtable' then
    return private.grid_save_airtable(me, v_level, p_table, p_rec, p_changes);
  end if;
  return private.grid_save_here(me, v_level, p_table, p_rec, p_changes);
end $$;

-- The table's column called [p_name].
create or replace function private.tracker_field(p_table bigint, p_name text)
returns private.grid_fields language sql stable security definer set search_path = '' as $$
  select f from private.grid_fields f
   where f.table_id = p_table and f.name = p_name and f.deleted_at is null
   order by f.position, f.id limit 1;
$$;

-- Changes one record: [p_fields] by the columns' names, as Airtable says
-- them, and [p_note] at the top of its notes. Who may was asked already.
-- A cell someone changed in between takes the newer value, and nothing
-- written in the notes is lost: the note goes on top of what's there, once.
create or replace function private.tracker_save(
  p_user bigint, t private.grid_tables, p_rec text, p_fields jsonb, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  f private.grid_fields;
  r private.grid_rows;
  v_left jsonb := p_fields || case when p_note <> '' then jsonb_build_object('Notes', null)
                                   else '{}' end;
  v_changes jsonb;
  v_conflicts jsonb;
  v_to jsonb;
  k text;
  val jsonb;
begin
  for i in 1 .. 3 loop
    select * into r from private.grid_rows
     where table_id = t.id and rec = p_rec and deleted_at is null;
    if r.id is null then
      raise exception 'unknown_record' using errcode = 'P0001';
    end if;
    v_changes := '{}';
    for k, val in select * from jsonb_each(v_left) loop
      f := private.tracker_field(t.id, k);
      if f.id is null then
        raise exception 'airtable_bad_value' using errcode = 'P0001';
      end if;
      if k = 'Notes' and p_note <> '' then
        val := r.cells->f.id::text;
        -- Sent once more because the first answer never came: already there.
        v_to := case when coalesce(split_part(val #>> '{}', E'\n', 1), '') = p_note then val
                     else to_jsonb(p_note || coalesce(E'\n' || nullif(val #>> '{}', ''), '')) end;
      else
        v_to := private.grid_from_airtable(f, val);
        if v_to is null and val <> 'null' then
          raise exception 'airtable_bad_value' using errcode = 'P0001';
        end if;
      end if;
      v_changes := v_changes || jsonb_build_object(f.id::text,
        jsonb_build_object('from', r.cells->f.id::text, 'to', v_to));
    end loop;
    if t.source = 'airtable' then
      v_conflicts := private.grid_save_airtable(p_user, 3, t.id, p_rec, v_changes)->'conflicts';
    else
      v_conflicts := private.grid_save_here(p_user, 3, t.id, p_rec, v_changes)->'conflicts';
    end if;
    -- What was saved is done; the rest once more, from what's there now.
    select coalesce(jsonb_object_agg(e.key, e.value), '{}') into v_left
      from jsonb_each(v_left) e
     where v_conflicts ? (private.tracker_field(t.id, e.key)).id::text;
    exit when v_left = '{}';
  end loop;
  if v_left <> '{}' then
    raise exception 'airtable_limit' using errcode = 'P0001';
  end if;
end $$;

-- These students as their table has them now.
create or replace function private.students_take(t private.grid_tables, p_recs text[])
returns void language sql security definer set search_path = '' as $$
  update private.students st set fields = n.fields, read_at = now()
    from private.tracker_rows(t.id, null, p_recs) n
   where st.rec_id = n.rec;
$$;

create or replace function public.students_update(
  p_token text,
  p_id text,
  p_note text default null,
  p_status text default null,
  p_steps jsonb default null,
  p_contact text default null
) returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  a record;
  st private.students;
  s private.student_state;
  t private.grid_tables;
  v_fields jsonb := '{}';
  v_old jsonb := '{}';
  v_note text := btrim(regexp_replace(coalesce(p_note, ''), '\s+', ' ', 'g'));
  v_first text;
  v_code text;
  k text;
  val jsonb;
  v_type text;
begin
  if p_status is not null or p_steps is not null or p_contact is not null then
    perform private.require_action(p_token, 'edit_students');
  end if;
  select * into a from private.student_access(p_token);
  select * into st from private.students where rec_id = p_id;
  if not found then
    raise exception 'unknown_student' using errcode = 'P0001';
  end if;
  if not (a.sees_all or coalesce(private.student_contact_user(st.contact) = a.uid, false)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  t := private.tracker_table((select table_id from private.student_config where id = 1));
  if t.id is null then
    raise exception 'tracker_table_missing' using errcode = 'P0001';
  end if;
  select * into s from private.student_state where id = 1;

  if p_status is not null then
    if not (p_status = any (private.student_choices('Status'))) then
      raise exception 'bad_status' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object('Status', p_status);
    v_old := v_old || jsonb_build_object('Status', st.fields->'Status');
  end if;

  if p_contact is not null then
    if not a.manages then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    if not (p_contact = any (private.student_choices('POC'))) then
      raise exception 'bad_contact' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object('POC', p_contact);
    v_old := v_old || jsonb_build_object('POC', st.fields->'POC');
  end if;

  for k, val in select * from jsonb_each(coalesce(p_steps, '{}')) loop
    select x->>'type' into v_type from jsonb_array_elements(s.columns) x
     where x->>'name' = k;
    if v_type is distinct from 'date' then
      raise exception 'bad_step' using errcode = 'P0001';
    end if;
    if jsonb_typeof(val) = 'string' then
      if (val #>> '{}') !~ '^\d{4}-\d{2}-\d{2}$'
         or private.safe_date(substr(val #>> '{}', 1, 4)::int,
                              substr(val #>> '{}', 6, 2)::int,
                              substr(val #>> '{}', 9, 2)::int) is null then
        raise exception 'bad_date' using errcode = 'P0001';
      end if;
    elsif jsonb_typeof(val) <> 'null' then
      raise exception 'bad_date' using errcode = 'P0001';
    end if;
    v_fields := v_fields || jsonb_build_object(k, val);
    v_old := v_old || jsonb_build_object(k, st.fields->k);
  end loop;

  if v_note <> '' then
    if length(v_note) > 1000 then
      raise exception 'note_too_long' using errcode = 'P0001';
    end if;
    select split_part(btrim(full_name), ' ', 1) into v_first
      from private.app_users where id = a.uid;
    v_old := v_old || jsonb_build_object('Notes', null);
  end if;

  if v_fields = '{}' and v_note = '' then
    raise exception 'nothing_to_change' using errcode = 'P0001';
  end if;

  begin
    perform private.tracker_save(a.uid, t, p_id, v_fields, case when v_note <> '' then
      to_char((now() at time zone 'Africa/Nairobi')::date, 'DD/MM/YYYY')
      || case when coalesce(v_first, '') = '' then '' else ' ' || v_first end
      || ' - ' || v_note else '' end);
  exception when others then
    get stacked diagnostics v_code = message_text;
    -- In the words the page knows.
    raise exception '%', case
        when v_code in ('unknown_record', 'airtable_gone') then 'unknown_student'
        when v_code in ('airtable_columns', 'airtable_only', 'unknown_choice', 'bad_value')
          then 'airtable_bad_value'
        else v_code end using errcode = 'P0001';
  end;
  perform private.students_take(t, array[p_id]);
  select * into st from private.students where rec_id = p_id;
  perform private.student_audit(a.uid, p_id, v_old,
    v_fields || case when v_note <> '' then jsonb_build_object('Notes', v_note) else '{}' end);
  return jsonb_build_object(
    'id', p_id,
    'notes', st.fields->'Notes',
    'note_day', st.note_day);
end $$;

create or replace function public.students_reassign(p_token text, p_ids text[], p_contact text)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '55s' as $$
declare
  a record;
  t private.grid_tables;
  f private.grid_fields;
  v_ids text[];
  v_id text;
  v_got jsonb := '[]';
  v_resp jsonb;
  rec jsonb;
  i int := 1;
begin
  perform private.require_action(p_token, 'edit_students');
  select * into a from private.student_access(p_token);
  if not a.manages then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if not (p_contact = any (private.student_choices('POC'))) then
    raise exception 'bad_contact' using errcode = 'P0001';
  end if;
  t := private.tracker_table((select table_id from private.student_config where id = 1));
  f := private.tracker_field(t.id, 'POC');
  if f.id is null then
    raise exception 'tracker_table_missing' using errcode = 'P0001';
  end if;
  select array_agg(distinct st.rec_id order by st.rec_id) into v_ids
    from private.students st join private.grid_rows r
      on r.table_id = t.id and r.rec = st.rec_id and r.deleted_at is null
   where st.rec_id = any (coalesce(p_ids, '{}'));
  if v_ids is null then
    return jsonb_build_object('changed', 0);
  end if;
  if cardinality(v_ids) > 100 then
    raise exception 'too_many' using errcode = 'P0001';
  end if;
  if t.source = 'airtable' then
    if private.airtable_calls_this_month() + (cardinality(v_ids) + 9) / 10 >=
       (private.airtable_budget()->>'students_manual')::int then
      raise exception 'airtable_budget' using errcode = 'P0001';
    end if;
    -- Ten at a time, and nothing of ours is held while Airtable is asked.
    while i <= cardinality(v_ids) loop
      v_resp := private.grid_call('PATCH',
        (select base_id from private.airtable_config where id = 1) || '/' || t.airtable_id,
        jsonb_build_object('returnFieldsByFieldId', true, 'records', (
          select jsonb_agg(jsonb_build_object('id', x, 'fields',
                             jsonb_build_object(f.airtable_id, p_contact)))
            from unnest(v_ids[i : i + 9]) x)));
      perform private.grid_call_check(v_resp, true);
      v_got := v_got || (v_resp#>'{body,records}');
      i := i + 10;
      if i <= cardinality(v_ids) then perform pg_sleep(0.2); end if;
    end loop;
    perform 1 from private.grid_tables where id = t.id for share;
    for rec in select value from jsonb_array_elements(v_got) loop
      perform private.grid_take(t.id, rec->>'id', coalesce(rec->'fields', '{}'), null,
                                a.uid, array[f.id::text]);
    end loop;
  else
    foreach v_id in array v_ids loop
      perform private.tracker_save(a.uid, t, v_id, jsonb_build_object('POC', p_contact), '');
    end loop;
  end if;
  perform private.students_take(t, v_ids);
  foreach v_id in array v_ids loop
    perform private.student_audit(a.uid, v_id, '{}', jsonb_build_object('POC', p_contact));
  end loop;
  return jsonb_build_object('changed', cardinality(v_ids));
end $$;

-- ---- 6. What the pages are told ---------------------------------------------

-- Where a student is on Tables, to open them there; and in Airtable only
-- while it's in charge.
do $$
begin
  if position('tracker_table' in pg_get_functiondef(
       'public.students_read(text,text,boolean)'::regprocedure)) = 0 then
    perform private.patch_function('public.students_read(text,text,boolean)', array[
      ['''airtable'', (select ac.base_id',
       $t$'table', (select jsonb_build_object('id', t.id, 'source', t.source)
                from private.student_config c,
                     lateral private.tracker_table(c.table_id) t
               where c.id = 1 and t.id is not null),
    'airtable', (select ac.base_id$t$],
      ['where ac.id = 1',
       $t$where ac.id = 1
                    and (private.tracker_table(c.table_id)).source is distinct from 'app'$t$]]);
  end if;
end $$;

create or replace function public.airtable_status(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s private.airtable_state;
  st private.student_state;
  b jsonb := private.airtable_budget();
  r text := private.token_role(p_token);
  v_apps private.grid_tables;
  v_students private.grid_tables;
begin
  select * into s from private.airtable_state where id = 1;
  select * into st from private.student_state where id = 1;
  v_apps := private.tracker_table((select table_id from private.airtable_config where id = 1));
  v_students := private.tracker_table((select table_id from private.student_config where id = 1));
  return jsonb_build_object(
    'enabled', coalesce((select enabled from private.airtable_config where id = 1), false),
    -- Both are filled from the app's tables; who is in charge of each.
    'tables', true,
    'source', v_apps.source,
    'last_ok_at', s.last_ok_at,
    'last_full_at', s.last_full_at,
    'last_run_at', s.last_run_at,
    'last_result', (select jsonb_object_agg(k, s.last_result->k)
      from unnest(array['added','changed','removed','total','calls','pages']) as fields(k)
      where jsonb_typeof(s.last_result->k) = 'number'),
    'last_error', private.airtable_error_code(s.last_error),
    'last_error_at', s.last_error_at,
    'calls_this_month', private.airtable_calls_this_month(),
    'limit', (b->>'limit')::int,
    'slow_at', (b->>'slow')::int,
    'stop_at', (b->>'stop_changes')::int,
    'manual_stop_at', (b->>'stop_manual')::int,
    -- Student tracker's own (the admin's health view).
    'students', case when r = 'admin' and st.id is not null then jsonb_build_object(
      'source', v_students.source,
      'last_ok_at', st.last_ok_at,
      'last_full_at', st.last_full_at,
      'last_error', private.airtable_error_code(st.last_error),
      'last_error_at', st.last_error_at,
      'count', (select count(*) from private.students)) end);
end $$;

-- ---- 7. Tidying up ----------------------------------------------------------

do $$
declare
  f record;
  j text;
begin
  if to_regnamespace('cron') is not null then
    foreach j in array array['airtable-changes', 'airtable-nightly',
                             'students-changes', 'students-weekly'] loop
      if exists (select 1 from cron.job where jobname = j) then
        perform cron.unschedule(j);
      end if;
    end loop;
    perform cron.schedule('trackers-refresh', '* * * * *', 'select private.trackers_refresh()');
  end if;
  drop function if exists private.airtable_scheduled(text);
  drop function if exists private.students_scheduled(text);
  drop function if exists private.students_read_columns();
  drop function if exists private.airtable_send(text, text, jsonb);
  drop function if exists private.airtable_write_check(jsonb);

  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('tracker_table', 'tracker_version',
                    'tracker_rows', 'tracker_basics', 'tracker_columns', 'tracker_fresh',
                    'tracker_trouble', 'tracker_field', 'tracker_save', 'tracker_read_now',
                    'trackers_refresh', 'students_fetch', 'students_note', 'students_run',
                    'students_take', 'airtable_fetch', 'airtable_run', 'applications_note',
                    'airtable_error_code', 'grid_save_here')
               or n.nspname = 'public' and p.proname in ('grid_save', 'students_sync_now',
                    'airtable_sync_now', 'airtable_status', 'students_update', 'students_reassign')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
