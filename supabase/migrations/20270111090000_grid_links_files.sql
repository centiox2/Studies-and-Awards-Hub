-- Links between tables, and files (docs/tables.md, T5).
--
-- Links
-- * Both tables of a link show it. Changing it in one changes the other
--   with it (private.grid_link_back), when the app is in charge of both.
-- * Only someone who may see the other table can change links to it.
-- * A practice copy of a table linked to itself links to itself too, never
--   to the real one.
--
-- Files
-- * A cell holds what each file is called, not where it is: that's in
--   private.grid_files, which nothing sends to the app.
-- * Files live in the office Google Drive, in one folder per table inside
--   a folder nobody reaches from the app any other way. The google-drive
--   function puts them there and opens them, asking the drive_grid_*
--   functions here who may (service role only).
-- * Airtable's files are copied there a few at a time, every 5 minutes
--   while there are any. Until one is copied it opens from Airtable.
-- * Taking a file off a record leaves it in Drive, so it can be put back.
-- Safe to run again.

-- ---- 1. What is kept -------------------------------------------------------

create table if not exists private.grid_files (
  -- Airtable's id for the file, or one of the app's ("fil…").
  id text primary key check (id ~ '^[A-Za-z0-9]{6,40}$'),
  table_id bigint references private.grid_tables (id) on delete set null,
  drive_id text,
  -- Already in the office Drive: linked, not put there.
  linked boolean not null default false,
  added_by bigint references private.app_users (id) on delete set null,
  copied_at timestamptz,
  -- Copying from Airtable: how often it was tried, and what went wrong.
  tries int not null default 0,
  tried_at timestamptz,
  error text,
  created_at timestamptz not null default now()
);
create index if not exists grid_files_table_idx on private.grid_files (table_id);
create index if not exists grid_files_added_idx on private.grid_files (added_by);
alter table private.grid_files enable row level security;
revoke all on private.grid_files from public, anon, authenticated;

-- The Drive folder of the tables' files, and each table's own in it.
alter table private.drive_account add column if not exists tables_id text;
alter table private.grid_tables add column if not exists drive_folder text;

-- ---- 2. Links --------------------------------------------------------------

-- The column at the other end of link column [f], when there is one.
create or replace function private.grid_other_side(f private.grid_fields)
returns private.grid_fields language sql stable security definer set search_path = '' as $$
  select o from private.grid_fields o
   where f.type = 'links' and o.type = 'links' and o.deleted_at is null
     and to_jsonb(o.table_id) = f.options->'table'
     and (o.airtable_id = f.options->>'inverse'
          or to_jsonb(o.id) = f.options->'inverse_field')
   order by o.id limit 1;
$$;

