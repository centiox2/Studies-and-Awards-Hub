-- Fields can be added in the app to a table Airtable is in charge of
-- (docs/tables.md). Asked 2026-12-24.
--
-- * The field is made in Airtable, which gives it its id, and kept here as
--   Airtable answers. For those who manage the table (level 3).
-- * Renaming, options and deleting stay in Airtable: private.grid_call has
--   no way to delete anything there.
-- * A link makes a field in the other table as well, as in Airtable: only
--   for someone who manages that one too. It is read within minutes.
-- * No answer from Airtable: the field may be there all the same. The answer
--   is then null, and one meant for managers only is noted
--   (grid_fields_expected), so it isn't open to others when it turns up.
-- * The Airtable token needs the scope schema.bases:write; without it the
--   app says so (airtable_schema_denied) and nothing changes.
-- * grid_field_save is as it was, so apps from before go on working.
-- Safe to run again.

create table if not exists private.grid_fields_expected (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  name text not null,
  at timestamptz not null default now(),
  primary key (table_id, name)
);
alter table private.grid_fields_expected enable row level security;
revoke all on private.grid_fields_expected from public, anon, authenticated;

create or replace function private.grid_field_expected()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from private.grid_fields_expected
   where table_id = new.table_id and name = lower(trim(new.name))
     and at > now() - interval '2 days';
  if found then new.sensitive := true; end if;
  return new;
end $$;
drop trigger if exists grid_field_expected on private.grid_fields;
create trigger grid_field_expected before insert on private.grid_fields
  for each row when (new.airtable_id is not null)
  execute function private.grid_field_expected();

-- A new field [p] ({name, type, choices, precision, currency, table}) as
-- Airtable takes it.
create or replace function private.grid_field_for_airtable(p_user bigint, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_type text := p->>'type';
  v_precision jsonb := coalesce(nullif(p->'precision', 'null'), '0');
  v_options jsonb;
  v_air text;
begin
  v_air := case v_type
    when 'text' then 'singleLineText' when 'long_text' then 'multilineText'
    when 'number' then 'number' when 'money' then 'currency'
    when 'date' then 'date' when 'datetime' then 'dateTime'
    when 'checkbox' then 'checkbox'
    when 'choice' then 'singleSelect' when 'choices' then 'multipleSelects'
    when 'email' then 'email' when 'phone' then 'phoneNumber'
    when 'files' then 'multipleAttachments' when 'links' then 'multipleRecordLinks' end;
  if v_air is null then
    raise exception 'bad_type' using errcode = '22023';
  end if;
  if v_type in ('number', 'money') then
    if jsonb_typeof(v_precision) <> 'number' or v_precision #>> '{}' !~ '^[0-7]$' then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    v_options := jsonb_build_object('precision', v_precision);
    if v_type = 'money' then
      v_options := v_options || jsonb_build_object('symbol',
        coalesce(nullif(left(trim(p->>'currency'), 8), ''), 'KSh'));
    end if;
  elsif v_type = 'date' then
    v_options := '{"dateFormat": {"name": "friendly"}}';
  elsif v_type = 'datetime' then
    v_options := '{"dateFormat": {"name": "friendly"}, "timeFormat": {"name": "12hour"},
                   "timeZone": "Africa/Nairobi"}';
  elsif v_type = 'checkbox' then
    v_options := '{"icon": "check", "color": "greenBright"}';
  elsif v_type in ('choice', 'choices') then
    if jsonb_typeof(p->'choices') is distinct from 'array'
       or jsonb_array_length(p->'choices') = 0 then
      raise exception 'no_choices' using errcode = '22023';
    end if;
    if jsonb_array_length(p->'choices') > 1000
       or exists (select 1 from jsonb_array_elements(p->'choices') c
                   where length(trim(coalesce(c->>'name', ''))) not between 1 and 200) then
      raise exception 'bad_choices' using errcode = '22023';
    end if;
    select jsonb_build_object('choices', jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'name', trim(c->>'name'),
             'color', nullif(left(coalesce(c->>'color', ''), 30), ''))) order by n))
      into v_options
      from jsonb_array_elements(p->'choices') with ordinality x(c, n);
  elsif v_type = 'links' then
    -- Only to a table the caller manages (it gets a field too), and that
    -- Airtable has.
    perform private.grid_require(p_user, coalesce((p->>'table')::bigint, 0), 3);
    select jsonb_build_object('linkedTableId', airtable_id) into v_options
      from private.grid_tables
     where id = (p->>'table')::bigint and source = 'airtable' and airtable_id is not null;
    if v_options is null then
      raise exception 'link_not_in_airtable' using errcode = '22023';
    end if;
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'name', trim(p->>'name'), 'type', v_air, 'options', v_options));
end $$;

