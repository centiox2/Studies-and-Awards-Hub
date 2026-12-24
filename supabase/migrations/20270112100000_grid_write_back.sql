-- Tables Airtable is in charge of can be changed in the app too
-- (docs/tables.md). Asked 2026-12-24: both stay in use.
--
-- * A change goes to Airtable first, and only what Airtable then says is
--   kept here. The record is read there just before, so a cell someone
--   changed in Airtable meanwhile is shown, not written over.
-- * Records are added too. Nothing is ever deleted in Airtable: there is no
--   way to ask for it here (private.grid_call takes GET, PATCH and POST).
-- * Columns, options and files are still changed in Airtable.
-- * private.grid_changes_next: while someone has such a table open, what
--   changed in Airtable is read about every 2 minutes. The nightly copy and
--   check stay as they were.
-- * A record sent while a copy is being read is left alone by that copy
--   (grid_rows.sent_at): what it read may be older.
-- Safe to run again.

alter table private.grid_rows add column if not exists sent_at timestamptz;
alter table private.grid_imports add column if not exists seen_at timestamptz;
alter table private.grid_imports add column if not exists changes_from timestamptz;
alter table private.grid_imports add column if not exists changes_tried_at timestamptz;

-- ---- 1. Asking Airtable ----------------------------------------------------

-- Calls made here, one line each: the month's one line (airtable_usage) is
-- held by a copy until it's done, and a person saving can't wait for that.
create table if not exists private.airtable_calls (
  id bigint generated always as identity primary key,
  month date not null
);
create index if not exists airtable_calls_month_idx on private.airtable_calls (month);
alter table private.airtable_calls enable row level security;
revoke all on private.airtable_calls from public, anon, authenticated;

-- Counted by their numbers, not their lines: a refusal takes its line back,
-- though Airtable was asked.
create or replace function private.airtable_calls_this_month()
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce((select calls from private.airtable_usage
    where month = date_trunc('month', now() at time zone 'Africa/Nairobi')::date), 0)
    + (select coalesce(max(id) - min(id) + 1, 0)::int from private.airtable_calls
        where month = date_trunc('month', now() at time zone 'Africa/Nairobi')::date);
$$;