-- Holds the versions of [p_table] and of the tables the link columns
-- [p_columns] lead to, lowest first: two people changing both ends of a
-- link at once wait for each other. Before any record is held.
create or replace function private.grid_hold(p_table bigint, p_columns text[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from private.grid_versions v
   where v.table_id = p_table or v.table_id in (
     select (private.grid_other_side(f)).table_id from private.grid_fields f
      where f.table_id = p_table and f.type = 'links' and f.id::text = any (p_columns))
   order by v.table_id for update;
end $$;

-- Record [p_rec] now links to [p_after] in column [f] instead of
-- [p_before]: the records at the other end say so too. A table Airtable is
-- in charge of is left alone.
create or replace function private.grid_link_back(
  f private.grid_fields, p_rec text, p_before jsonb, p_after jsonb, p_user bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  o private.grid_fields := private.grid_other_side(f);
  r private.grid_rows;
  k text := o.id::text;
  v_old jsonb;
  v_new jsonb;
  v_version bigint;
begin
  if o.id is null or (select source from private.grid_tables where id = o.table_id)
                       is distinct from 'app' then
    return;
  end if;
  for r in
    select x.* from private.grid_rows x
     where x.table_id = o.table_id
       and (coalesce(p_after, '[]') @> to_jsonb(array[x.rec]))
           <> (coalesce(p_before, '[]') @> to_jsonb(array[x.rec]))
     order by x.id for update
  loop
    v_old := r.cells->k;
    if coalesce(p_after, '[]') @> to_jsonb(array[r.rec]) then
      continue when coalesce(v_old, '[]') @> to_jsonb(array[p_rec]);
      v_new := coalesce(v_old, '[]') || to_jsonb(array[p_rec]);
    else
      continue when not coalesce(v_old, '[]') @> to_jsonb(array[p_rec]);
      v_new := nullif(v_old - p_rec, '[]');
    end if;
    v_version := coalesce(v_version, private.grid_bump(o.table_id));
    update private.grid_rows
       set cells = case when v_new is null then cells - k
                        else cells || jsonb_build_object(k, v_new) end,
           version = v_version, updated_at = now(), updated_by = p_user
     where id = r.id;
    perform private.grid_note(o.table_id, r.rec, 'changed', p_user,
      jsonb_strip_nulls(jsonb_build_object(k, v_old)),
      jsonb_strip_nulls(jsonb_build_object(k, v_new)));
  end loop;
end $$;

-- ---- 3. Changing records ---------------------------------------------------

-- [p], the files wanted in a cell, as they're kept: only ones this record
-- has or had in that column, so a file can be taken off, put back or
-- moved, but one from somewhere else can't be slipped in.
create or replace function private.grid_files_clean(
  p_table bigint, p_rec text, p_column text, p_now jsonb, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_out jsonb;
begin
  if p is null or jsonb_typeof(p) = 'null' then return null; end if;
  if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 100 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  with known as (
    select distinct on (e->>'id') e->>'id' as id, e
      from (select p_now as v, 0 as n
            union all
            select case x.n when 1 then h.before->p_column else h.after->p_column end, x.n
              from private.grid_history h cross join (values (1), (2)) x(n)
             where h.table_id = p_table and h.rec = p_rec) s
      cross join lateral jsonb_array_elements(
        case when jsonb_typeof(s.v) = 'array' then s.v else '[]' end) e
     order by e->>'id', s.n)
  select jsonb_agg(w.e order by w.n) into v_out
    from (select k.e, min(x.n) as n
            from jsonb_array_elements(p) with ordinality x(e, n)
            left join known k on k.id = x.e->>'id'
           group by k.id, k.e) w;
  if exists (select 1 from jsonb_array_elements(coalesce(v_out, '[]')) e
              where jsonb_typeof(e) = 'null') then
    raise exception 'unknown_file' using errcode = '22023';
  end if;
  return v_out;
end $$;

-- As before, and links and files. Changes cells: [p_changes] is {column id:
-- {from, to}}, from being what the person saw. A cell someone changed
-- meanwhile is left alone and listed in 'conflicts' with what it holds
-- now; the others are saved.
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
       and (v_level = 3 or not sensitive);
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
      perform private.grid_require_link(me, f);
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
     where id = r.id;
    perform private.grid_note(p_table, r.rec, 'changed', me, v_before, v_after);
    for f in select * from private.grid_fields
              where table_id = p_table and type = 'links'
                and (v_before ? id::text or v_after ? id::text) order by id loop
      perform private.grid_link_back(f, r.rec, v_before->f.id::text, v_after->f.id::text, me);
    end loop;
    -- A table linked to itself may have changed this record again.
    select * into r from private.grid_rows where id = r.id;
  end if;
  return jsonb_build_object('row', private.grid_row_json(r, v_level),
                            'conflicts', v_conflicts);
end $$;

-- Refuses links to a table [p_user] may not see.
create or replace function private.grid_require_link(p_user bigint, f private.grid_fields)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if private.grid_level(p_user, coalesce((f.options->>'table')::bigint, 0)) = 0 then
    raise exception 'link_not_allowed' using errcode = '42501';
  end if;
end $$;

-- As before, and links. Adds a record with [p_cells] ({column id: value}).
-- [p_rec] is the id the app chose, so one sent twice (a lost connection)
-- is added once.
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
  perform private.grid_hold(p_table, array(select jsonb_object_keys(p_cells)));
  for k, c in select * from jsonb_each(p_cells) loop
    select * into f from private.grid_fields
     where table_id = p_table and id::text = k and deleted_at is null
       and (v_level = 3 or not sensitive);
    if f.id is null then
      raise exception 'unknown_column' using errcode = '22023';
    end if;
    if f.type = 'links' then
      perform private.grid_require_link(me, f);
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
    for f in select * from private.grid_fields
              where table_id = p_table and type = 'links' and v_cells ? id::text
              order by id loop
      perform private.grid_link_back(f, r.rec, null, v_cells->f.id::text, me);
    end loop;
    select * into r from private.grid_rows where id = r.id;
  end if;
  return private.grid_row_json(r, v_level);
end $$;

-- As before; the table is held before the record, as everywhere.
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
  perform private.grid_hold(p_table, '{}');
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

-- As before; a table linked to itself is so in the copy too, with both
-- ends of the link in the copy. Other links still lead to the real tables,
-- which nothing done in the copy changes.
create or replace function public.grid_practice_make(p_token text, p_table bigint)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  t private.grid_tables;
  f private.grid_fields;
  v_id bigint;
  v_field bigint;
  v_ids jsonb := '{}';
  v_version bigint;
begin
  perform private.grid_require_admin(me);
  -- Held, so two at once make one.
  select * into t from private.grid_tables where id = p_table for update;
  if t.id is null or t.practice_of is not null or t.archived_at is not null then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
  select id into v_id from private.grid_tables where practice_of = p_table for update;
  if v_id is null then
    insert into private.grid_tables (name, grp, icon, position, source, practice_of)
      values ('Practice: ' || left(t.name, 70), t.grp, t.icon,
              coalesce((select max(position) from private.grid_tables), 0) + 1,
              'app', p_table)
      returning id into v_id;
  else
    delete from private.grid_history where table_id = v_id;
    delete from private.grid_rows where table_id = v_id;
    delete from private.grid_views where table_id = v_id;
    delete from private.grid_fields where table_id = v_id;
  end if;
  v_version := private.grid_bump(v_id, true);
  for f in select * from private.grid_fields
            where table_id = p_table and deleted_at is null order by position, id loop
    insert into private.grid_fields (table_id, name, type, options, position, sensitive)
      values (v_id, f.name, f.type,
              case when f.type = 'links'
                   then f.options - 'inverse' - 'inverse_field' - 'airtable_table'
                   else f.options end,
              f.position, f.sensitive)
      returning id into v_field;
    v_ids := v_ids || jsonb_build_object(f.id::text, v_field::text);
  end loop;
  update private.grid_fields n
     set options = n.options || jsonb_build_object('table', v_id) || coalesce((
           select jsonb_build_object('inverse_field',
                    (v_ids->>((private.grid_other_side(o)).id::text))::bigint)
            where v_ids ? ((private.grid_other_side(o)).id::text)), '{}')
    from private.grid_fields o
   where n.table_id = v_id and n.type = 'links' and o.table_id = p_table
     and v_ids->>(o.id::text) = n.id::text and o.options->'table' = to_jsonb(p_table);
  insert into private.grid_rows (table_id, rec, cells, position, version, created_at)
    select v_id, r.rec,
           coalesce((select jsonb_object_agg(v_ids->>c.k, c.v)
                       from jsonb_each(r.cells) c(k, v) where v_ids ? c.k), '{}'),
           r.position, v_version, r.created_at
      from private.grid_rows r
     where r.table_id = p_table and r.deleted_at is null;
  return v_id;
end $$;

-- ---- 4. Files: who may, for the google-drive function -----------------------

-- The files column [p_column] and record of [p_table], for someone with at
-- least [p_level]. Refuses otherwise.
create or replace function private.grid_file_cell(
  p_user bigint, p_table bigint, p_rec text, p_column bigint, p_level int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_level int := private.grid_require(p_user, p_table, p_level);
  v_cells jsonb;
begin
  if not exists (select 1 from private.grid_fields
                  where id = p_column and table_id = p_table and type = 'files'
                    and deleted_at is null and (v_level = 3 or not sensitive)) then
    raise exception 'unknown_column' using errcode = '22023';
  end if;
  select cells into v_cells from private.grid_rows
   where table_id = p_table and rec = p_rec and deleted_at is null;
  if v_cells is null then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
  return coalesce(v_cells->p_column::text, '[]');
end $$;

-- Where Airtable has the files of record [p_rec] now: {file id: address}.
-- The addresses stop working after a few hours.
create or replace function private.grid_file_urls(p_airtable text, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  v := private.airtable_get(
    (select base_id from private.airtable_config where id = 1)
      || '/' || p_airtable || '/' || p_rec || '?returnFieldsByFieldId=true');
  if v->>'status' = '404' then return '{}'; end if;
  if v->>'status' <> '200' then
    raise exception 'airtable_unreachable' using errcode = 'P0001';
  end if;
  return coalesce((
    select jsonb_object_agg(e->>'id', e->>'url')
      from jsonb_each(v#>'{body,fields}') c(k, x)
      cross join lateral jsonb_array_elements(
        case when jsonb_typeof(c.x) = 'array' then c.x else '[]' end) e
     where jsonb_typeof(e) = 'object' and e ? 'url' and e ? 'id'), '{}');
end $$;

-- A file someone wants to open: {name, type, size} and either its Drive id
-- or, while it isn't copied yet, its address at Airtable.
create or replace function public.drive_grid_file(
  p_token text, p_table bigint, p_rec text, p_column bigint, p_file text)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '30s' as $$
declare
  me bigint := private.token_user(p_token);
  v_file jsonb;
  v_drive text;
  v_airtable text;
  v_url text;
begin
  select e into v_file from jsonb_array_elements(
      private.grid_file_cell(me, p_table, p_rec, p_column, 1)) e
   where e->>'id' = p_file limit 1;
  if v_file is null then
    raise exception 'unknown_file' using errcode = '22023';
  end if;
  select drive_id into v_drive from private.grid_files where id = p_file;
  if v_drive is null then
    -- A practice copy's files are its table's.
    select coalesce(o.airtable_id, t.airtable_id) into v_airtable
      from private.grid_tables t left join private.grid_tables o on o.id = t.practice_of
     where t.id = p_table;
    if v_airtable is not null then
      v_url := private.grid_file_urls(v_airtable, p_rec)->>p_file;
    end if;
    if v_url is null then
      raise exception 'file_missing' using errcode = '22023';
    end if;
  end if;
  return jsonb_build_object('name', v_file->>'name', 'type', v_file->>'type',
    'size', v_file->'size', 'drive_id', v_drive, 'url', v_url);
end $$;

-- Before a file is sent: may the person add one here, and to which Drive
-- folder (null: the table has none yet).
create or replace function public.drive_grid_may_add(
  p_token text, p_table bigint, p_rec text, p_column bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_cell jsonb := private.grid_file_cell(me, p_table, p_rec, p_column, 2);
begin
  perform private.grid_open(p_table);
  if jsonb_array_length(v_cell) >= 100 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  return (select jsonb_build_object('table', t.id, 'name', t.name, 'folder', t.drive_folder)
            from private.grid_tables t where t.id = p_table);
end $$;

-- Puts a file that is in Drive now on a record; the record comes back.
create or replace function public.drive_grid_add(
  p_token text, p_table bigint, p_rec text, p_column bigint,
  p_name text, p_mime text, p_size bigint, p_drive_id text, p_linked boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := left(trim(coalesce(p_name, '')), 200);
  v_id text := 'fil' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 20);
  k text := p_column::text;
  r private.grid_rows;
  v_old jsonb;
  v_new jsonb;
begin
  perform private.grid_require(me, p_table, 2);
  if v_name = '' then
    raise exception 'file_name_required' using errcode = '22023';
  end if;
  if private.risky_file_name(v_name) then
    raise exception 'blocked_file_type' using errcode = '22023';
  end if;
  if coalesce(p_drive_id, '') !~ '^[A-Za-z0-9_-]{10,200}$' then
    raise exception 'bad_file' using errcode = '22023';
  end if;
  perform private.grid_open(p_table);
  perform private.grid_hold(p_table, '{}');
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec for update;
  v_old := private.grid_file_cell(me, p_table, p_rec, p_column, 2);
  if p_linked and exists (
       select 1 from jsonb_array_elements(v_old) e
         join private.grid_files x on x.id = e->>'id' where x.drive_id = p_drive_id) then
    -- The same Drive file again: it's already there.
    return private.grid_row_json(r, private.grid_level(me, p_table));
  end if;
  if jsonb_array_length(v_old) >= 100 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  insert into private.grid_files (id, table_id, drive_id, linked, added_by, copied_at)
    values (v_id, p_table, p_drive_id, coalesce(p_linked, false), me, now());
  v_new := v_old || jsonb_build_array(jsonb_build_object('id', v_id, 'name', v_name,
    'size', greatest(coalesce(p_size, 0), 0),
    'type', coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''),
                     'application/octet-stream')));
  update private.grid_rows
     set cells = cells || jsonb_build_object(k, v_new),
         version = private.grid_bump(p_table), updated_at = now(), updated_by = me
   where id = r.id returning * into r;
  perform private.grid_note(p_table, p_rec, 'changed', me,
    case when v_old = '[]' then '{}' else jsonb_build_object(k, v_old) end,
    jsonb_build_object(k, v_new));
  return private.grid_row_json(r, private.grid_level(me, p_table));
end $$;

-- Notes the Drive folder just made for [p_table]'s files (null: the one
-- all of them are in), in place of [p_was]. The one that counts comes back:
-- someone else may have made one at the same moment.
create or replace function public.drive_grid_folder(
  p_table bigint, p_folder text, p_was text default null)
returns text language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(p_folder, '') !~ '^[A-Za-z0-9_-]{10,200}$' then
    raise exception 'bad_file' using errcode = '22023';
  end if;
  if p_table is null then
    update private.drive_account set tables_id = p_folder
     where id and tables_id is not distinct from p_was;
    return (select tables_id from private.drive_account where id);
  end if;
  update private.grid_tables set drive_folder = p_folder
   where id = p_table and drive_folder is not distinct from p_was;
  return (select drive_folder from private.grid_tables where id = p_table);
end $$;

-- ---- 5. Copying Airtable's files -------------------------------------------

-- The files on records of tables Airtable is in charge of that aren't in
-- Drive yet.
create or replace function private.grid_files_missing()
returns table (id text, table_id bigint, rec text, name text, mime text, size bigint,
               tries int, tried_at timestamptz, error text)
language sql stable security definer set search_path = '' as $$
  select distinct on (e->>'id') e->>'id', t.id, r.rec, coalesce(e->>'name', 'File'),
         coalesce(e->>'type', ''), coalesce((e->>'size')::bigint, 0),
         coalesce(x.tries, 0), x.tried_at, x.error
    from private.grid_tables t
    join private.grid_fields f on f.table_id = t.id and f.type = 'files' and f.deleted_at is null
    join private.grid_rows r on r.table_id = t.id and r.deleted_at is null and r.cells ? f.id::text
    cross join lateral jsonb_array_elements(r.cells->f.id::text) e
    left join private.grid_files x on x.id = e->>'id'
   where t.source = 'airtable' and t.archived_at is null and x.drive_id is null
     and e->>'id' ~ '^[A-Za-z0-9]{6,40}$'
   order by e->>'id', t.id, r.id;
$$;

-- Those to try now: three times, then once a day.
create or replace function private.grid_files_due()
returns setof text language sql stable security definer set search_path = '' as $$
  select m.id from private.grid_files_missing() m
   where m.tried_at is null
      or m.tried_at < now() - case when m.tries < 3 then interval '10 minutes'
                                   else interval '1 day' end;
$$;

-- The next few files to copy, with where Airtable has them now; each is
-- taken, so nobody else copies it meanwhile.
create or replace function public.drive_grid_due(p_records int default 10)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '60s' as $$
declare
  v_recs record;
  m record;
  v_urls jsonb;
  v_out jsonb := '[]';
begin
  if private.airtable_calls_this_month()
       >= (private.airtable_budget()->>'stop_changes')::int
     or not pg_try_advisory_xact_lock(hashtext('grid_files')) then
    return v_out;
  end if;
  for v_recs in
    select x.table_id, x.rec, t.airtable_id, t.name, t.drive_folder, array_agg(x.id) as ids
      from private.grid_files_missing() x
      join private.grid_tables t on t.id = x.table_id
     where x.id in (select private.grid_files_due())
     group by x.table_id, x.rec, t.airtable_id, t.name, t.drive_folder
     order by min(x.tries), x.table_id, x.rec limit greatest(1, least(p_records, 25))
  loop
    begin
      v_urls := private.grid_file_urls(v_recs.airtable_id, v_recs.rec);
    exception when others then
      -- Airtable isn't answering: these are tried again next time.
      exit;
    end;
    for m in select * from private.grid_files_missing() x where x.id = any (v_recs.ids) loop
      insert into private.grid_files as g (id, table_id, tries, tried_at, error)
        values (m.id, m.table_id, 1, now(),
                case when v_urls ? m.id then null else 'file_missing' end)
        on conflict (id) do update
          set tries = g.tries + 1, tried_at = now(), error = excluded.error;
      if v_urls ? m.id then
        v_out := v_out || jsonb_build_array(jsonb_build_object('id', m.id,
          'url', v_urls->>m.id, 'name', m.name, 'mime', m.mime, 'size', m.size,
          'table', m.table_id, 'table_name', v_recs.name, 'folder', v_recs.drive_folder));
      end if;
    end loop;
    perform pg_sleep(0.25); -- Airtable takes 5 a second.
  end loop;
  return v_out;
end $$;

-- How copying a file went: its Drive id, or what went wrong.
create or replace function public.drive_grid_copied(
  p_file text, p_drive_id text, p_error text default null)
returns void language sql security definer set search_path = '' as $$
  update private.grid_files
     set drive_id = p_drive_id, copied_at = case when p_drive_id is not null then now() end,
         error = case when p_drive_id is null then left(coalesce(p_error, 'drive_failed'), 200) end
   where id = p_file and drive_id is null;
$$;

-- Every 5 minutes: asks the google-drive function to copy the next few,
-- when Drive is connected and there are any.
create or replace function private.grid_files_dispatch()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_key text;
  v_url text;
begin
  if not exists (select 1 from private.drive_account where secret_id is not null)
     or not exists (select 1 from private.grid_files_due()) then
    return;
  end if;
  select decrypted_secret into v_key from vault.decrypted_secrets where name = 'drive_job_key';
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'drive_function_url';
  if v_key is null or v_url is null then return; end if;
  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-drive-job', v_key),
    body := '{"action": "files_job"}'::jsonb,
    timeout_milliseconds := 150000);
end $$;

-- As before, and how many of each table's files are in Drive: 'files' in
-- all, 'files_left' still to copy, and which didn't work.
create or replace function public.grid_import_status(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  return coalesce((
    with missing as materialized (select * from private.grid_files_missing())
    select jsonb_agg(jsonb_build_object('table', t.id, 'name', t.name,
        'last_ok_at', i.last_ok_at, 'error', i.error,
        'waiting', i.wanted_at is not null,
        'checked_at', k.at, 'records', k.records, 'cells', k.cells,
        'differences', k.differences, 'sample', coalesce(k.sample, '[]'),
        'drive', exists (select 1 from private.drive_account where secret_id is not null),
        'files', (select count(distinct e->>'id') from private.grid_fields f
                    join private.grid_rows r on r.table_id = t.id and r.deleted_at is null
                                            and r.cells ? f.id::text
                    cross join lateral jsonb_array_elements(r.cells->f.id::text) e
                   where f.table_id = t.id and f.type = 'files' and f.deleted_at is null),
        'files_left', (select count(*) from missing m where m.table_id = t.id),
        'files_failed', coalesce((
          select jsonb_agg(jsonb_build_object('rec', m.rec, 'name', m.name, 'error', m.error))
            from (select * from missing x where x.table_id = t.id and x.error is not null
                   order by x.rec, x.id limit 20) m), '[]'),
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

-- ---- 6. Who may call what, and when it runs --------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private')
              and (p.proname like 'grid\_%' or p.proname like 'drive\_grid\_%')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'drive\_grid\_%' then
      execute format('grant execute on function %s to service_role', f.sig);
    elsif f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
  if to_regnamespace('cron') is not null then
    perform cron.schedule('grid-files', '*/5 * * * *', 'select private.grid_files_dispatch()');
  end if;
end $$;