-- Adds the field [p] to [p_table], in Airtable first. Its id here; null:
-- Airtable didn't answer, so it may or may not be there.
create or replace function public.grid_field_add(p_token text, p_table bigint, p jsonb)
returns bigint language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  t private.grid_tables;
  v_name text := trim(coalesce(p->>'name', ''));
  v_field jsonb;
  v_resp jsonb;
  v_status int;
  v_id bigint;
begin
  perform private.grid_require(me, p_table, 3);
  if length(v_name) not between 1 and 200 or p ? 'id' then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  select * into t from private.grid_tables where id = p_table;
  if t.source is distinct from 'airtable' then
    return public.grid_field_save(p_token, p_table, p);
  end if;
  -- Two at once: one after the other, so the names are looked at again.
  perform pg_advisory_xact_lock(hashtextextended('grid_field_add:' || p_table, 0));
  if exists (select 1 from private.grid_fields
              where table_id = p_table and deleted_at is null and lower(name) = lower(v_name)) then
    raise exception 'name_taken' using errcode = '22023';
  end if;
  if (select count(*) from private.grid_fields
       where table_id = p_table and deleted_at is null) >= 200 then
    raise exception 'too_many_columns' using errcode = '22023';
  end if;
  v_field := private.grid_field_for_airtable(me, p);
  perform private.grid_call_may();
  begin
    v_resp := private.grid_call('POST',
      'meta/bases/' || (select base_id from private.airtable_config where id = 1)
        || '/tables/' || t.airtable_id || '/fields', v_field);
  exception when others then
    if sqlerrm <> 'airtable_unsure' then raise; end if;
  end;
  v_status := (v_resp->>'status')::int;
  if v_status in (401, 403, 404) then
    raise exception 'airtable_schema_denied' using errcode = 'P0001';
  elsif v_status = 422 then
    raise exception 'airtable_field_refused' using errcode = 'P0001';
  end if;
  if v_status = 429 then
    perform private.grid_call_check(v_resp, true);
  end if;
  if v_status is distinct from 200 or v_resp#>>'{body,id}' is null then
    if coalesce((p->>'sensitive')::boolean, false) then
      insert into private.grid_fields_expected (table_id, name) values (p_table, lower(v_name))
        on conflict (table_id, name) do update set at = now();
    end if;
    return null;
  end if;
  -- What it leaves out is as it was asked for.
  v_field := v_field || jsonb_strip_nulls(v_resp->'body');
  -- A read of the columns that came in between may have it already.
  insert into private.grid_fields as f
      (table_id, airtable_id, name, type, options, position, sensitive)
    values (p_table, v_field->>'id', left(v_field->>'name', 200),
      private.grid_type_of(v_field->>'type'),
      private.grid_options_of(v_field)
        || case when p->>'type' = 'links' then jsonb_build_object('table', (p->>'table')::bigint)
                else '{}'::jsonb end,
      coalesce((select max(position) from private.grid_fields where table_id = p_table), 0) + 1,
      coalesce((p->>'sensitive')::boolean, false))
    on conflict (table_id, airtable_id) do update
      set sensitive = excluded.sensitive, deleted_at = null, updated_at = now()
    returning f.id into v_id;
  perform private.grid_bump(p_table, true);
  if p->>'type' = 'links' then
    -- The field Airtable made at the other end: the columns are read again
    -- by the next grid_changes_next. Not here, where a slow answer would
    -- take back what was just added.
    update private.grid_import_state set schema_at = null where id = 1;
  end if;
  return v_id;
end $$;

do $$
begin
  revoke all on function private.grid_field_for_airtable(bigint, jsonb)
    from public, anon, authenticated;
  revoke all on function private.grid_field_expected() from public, anon, authenticated;
  revoke all on function public.grid_field_add(text, bigint, jsonb)
    from public, anon, authenticated;
  grant execute on function public.grid_field_add(text, bigint, jsonb) to anon, authenticated;
end $$;