-- Reads (GET), changes (PATCH) or adds (POST) in Airtable: {status, body}.
create or replace function private.grid_call(p_method text, p_path text, p_body jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_token text;
  v_resp extensions.http_response;
begin
  if p_method is null or p_method not in ('GET', 'PATCH', 'POST') then
    raise exception 'bad_method' using errcode = 'P0001';
  end if;
  select decrypted_secret into v_token
    from vault.decrypted_secrets where name = 'airtable_token' limit 1;
  if v_token is null then
    raise exception 'no_airtable_token' using errcode = 'P0001';
  end if;
  insert into private.airtable_calls (month)
    values (date_trunc('month', now() at time zone 'Africa/Nairobi')::date);
  begin
    perform extensions.http_set_curlopt('CURLOPT_TIMEOUT', '10');
    select * into v_resp from extensions.http((
      p_method,
      'https://api.airtable.com/v0/' || p_path,
      array[extensions.http_header('Authorization', 'Bearer ' || v_token)],
      case when p_body is not null then 'application/json' end,
      p_body::text)::extensions.http_request);
    return jsonb_build_object('status', v_resp.status,
      'body', case when coalesce(v_resp.content, '') <> '' then v_resp.content::jsonb end);
  exception when others then
    -- No answer to a change: it may have been made all the same.
    raise exception '%', case p_method when 'GET' then 'airtable_unreachable'
      else 'airtable_unsure' end using errcode = 'P0001';
  end;
end $$;

-- What a refusal means, as an error the app explains.
drop function if exists private.grid_call_check(jsonb);
create or replace function private.grid_call_check(p_resp jsonb, p_wrote boolean default false)
returns void language plpgsql immutable set search_path = '' as $$
declare st int := (p_resp->>'status')::int;
begin
  if st = 200 then return; end if;
  raise exception '%', case
      when st in (401, 403) then 'airtable_write_denied'
      when st = 404 then 'unknown_record'
      when st = 422 then 'airtable_bad_value'
      when st = 429 then 'airtable_limit'
      when p_wrote then 'airtable_unsure'
      else 'airtable_unreachable' end using errcode = 'P0001';
end $$;

create or replace function private.grid_call_may()
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if private.airtable_calls_this_month() >=
     coalesce((private.airtable_budget()->>'students_manual')::int, 98000) then
    raise exception 'airtable_budget' using errcode = 'P0001';
  end if;
end $$;

-- ---- 2. Columns ------------------------------------------------------------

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
      else '{}'::jsonb end end
  -- What Airtable works out itself, or keeps in a way the app doesn't.
  || jsonb_build_object('locked', p_field->>'type' not in ('singleLineText', 'multilineText', 'richText',
       'number', 'currency', 'date', 'dateTime', 'checkbox', 'singleSelect',
       'multipleSelects', 'email', 'phoneNumber', 'url', 'multipleRecordLinks',
       'multipleAttachments'));
$$;

-- Whether cells of [f] can only be changed in Airtable. Columns read before
-- this was noted don't say: not until they're read again.
create or replace function private.grid_locked(f private.grid_fields)
returns boolean language sql immutable set search_path = '' as $$
  select f.airtable_id is null or f.type in ('files', 'people')
      or coalesce(f.options->'locked' <> 'false', true);
$$;

-- [p], a cell of column [f], as Airtable takes it.
create or replace function private.grid_to_airtable(f private.grid_fields, p jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case f.type
    when 'choice' then coalesce((
      select c->'name' from jsonb_array_elements(f.options->'choices') c
       where c->'id' = p limit 1), 'null')
    when 'choices' then coalesce((
      select jsonb_agg(c->'name' order by n)
        from jsonb_array_elements(coalesce(p, '[]')) with ordinality x(e, n)
        join jsonb_array_elements(f.options->'choices') c on c->'id' = x.e), '[]')
    when 'links' then coalesce(p, '[]')
    when 'checkbox' then coalesce(p, 'false')
    else coalesce(p, 'null') end;
$$;

-- ---- 3. What Airtable says -------------------------------------------------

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
  v_source text;
begin
  v_source := (select source from private.grid_tables where id = o.table_id);
  if o.id is null or v_source is distinct from
       (select source from private.grid_tables where id = f.table_id) then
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
           version = v_version, updated_at = now(), updated_by = p_user,
           sent_at = case v_source when 'airtable' then clock_timestamp() end
     where id = r.id;
    perform private.grid_note(o.table_id, r.rec, 'changed', p_user,
      jsonb_strip_nulls(jsonb_build_object(k, v_old)),
      jsonb_strip_nulls(jsonb_build_object(k, v_new)));
  end loop;
end $$;

-- Puts record [p_rec] here as Airtable gave it ([p_raw]: its fields by
-- Airtable's ids). [p_mine]: the columns [p_user] changed; what else is new
-- was changed in Airtable. A cell the app can't read (an option added since
-- the columns were read) stays as it was. The caller holds the table.
create or replace function private.grid_take(
  p_table bigint, p_rec text, p_raw jsonb, p_created timestamptz,
  p_user bigint default null, p_mine text[] default '{}')
returns private.grid_rows language plpgsql security definer set search_path = '' as $$
declare
  r private.grid_rows;
  f private.grid_fields;
  v_cell jsonb;
  v_cells jsonb;
  v_before jsonb;
  v_after jsonb;
begin
  perform private.grid_hold(p_table, coalesce(p_mine, '{}'));
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec for update;
  v_cells := coalesce(r.cells, '{}');
  for f in select * from private.grid_fields
            where table_id = p_table and deleted_at is null and airtable_id is not null loop
    v_cell := private.grid_from_airtable(f, p_raw->f.airtable_id);
    continue when private.grid_same(f, p_raw->f.airtable_id, v_cell) is not true;
    v_cells := case when v_cell is null then v_cells - f.id::text
                    else v_cells || jsonb_build_object(f.id::text, v_cell) end;
  end loop;
  if r.id is null then
    insert into private.grid_rows
        (table_id, rec, cells, position, version, created_at, created_by, updated_by, sent_at)
      values (p_table, p_rec, v_cells,
        coalesce((select max(position) from private.grid_rows where table_id = p_table), 0) + 1,
        private.grid_bump(p_table), coalesce(p_created, now()), p_user, p_user,
        case when p_user is not null then clock_timestamp() end)
      returning * into r;
    perform private.grid_note(p_table, p_rec, 'added', p_user, '{}', v_cells);
    v_before := '{}';
    v_after := v_cells;
  else
    select coalesce(jsonb_object_agg(k, v), '{}') into v_before
      from jsonb_each(r.cells) e(k, v) where v_cells->k is distinct from v;
    select coalesce(jsonb_object_agg(k, v), '{}') into v_after
      from jsonb_each(v_cells) e(k, v) where r.cells->k is distinct from v;
    if r.deleted_at is not null then
      perform private.grid_note(p_table, p_rec, 'restored', null);
    end if;
    if v_before <> '{}' or v_after <> '{}' or r.deleted_at is not null then
      update private.grid_rows
         set cells = v_cells, deleted_at = null, version = private.grid_bump(p_table),
             updated_at = now(), updated_by = p_user
       where id = r.id;
      -- Two lines when Airtable had changes of its own.
      perform private.grid_note(p_table, p_rec, 'changed', w.who, w.b, w.a)
         from (select m.who,
                 coalesce((select jsonb_object_agg(k, v) from jsonb_each(v_before) e(k, v)
                            where (k = any (coalesce(p_mine, '{}'))) = m.mine), '{}') as b,
                 coalesce((select jsonb_object_agg(k, v) from jsonb_each(v_after) e(k, v)
                            where (k = any (coalesce(p_mine, '{}'))) = m.mine), '{}') as a
                 from (values (null::bigint, false), (p_user, true)) m(who, mine)) w
        where w.b <> '{}' or w.a <> '{}';
    end if;
    if p_user is not null then
      update private.grid_rows set sent_at = clock_timestamp() where id = r.id;
    end if;
  end if;
  -- Airtable changed the other end of a link as well.
  for f in select * from private.grid_fields
            where table_id = p_table and type = 'links' and id::text = any (coalesce(p_mine, '{}'))
              and (v_before ? id::text or v_after ? id::text) order by id loop
    perform private.grid_link_back(f, p_rec, v_before->f.id::text, v_after->f.id::text, p_user);
  end loop;
  select * into r from private.grid_rows where table_id = p_table and rec = p_rec;
  return r;
end $$;

-- ---- 4. Changing and adding ------------------------------------------------

-- grid_clean, but the links a cell has already ([p_had]) aren't questioned:
-- one may lead to a record that was added in Airtable since the last copy.
create or replace function private.grid_clean_beside(
  f private.grid_fields, p jsonb, p_had jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if f.type <> 'links' or jsonb_typeof(p) is distinct from 'array' then
    return private.grid_clean(f, p);
  end if;
  perform private.grid_clean(f, (
    select coalesce(jsonb_agg(e), '[]') from jsonb_array_elements(p) e
     where not coalesce(p_had, '[]') @> jsonb_build_array(e)));
  return (select jsonb_agg(e order by n)
    from (select e, min(n) n from jsonb_array_elements(p) with ordinality x(e, n)
           group by e) y);
end $$;

-- Column [p_key] of [p_table], for someone who wants to change it to [p].
create or replace function private.grid_airtable_field(
  p_user bigint, p_level int, p_table bigint, p_key text)
returns private.grid_fields language plpgsql stable security definer set search_path = '' as $$
declare f private.grid_fields;
begin
  select * into f from private.grid_fields
   where table_id = p_table and id::text = p_key and deleted_at is null
     and (p_level = 3 or not sensitive);
  if f.id is null then
    raise exception 'unknown_column' using errcode = '22023';
  end if;
  if private.grid_locked(f) then
    raise exception 'airtable_only' using errcode = '22023';
  end if;
  if f.type = 'links' then
    perform private.grid_require_link(p_user, f);
  end if;
  return f;
end $$;

-- grid_save for a table Airtable is in charge of. Nothing is held while
-- Airtable is asked, but the record: others go on reading the table.
create or replace function private.grid_save_airtable(
  p_user bigint, p_level int, p_table bigint, p_rec text, p_changes jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_path text;
  v_resp jsonb;
  v_raw jsonb;
  f private.grid_fields;
  r private.grid_rows;
  k text;
  c jsonb;
  v_to jsonb;
  v_now jsonb;
  v_fields jsonb := '{}';
  v_mine text[] := '{}';
  v_conflicts jsonb := '{}';
begin
  perform pg_advisory_xact_lock(hashtextextended('grid_send:' || p_rec, 0));
  select * into r from private.grid_rows
   where table_id = p_table and rec = p_rec and deleted_at is null;
  if r.id is null then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
  -- What can't be is refused before Airtable is asked.
  for k, c in select * from jsonb_each(p_changes) loop
    perform private.grid_clean_beside(
      private.grid_airtable_field(p_user, p_level, p_table, k), c->'to', r.cells->k);
  end loop;
  perform private.grid_call_may();
  select a.base_id || '/' || t.airtable_id || '/' || p_rec into v_path
    from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
  v_resp := private.grid_call('GET', v_path || '?returnFieldsByFieldId=true');
  -- Airtable says this of a record that was deleted, and of a table the
  -- token may no longer read.
  if v_resp->>'status' = '403' then
    raise exception 'airtable_gone' using errcode = '22023';
  end if;
  perform private.grid_call_check(v_resp);
  v_raw := coalesce(v_resp#>'{body,fields}', '{}');
  for k, c in select * from jsonb_each(p_changes) loop
    f := private.grid_airtable_field(p_user, p_level, p_table, k);
    v_now := private.grid_from_airtable(f, v_raw->f.airtable_id);
    v_to := private.grid_clean_beside(f, c->'to',
      coalesce(r.cells->k, '[]') || case f.type when 'links' then coalesce(v_now, '[]') else '[]' end);
    if private.grid_same(f, v_raw->f.airtable_id, v_now) is not true then
      raise exception 'airtable_columns' using errcode = 'P0001';
    end if;
    continue when v_now is not distinct from v_to;
    if v_now is distinct from nullif(nullif(c->'from', 'null'), 'false') then
      v_conflicts := v_conflicts || jsonb_build_object(k, v_now);
      continue;
    end if;
    v_fields := v_fields || jsonb_build_object(f.airtable_id, private.grid_to_airtable(f, v_to));
    v_mine := v_mine || k;
  end loop;
  if v_fields <> '{}' then
    v_resp := private.grid_call('PATCH', v_path,
      jsonb_build_object('fields', v_fields, 'returnFieldsByFieldId', true));
    perform private.grid_call_check(v_resp, true);
    v_raw := coalesce(v_resp#>'{body,fields}', '{}');
  end if;
  perform 1 from private.grid_tables where id = p_table for share;
  r := private.grid_take(p_table, p_rec, v_raw, null,
                         case when v_fields <> '{}' then p_user end, v_mine);
  return jsonb_build_object('row', private.grid_row_json(r, p_level),
                            'conflicts', v_conflicts);
end $$;

-- grid_add for a table Airtable is in charge of. Airtable names the record.
create or replace function private.grid_add_airtable(
  p_user bigint, p_level int, p_table bigint, p_cells jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_resp jsonb;
  f private.grid_fields;
  r private.grid_rows;
  k text;
  c jsonb;
  v_to jsonb;
  v_fields jsonb := '{}';
  v_mine text[] := '{}';
begin
  for k, c in select * from jsonb_each(p_cells) loop
    f := private.grid_airtable_field(p_user, p_level, p_table, k);
    v_to := private.grid_clean(f, c);
    continue when v_to is null;
    v_fields := v_fields || jsonb_build_object(f.airtable_id, private.grid_to_airtable(f, v_to));
    v_mine := v_mine || k;
  end loop;
  perform private.grid_call_may();
  select private.grid_call('POST', a.base_id || '/' || t.airtable_id,
           jsonb_build_object('fields', v_fields, 'returnFieldsByFieldId', true))
    into v_resp
    from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
  perform private.grid_call_check(v_resp, true);
  perform 1 from private.grid_tables where id = p_table for share;
  r := private.grid_take(p_table, v_resp#>>'{body,id}',
         coalesce(v_resp#>'{body,fields}', '{}'),
         (v_resp#>>'{body,createdTime}')::timestamptz, p_user, v_mine);
  return private.grid_row_json(r, p_level);
end $$;

-- As before; a table Airtable is in charge of is changed there first.
create or replace function public.grid_save(
  p_token text, p_table bigint, p_rec text, p_changes jsonb)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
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
  if (select source from private.grid_tables where id = p_table) = 'airtable' then
    return private.grid_save_airtable(me, v_level, p_table, p_rec, p_changes);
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

-- As before; likewise.
create or replace function public.grid_add(
  p_token text, p_table bigint, p_rec text, p_cells jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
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
  if (select source from private.grid_tables where id = p_table) = 'airtable' then
    return private.grid_add_airtable(me, v_level, p_table, p_cells);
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

-- ---- 5. What changed in Airtable -------------------------------------------

-- A view without what it asks of columns [p_level] may not see: the words
-- it looks for there are as secret as the cells.
create or replace function private.grid_view_visible(p_table bigint, p_config jsonb, p_level int)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when p_level = 3 or jsonb_typeof(p_config->'filters') is distinct from 'array'
    then p_config
    else p_config || jsonb_build_object('filters', coalesce((
      select jsonb_agg(x order by n)
        from jsonb_array_elements(p_config->'filters') with ordinality e(x, n)
       where not exists (select 1 from private.grid_fields f
                          where f.table_id = p_table and f.sensitive
                            and f.id::text = x->>'field')), '[]'::jsonb)) end;
$$;

-- As before, and notes that someone looks at the table.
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

-- Every minute: the tables someone has open, each about every 2 minutes
-- (10 when the month's calls run high). Airtable is asked first and the
-- tables held after, so nobody waits for it. Deleted records aren't
-- among the changes: the nightly copy finds those.
create or replace function private.grid_changes_next()
returns int language plpgsql security definer set search_path = '' as $$
declare
  t record;
  x record;
  v_used int := private.airtable_calls_this_month();
  v_budget jsonb := private.airtable_budget();
  v_resp jsonb;
  v_got jsonb := '[]';
  v_start timestamptz;
  v_schema timestamptz;
  v_n int := 0;
begin
  if v_used >= coalesce((v_budget->>'stop_changes')::int, 85000)
     -- A copy that was asked for goes first; two don't go on at once.
     or exists (select 1 from private.grid_imports i join private.grid_tables g on g.id = i.table_id
                 where i.wanted_at is not null and g.source = 'airtable' and g.archived_at is null)
     or not pg_try_advisory_xact_lock(hashtext('grid_import')) then
    return 0;
  end if;
  for t in
    select g.id, g.airtable_id, greatest(i.changes_from, i.last_ok_at) as since
      from private.grid_imports i join private.grid_tables g on g.id = i.table_id
     where g.source = 'airtable' and g.archived_at is null and g.airtable_id is not null
       and i.last_ok_at is not null and i.seen_at > now() - interval '2 minutes'
       and (i.changes_tried_at is null or i.changes_tried_at < now() -
            case when v_used >= coalesce((v_budget->>'slow')::int, 70000)
                 then interval '590 seconds' else interval '110 seconds' end)
     order by i.changes_tried_at nulls first, g.id limit 4
  loop
    v_start := clock_timestamp();
    update private.grid_imports set changes_tried_at = v_start where table_id = t.id;
    begin
      v_resp := private.grid_call('GET',
        (select base_id from private.airtable_config where id = 1) || '/' || t.airtable_id
        || '?pageSize=100&returnFieldsByFieldId=true&filterByFormula='
        -- A minute more, so one made during the last read isn't missed.
        || extensions.urlencode(format(
             'OR(IS_AFTER(LAST_MODIFIED_TIME(), ''%1$s''), IS_AFTER(CREATED_TIME(), ''%1$s''))',
             to_char((t.since - interval '1 minute') at time zone 'UTC',
                     'YYYY-MM-DD"T"HH24:MI:SS.000"Z"'))));
    exception when others then
      continue;
    end;
    continue when v_resp->>'status' is distinct from '200';
    if v_resp#>>'{body,offset}' is not null then
      -- More than a page: all of it instead.
      update private.grid_imports set wanted_at = now(), tries = 0 where table_id = t.id;
      continue;
    end if;
    v_got := v_got || jsonb_build_object('table', t.id, 'at', v_start,
                                         'records', v_resp#>'{body,records}');
  end loop;
  -- An option or a column that's new in Airtable: read those first. One
  -- that was only renamed doesn't show: they're read each hour too.
  v_schema := coalesce((select schema_at from private.grid_import_state where id = 1), '-infinity');
  if v_got <> '[]' and v_schema < now() - interval '1 hour'
     or v_schema < now() - interval '10 minutes' and exists (
       select 1 from jsonb_array_elements(v_got) g, jsonb_array_elements(g->'records') e,
              jsonb_each(e->'fields') c(k, v)
         left join private.grid_fields f on f.airtable_id = c.k and f.deleted_at is null
        where f.id is null
           or private.grid_same(f, c.v, private.grid_from_airtable(f, c.v)) is not true) then
    begin
      perform private.grid_import_schema();
      update private.grid_import_state set schema_at = now(), schema_error = null where id = 1;
    exception when others then
      null; -- The nightly copy says what's wrong.
    end;
  end if;
  for t in select (g->>'table')::bigint as id, (g->>'at')::timestamptz as at, g->'records' as records
             from jsonb_array_elements(v_got) g order by 1 loop
    -- Switched over meanwhile: Airtable no longer says.
    perform 1 from private.grid_tables where id = t.id and source = 'airtable' for share;
    continue when not found;
    for x in select e->>'id' as rec, coalesce(e->'fields', '{}') as raw,
                    (e->>'createdTime')::timestamptz as created
               from jsonb_array_elements(t.records) e loop
      perform private.grid_hold(t.id, '{}');
      -- Sent from here since it was read: what was read is older.
      continue when exists (select 1 from private.grid_rows
                             where table_id = t.id and rec = x.rec and sent_at >= t.at);
      perform private.grid_take(t.id, x.rec, x.raw, x.created);
      v_n := v_n + 1;
    end loop;
    -- A cell that couldn't be read is read again next time.
    update private.grid_imports set changes_from = t.at where table_id = t.id
       and not exists (
         select 1 from jsonb_array_elements(t.records) e, jsonb_each(e->'fields') c(k, v)
           left join private.grid_fields f on f.airtable_id = c.k and f.deleted_at is null
          where f.id is null
             or private.grid_same(f, c.v, private.grid_from_airtable(f, c.v)) is not true);
  end loop;
  return v_n;
end $$;

-- As before; a record sent to Airtable since this copy began stays.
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
           r.deleted_at, r.position as old_position, r.sent_at
      from private.grid_staged g
      full join (select * from private.grid_rows where table_id = p_table) r
        on r.rec = g.rec
     where (g.table_id = p_table or g.table_id is null)
  loop
    continue when s.rec is null or s.sent_at >= now();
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
       and (r.sent_at is null or r.sent_at < now())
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
     where g.table_id = p_table
       and (r.sent_at is null or r.sent_at < now()))
  select count(*), count(*) filter (where ok is not true),
         coalesce((select jsonb_agg(jsonb_build_object('rec', y.rec, 'column', y.name))
                     from (select rec, name from c where ok is not true
                            order by rec, position limit 20) y), '[]')
    into v_cells, v_bad, v_sample from c;
  -- Nor may there be records Airtable doesn't have.
  select v_bad + count(*) into v_bad
    from (select rec from private.grid_staged where table_id = p_table) g
    full join (select rec, sent_at from private.grid_rows
                where table_id = p_table and deleted_at is null) r on r.rec = g.rec
   where (g.rec is null or r.rec is null)
     and (r.sent_at is null or r.sent_at < now());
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

-- ---- 6. Who may call what, and when it runs --------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_call', 'grid_call_check',
                    'grid_call_may', 'grid_options_of', 'grid_locked', 'grid_to_airtable',
                    'grid_link_back', 'grid_take', 'grid_clean_beside', 'grid_view_visible',
                    'grid_airtable_field', 'grid_save_airtable',
                    'grid_add_airtable', 'grid_changes_next', 'grid_apply_staged',
                    'airtable_calls_this_month')
               or n.nspname = 'public' and p.proname in ('grid_save', 'grid_add', 'grid_read')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
  if to_regnamespace('cron') is not null then
    perform cron.schedule('grid-changes', '* * * * *', 'select private.grid_changes_next()');
  end if;
end $$;
