-- A tag that isn't there yet is made while a cell is filled in
-- (docs/tables.md). Asked 2026-12-30: as in Airtable, for everyone who may
-- change the table's records.
--
-- * The app sends "new:<colour>:<name>" in place of an option's id, in
--   grid_save and grid_add. Nothing is made until the cell is saved.
-- * One called that already (capitals aside) is taken instead, so two people
--   adding the same tag, or one sent twice, make one tag.
-- * In a table Airtable is in charge of, Airtable makes the option as it
--   takes the cell (typecast, sent only then); its options are read again
--   right after, for the id and colour it gave.
-- * Renaming, colours and taking options away stay with those who manage
--   the table.
-- Safe to run again.

-- {colour, name} of a new option, null for anything else.
create or replace function private.grid_new_choice(p jsonb)
returns text[] language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) = 'string' and p #>> '{}' like 'new:%' then
    (select array[m[1], trim(regexp_replace(m[2], '\s+', ' ', 'g'))]
       from regexp_match(p #>> '{}', '^new:([A-Za-z0-9]{0,30}):(.*)$') m
      where m is not null) end;
$$;

-- The parts of a cell of options: one, several or none.
create or replace function private.grid_choice_parts(p jsonb)
returns setof jsonb language sql immutable set search_path = '' as $$
  select e from jsonb_array_elements(case jsonb_typeof(p)
    when 'array' then p when 'string' then jsonb_build_array(p) else '[]' end) e;
$$;

create or replace function private.grid_says_new(p jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select exists (select 1 from private.grid_choice_parts(p) e
                  where private.grid_new_choice(e) is not null);
$$;

-- [e], or the option of [f] that is called what it asks for.
create or replace function private.grid_known_choice(f private.grid_fields, e jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce((
    select c->'id' from jsonb_array_elements(coalesce(f.options->'choices', '[]')) with ordinality x(c, n)
     where lower(trim(c->>'name')) = lower((private.grid_new_choice(e))[2])
     order by coalesce((c->>'gone')::boolean, false), n limit 1), e);
$$;

create or replace function private.grid_known_choices(f private.grid_fields, p jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select case when not private.grid_says_new(p) then p
    when jsonb_typeof(p) = 'array' then (
      select jsonb_agg(private.grid_known_choice(f, e) order by n)
        from jsonb_array_elements(p) with ordinality x(e, n))
    else private.grid_known_choice(f, p) end;
$$;

-- [f] with the options [p] asks for that it doesn't have. [p_here]: with ids
-- of their own; otherwise as they were asked for, until Airtable names them.
create or replace function private.grid_with_new(
  f private.grid_fields, p jsonb, p_here boolean)
returns private.grid_fields language plpgsql volatile set search_path = '' as $$
declare
  e jsonb;
  v text[];
  v_known jsonb;
  v_choices jsonb := coalesce(f.options->'choices', '[]');
begin
  if f.type not in ('choice', 'choices') or not private.grid_says_new(p) then
    return f;
  end if;
  for e in select * from private.grid_choice_parts(p) loop
    v := private.grid_new_choice(e);
    continue when v is null;
    if length(v[2]) not between 1 and 200 then
      raise exception 'bad_choices' using errcode = '22023';
    end if;
    select c into v_known from jsonb_array_elements(v_choices) c
     where lower(trim(c->>'name')) = lower(v[2])
     order by coalesce((c->>'gone')::boolean, false) limit 1;
    if v_known is null then
      if jsonb_array_length(v_choices) >= 1000 then
        raise exception 'too_many_choices' using errcode = '22023';
      end if;
      v_choices := v_choices || jsonb_build_array(jsonb_build_object(
        'id', case when p_here
                   then to_jsonb('sel' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 14))
                   else e end,
        'name', v[2], 'color', v[1]));
    elsif coalesce((v_known->>'gone')::boolean, false) then
      -- Taken away before: back, with the records that still have it.
      select jsonb_agg(case when c->'id' = v_known->'id' then c - 'gone' else c end order by n)
        into v_choices from jsonb_array_elements(v_choices) with ordinality x(c, n);
    end if;
  end loop;
  f.options := coalesce(f.options, '{}') || jsonb_build_object('choices', v_choices);
  return f;
end $$;

-- [p_changes] ({column: {from, to}}) with the ids of the options they ask
-- for by name. [p_make]: those that aren't there are made.
create or replace function private.grid_new_in_changes(
  p_table bigint, p_level int, p_changes jsonb, p_make boolean)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  f private.grid_fields;
  g private.grid_fields;
  k text;
  c jsonb;
begin
  for k, c in select * from jsonb_each(p_changes) order by 1 loop
    continue when not private.grid_says_new(c->'to') and not private.grid_says_new(c->'from');
    f := null;
    if p_make then
      select * into f from private.grid_fields
       where table_id = p_table and id::text = k and deleted_at is null
         and type in ('choice', 'choices') and (p_level = 3 or not sensitive) for update;
    else
      select * into f from private.grid_fields
       where table_id = p_table and id::text = k and deleted_at is null
         and type in ('choice', 'choices') and (p_level = 3 or not sensitive);
    end if;
    -- Refused where the cell is looked at.
    continue when f.id is null;
    if p_make then
      g := private.grid_with_new(f, c->'to', true);
      if g.options is distinct from f.options then
        update private.grid_fields set options = g.options, updated_at = now() where id = f.id;
        perform private.grid_bump(p_table, true);
      end if;
      f := g;
    end if;
    p_changes := p_changes || jsonb_build_object(k, c || jsonb_strip_nulls(jsonb_build_object(
      'from', private.grid_known_choices(f, c->'from'),
      'to', private.grid_known_choices(f, c->'to'))));
  end loop;
  return p_changes;
end $$;

-- The same for a new record's cells ({column: value}).
create or replace function private.grid_new_in_cells(
  p_table bigint, p_level int, p_cells jsonb, p_make boolean)
returns jsonb language sql volatile security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(k, v->'to'), '{}')
    from jsonb_each(private.grid_new_in_changes(p_table, p_level,
      (select coalesce(jsonb_object_agg(k, jsonb_build_object('to', v)), '{}')
         from jsonb_each(p_cells) e(k, v)), p_make)) x(k, v);
$$;

-- After Airtable took [p_fields] with new options in them: the options as
-- it has them now. It was saved there whatever goes wrong here.
create or replace function private.grid_choices_read(p_table bigint, p_fields jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare v_resp jsonb;
begin
  begin
    v_resp := private.grid_call('GET', 'meta/bases/'
      || (select base_id from private.airtable_config where id = 1) || '/tables');
  exception when others then
    v_resp := null;
  end;
  if v_resp->>'status' is distinct from '200' then
    raise exception 'airtable_unsure' using errcode = 'P0001';
  end if;
  update private.grid_fields f
     set options = f.options || private.grid_options_of(x), updated_at = now()
    from private.grid_tables t,
         jsonb_array_elements(v_resp#>'{body,tables}') b,
         jsonb_array_elements(b->'fields') x
   where t.id = p_table and b->>'id' = t.airtable_id and f.table_id = p_table
     and f.airtable_id = x->>'id' and p_fields ? f.airtable_id
     and f.type in ('choice', 'choices')
     and x->>'type' in ('singleSelect', 'multipleSelects');
  if exists (
    select 1 from private.grid_fields f, private.grid_choice_parts(p_fields->f.airtable_id) n
     where f.table_id = p_table and f.type in ('choice', 'choices')
       and p_fields ? f.airtable_id
       and not exists (select 1 from jsonb_array_elements(f.options->'choices') c
                        where c->'name' = n)) then
    raise exception 'airtable_unsure' using errcode = 'P0001';
  end if;
  perform private.grid_bump(p_table, true);
end $$;

do $do$
declare
  v_took text := $t$perform private.grid_call_check(v_resp, true);$t$;
  v_checked text := $t$if v_new and v_resp->>'status' = '422' then
      raise exception 'airtable_choice_refused' using errcode = 'P0001';
    end if;
    perform private.grid_call_check(v_resp, true);
    if v_new then
      perform private.grid_choices_read(p_table, v_fields);
    end if;$t$;
  v_body text := $t$jsonb_build_object('fields', v_fields, 'returnFieldsByFieldId', true)$t$;
  v_typed text := $t$jsonb_build_object('fields', v_fields, 'returnFieldsByFieldId', true)
        || case when v_new then '{"typecast": true}'::jsonb else '{}'::jsonb end$t$;
  v_mine text := $t$v_mine text[] := '{}';$t$;
  v_mine_new text := $t$v_mine text[] := '{}';
  v_new boolean := false;$t$;
  v_add text := $t$v_mine := v_mine || k;$t$;
  v_add_new text := $t$v_mine := v_mine || k;
    v_new := v_new or f.type in ('choice', 'choices') and private.grid_says_new(v_to);$t$;
  v_field text := $t$f := private.grid_airtable_field(p_user, p_level, p_table, k);$t$;
begin
  if (select prosrc from pg_proc
       where oid = 'private.grid_save_airtable(bigint,int,bigint,text,jsonb)'::regprocedure)
     like '%grid_new_in_changes%' then
    return;
  end if;
  perform private.patch_function('private.grid_save_airtable(bigint,int,bigint,text,jsonb)', array[
    [v_mine, v_mine_new],
    ['-- What can''t be is refused before Airtable is asked.',
     $t$-- New options one at a time, so the same one isn't made twice.
  if exists (select 1 from jsonb_each(p_changes) e(k, v) where private.grid_says_new(v->'to')
              or private.grid_says_new(v->'from')) then
    perform pg_advisory_xact_lock(hashtextextended('grid_choice:' || p_table, 0));
    p_changes := private.grid_new_in_changes(p_table, p_level, p_changes, false);
  end if;
  -- What can't be is refused before Airtable is asked.$t$],
    [$t$private.grid_airtable_field(p_user, p_level, p_table, k), c->'to', r.cells->k);$t$,
     $t$private.grid_with_new(private.grid_airtable_field(p_user, p_level, p_table, k),
        c->'to', false), c->'to', r.cells->k);$t$],
    [v_field, $t$f := private.grid_with_new(
      private.grid_airtable_field(p_user, p_level, p_table, k), c->'to', false);$t$],
    [$t$if private.grid_same(f, v_raw->f.airtable_id, v_now) is not true then$t$,
     $t$if private.grid_same(f, v_raw->f.airtable_id, v_now) is not true
       -- Made there a moment ago; not read here yet.
       or f.type in ('choice', 'choices') and private.grid_says_new(v_now) then$t$],
    [v_add, v_add_new], [v_body, v_typed], [v_took, v_checked]]);
  perform private.patch_function('private.grid_add_airtable(bigint,int,bigint,jsonb)', array[
    [v_mine, v_mine_new],
    ['for k, c in select * from jsonb_each(p_cells) loop',
     $t$if exists (select 1 from jsonb_each(p_cells) e(k, v) where private.grid_says_new(v)) then
    perform pg_advisory_xact_lock(hashtextextended('grid_choice:' || p_table, 0));
    p_cells := private.grid_new_in_cells(p_table, p_level, p_cells, false);
  end if;
  for k, c in select * from jsonb_each(p_cells) loop$t$],
    [v_field, $t$f := private.grid_with_new(
      private.grid_airtable_field(p_user, p_level, p_table, k), c, false);$t$],
    [v_add, v_add_new], [v_body, v_typed], [v_took, v_checked]]);
  perform private.patch_function('public.grid_save(text,bigint,text,jsonb)', array[
    ['perform private.grid_open(p_table);', $t$perform private.grid_open(p_table);
  p_changes := private.grid_new_in_changes(p_table, v_level, p_changes, true);$t$]]);
  perform private.patch_function('public.grid_add(text,bigint,text,jsonb)', array[
    ['perform private.grid_open(p_table);', $t$perform private.grid_open(p_table);
  p_cells := private.grid_new_in_cells(p_table, v_level, p_cells, true);$t$]]);
end $do$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_new_choice',
              'grid_choice_parts', 'grid_says_new', 'grid_known_choice', 'grid_known_choices',
              'grid_with_new', 'grid_new_in_changes', 'grid_new_in_cells', 'grid_choices_read')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
