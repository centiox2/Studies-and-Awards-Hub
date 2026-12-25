-- New tables made in the app (docs/tables.md). Asked 2026-12-25.
--
-- * public.grid_table_make: whoever has the Tables page may make one, but a
--   director, who only views. It is made in Airtable first, as fields are
--   (20270113090000_grid_field_add.sql), and kept here as Airtable answers;
--   or, when that isn't allowed, only in the app. Whoever made it manages
--   it, admins see it, and nobody else until they are given it.
-- * What is in Airtable already is never changed or deleted: a new table is
--   the one thing sent there.
-- * Each table carries a reference of its own (in its description in
--   Airtable). Sent again, or read by the nightly copy after Airtable didn't
--   answer (grid_tables_expected), the same one is found by it, so there is
--   never a second.
-- * public.grid_table_save: a table made only in the app can be renamed and
--   deleted by whoever manages it, and put back by an admin. One that is in
--   Airtable can't, until it's deleted there; its name follows Airtable's.
-- * public.grid_access_set: whoever made a table may share it (view and
--   edit). Only admins let someone else manage a table, as before.
-- * public.grid_rows_add: several records at once, for a table made from
--   rows.
-- Safe to run again.

alter table private.grid_tables add column if not exists created_by bigint
  references private.app_users (id) on delete set null;
alter table private.grid_tables add column if not exists made_ref text;
create unique index if not exists grid_tables_made_ref_idx
  on private.grid_tables (made_ref) where made_ref is not null;
-- Airtable no longer has it.
alter table private.grid_tables add column if not exists airtable_gone boolean not null default false;
create index if not exists grid_tables_created_by_idx on private.grid_tables (created_by);

-- Sent to Airtable without an answer: it may be there all the same.
create table if not exists private.grid_tables_expected (
  ref text primary key,
  user_id bigint not null references private.app_users (id) on delete cascade,
  name text not null,
  fields jsonb not null,
  at timestamptz not null default now()
);
create index if not exists grid_tables_expected_user_idx on private.grid_tables_expected (user_id);
alter table private.grid_tables_expected enable row level security;
revoke all on private.grid_tables_expected from public, anon, authenticated;

-- ---- 1. Who, and what it may be called -------------------------------------

-- Whoever has the Tables page, but someone who only views.
create or replace function private.grid_may_make(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((
    select u.role = 'admin' or u.role <> 'director' and exists (
        select 1 from private.grid_tables t
         where t.archived_at is null and private.grid_level(u.id, t.id) > 0)
      from private.app_users u where u.id = p_user and u.active), false);
$$;

-- Admins, and whoever made the table while they still manage it.
create or replace function private.grid_may_share(p_user bigint, p_table bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((
    select u.role = 'admin' or t.created_by = u.id and private.grid_level(u.id, t.id) = 3
      from private.app_users u, private.grid_tables t
     where u.id = p_user and u.active and t.id = p_table), false);
$$;

-- Made in the app and nowhere else: this is where it's renamed and deleted.
create or replace function private.grid_app_only(p_table bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.grid_tables
    where id = p_table and practice_of is null
      and (source = 'app' and airtable_id is null
           -- Deleted in Airtable: what is left of it is only here.
           or source = 'airtable' and airtable_gone));
$$;

-- [p_name] as table [p_table] (null: a new one) can be called. A name that
-- belongs to something [p_user] doesn't see is refused without saying why.
create or replace function private.grid_table_name(
  p_user bigint, p_name text, p_table bigint default null)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v text := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_other bigint;
begin
  if length(v) not between 1 and 80 or v ~ '[[:cntrl:]]' then
    raise exception 'bad_name' using errcode = '22023';
  end if;
  -- The copy from Airtable leaves these alone (grid_apply_schema).
  if v ~* 'password' then
    raise exception 'name_not_allowed' using errcode = '22023';
  end if;
  select id into v_other from private.grid_tables
   where archived_at is null and id is distinct from p_table and lower(name) = lower(v)
   order by private.grid_level(p_user, id) desc limit 1;
  if v_other is not null then
    raise exception '%', case when private.grid_level(p_user, v_other) > 0
      then 'table_name_taken' else 'name_not_allowed' end using errcode = '22023';
  end if;
  -- On its way to Airtable. One's own is sent again (grid_table_make).
  if exists (select 1 from private.grid_tables_expected
              where lower(name) = lower(v) and (p_table is not null or user_id <> p_user)) then
    raise exception 'name_not_allowed' using errcode = '22023';
  end if;
  return v;
end $$;

-- ---- 2. Its fields ---------------------------------------------------------

-- The fields of a new table: {fields: [{name, type, choices, precision,
-- currency, sensitive}], left_out: [names]}. From [p]'s 'copy_of' (a table
-- [p_user] sees: its fields as far as they see them, and no records) or its
-- 'fields'. The first is short text: it names the records.
create or replace function private.grid_new_fields(p_user bigint, p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_level int;
  v_fields jsonb := '[]';
  v_left jsonb := '[]';
  v_choices jsonb;
  f private.grid_fields;
  x jsonb;
begin
  if p ? 'copy_of' then
    v_level := private.grid_require(p_user, (p->>'copy_of')::bigint, 1);
    for f in select * from private.grid_fields
              where table_id = (p->>'copy_of')::bigint and deleted_at is null
                and (v_level = 3 or not sensitive) order by position, id loop
      if v_fields = '[]' then
        v_fields := jsonb_build_array(jsonb_build_object('name', trim(f.name), 'type', 'text'));
        continue;
      end if;
      v_choices := null;
      if f.type in ('choice', 'choices') then
        select jsonb_agg(jsonb_build_object('name', c.name, 'color', c.color) order by c.n)
          into v_choices
          from (select distinct on (lower(trim(o->>'name'))) trim(o->>'name') as name,
                       coalesce(o->>'color', '') as color, n
                  from jsonb_array_elements(coalesce(f.options->'choices', '[]'))
                    with ordinality y(o, n)
                 where coalesce(o->>'gone', '') <> 'true' and trim(coalesce(o->>'name', '')) <> ''
                 order by lower(trim(o->>'name')), n) c;
      end if;
      -- A link would put a field in the other table as well.
      if f.type in ('links', 'people') or f.type in ('choice', 'choices') and v_choices is null
         or exists (select 1 from jsonb_array_elements(v_fields) e
                     where lower(e->>'name') = lower(trim(f.name))) then
        v_left := v_left || to_jsonb(f.name);
        continue;
      end if;
      v_fields := v_fields || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'name', trim(f.name), 'type', f.type, 'choices', v_choices,
        'precision', case when f.type in ('number', 'money')
          then least(coalesce((f.options->>'precision')::int, 2), 7) end,
        'currency', f.options->>'currency', 'sensitive', nullif(f.sensitive, false))));
    end loop;
  else
    if jsonb_typeof(p->'fields') is distinct from 'array' then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    for x in select e from jsonb_array_elements(p->'fields') e loop
      if jsonb_typeof(x) <> 'object'
         or length(trim(coalesce(x->>'name', ''))) not between 1 and 200 then
        raise exception 'bad_field_name' using errcode = '22023';
      end if;
      if x->>'type' in ('links', 'people') then
        raise exception 'bad_type' using errcode = '22023';
      end if;
      if v_fields = '[]' and (x->>'type' is distinct from 'text' or x->>'sensitive' = 'true') then
        raise exception 'first_column' using errcode = '22023';
      end if;
      if jsonb_typeof(x->'choices') = 'array' and (
           select count(*) <> count(distinct lower(trim(c->>'name')))
             from jsonb_array_elements(x->'choices') c) then
        raise exception 'bad_choices' using errcode = '22023';
      end if;
      v_fields := v_fields || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'name', trim(x->>'name'), 'type', x->>'type', 'choices', x->'choices',
        'precision', x->'precision', 'currency', x->>'currency',
        'sensitive', case when x->>'sensitive' = 'true' then true end)));
    end loop;
    if (select count(*) <> count(distinct lower(e->>'name'))
          from jsonb_array_elements(v_fields) e) then
      raise exception 'name_taken' using errcode = '22023';
    end if;
  end if;
  if v_fields = '[]' then
    raise exception 'bad_value' using errcode = '22023';
  elsif jsonb_array_length(v_fields) > 200 then
    raise exception 'too_many_columns' using errcode = '22023';
  end if;
  -- What doesn't fit is refused here, wherever the table goes.
  for x in select e from jsonb_array_elements(v_fields) e loop
    perform private.grid_field_for_airtable(p_user, x);
  end loop;
  return jsonb_build_object('fields', v_fields, 'left_out', v_left);
end $$;

-- ---- 3. Keeping it ---------------------------------------------------------

-- The table [p_user] made, as Airtable describes it ([p_air]) or, null, only
-- in the app. [p_late]: found afterwards, so it may hold records already.
create or replace function private.grid_table_keep(
  p_user bigint, p_ref text, p_name text, p_fields jsonb, p_air jsonb, p_late boolean)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  v_id bigint;
  v_asked jsonb;
  v_as jsonb;
  x jsonb;
  n int;
begin
  insert into private.grid_tables
      (name, position, source, airtable_id, airtable_view, created_by, made_ref)
    values (p_name, coalesce((select max(position) from private.grid_tables), 0) + 1,
      case when p_air is null then 'app' else 'airtable' end, p_air->>'id',
      (select v->>'id' from jsonb_array_elements(p_air->'views') with ordinality y(v, m)
        where v->>'type' = 'grid' order by m limit 1),
      p_user, p_ref)
    returning id into v_id;
  if p_air is null then
    for x, n in select e, m from jsonb_array_elements(p_fields) with ordinality y(e, m) loop
      v_as := private.grid_field_for_airtable(p_user, x);
      if v_as#>'{options,choices}' is not null then
        v_as := jsonb_set(v_as, '{options,choices}', (
          select jsonb_agg(c || jsonb_build_object('id',
                   'sel' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 14)) order by m)
            from jsonb_array_elements(v_as#>'{options,choices}') with ordinality y(c, m)));
      end if;
      insert into private.grid_fields (table_id, name, type, options, position, sensitive)
        values (v_id, x->>'name', x->>'type', private.grid_options_of(v_as) - 'locked', n,
                coalesce((x->>'sensitive')::boolean, false));
    end loop;
  else
    -- Empty, so there's nothing to read; from now on it's kept like the rest.
    insert into private.grid_imports (table_id, wanted_at, last_at, last_ok_at, changes_from)
      values (v_id, case when p_late then now() end, now(), now(), now());
    for x, n in select e, m from jsonb_array_elements(p_air->'fields') with ordinality y(e, m) loop
      select e into v_asked from jsonb_array_elements(p_fields) e
       where lower(e->>'name') = lower(trim(x->>'name')) limit 1;
      -- What Airtable leaves out is as it was asked for.
      v_as := case when v_asked is null then '{}'
                   else private.grid_field_for_airtable(p_user, v_asked) end
              || jsonb_strip_nulls(x);
      insert into private.grid_fields
          (table_id, airtable_id, name, type, options, position, sensitive)
        values (v_id, x->>'id', left(coalesce(nullif(trim(x->>'name'), ''), 'Column'), 200),
                private.grid_type_of(v_as->>'type'), private.grid_options_of(v_as), n,
                coalesce((v_asked->>'sensitive')::boolean, false));
    end loop;
  end if;
  -- Admins manage every table already.
  insert into private.grid_access (table_id, user_id, level)
    select v_id, u.id, 3 from private.app_users u where u.id = p_user and u.role <> 'admin';
  perform private.grid_bump(v_id, true);
  return v_id;
end $$;

-- The table among Airtable's [p_tables] that was made with [p_ref].
create or replace function private.grid_table_found(p_tables jsonb, p_ref text, p_name text)
returns jsonb language sql stable security definer set search_path = '' as $$
  -- Someone may have copied it in Airtable, description and all.
  select t from jsonb_array_elements(p_tables) with ordinality y(t, n)
   where position(p_ref in coalesce(t->>'description', '')) > 0
     and t->>'name' !~* 'password'
     and not exists (select 1 from private.grid_tables g where g.airtable_id = t->>'id')
   order by lower(trim(t->>'name')) = lower(p_name) desc, n limit 1;
$$;

-- Tables Airtable made without saying so are taken in when its tables are
-- next read; one that never came is forgotten after a week.
create or replace function private.grid_tables_adopt(p_tables jsonb)
returns int language plpgsql security definer set search_path = '' as $$
declare
  w private.grid_tables_expected;
  v_air jsonb;
  n int := 0;
begin
  if not exists (select 1 from private.grid_tables_expected)
     or not pg_try_advisory_xact_lock(hashtextextended('grid_table_make', 0)) then
    return 0;
  end if;
  for w in select * from private.grid_tables_expected order by at loop
    v_air := private.grid_table_found(p_tables, w.ref, w.name);
    if v_air is not null then
      perform private.grid_table_keep(w.user_id, w.ref, w.name, w.fields, v_air, true);
      n := n + 1;
    end if;
    delete from private.grid_tables_expected
     where ref = w.ref and (v_air is not null or at < now() - interval '7 days');
  end loop;
  return n;
end $$;

-- As in 20270112090000_grid_row_order.sql, and takes in those.
create or replace function private.grid_import_schema(p_add text[] default '{}')
returns int language plpgsql security definer set search_path = '' as $$
declare
  r jsonb;
  v_added int;
begin
  r := private.airtable_get('meta/bases/' ||
    (select base_id from private.airtable_config where id = 1) || '/tables');
  if r->>'status' <> '200' then
    raise exception 'airtable_error_%', r->>'status' using errcode = 'P0001';
  end if;
  v_added := private.grid_tables_adopt(r#>'{body,tables}');
  v_added := v_added + private.grid_apply_schema(r#>'{body,tables}', p_add);
  update private.grid_tables g set airtable_view = x.view
    from (select t->>'id' as id,
                 (select v->>'id' from jsonb_array_elements(t->'views') with ordinality y(v, n)
                   where v->>'type' = 'grid' order by n limit 1) as view
            from jsonb_array_elements(r#>'{body,tables}') t) x
   where g.airtable_id = x.id and g.source = 'airtable'
     and g.airtable_view is distinct from x.view;
  -- Renamed there: renamed here, unless another has that name.
  update private.grid_tables g set name = x.name, updated_at = now()
    from (select t->>'id' as id, left(trim(t->>'name'), 80) as name
            from jsonb_array_elements(r#>'{body,tables}') t) x
   where g.airtable_id = x.id and g.source = 'airtable' and g.name <> x.name
     and x.name <> '' and x.name !~* 'password'
     and not exists (select 1 from private.grid_tables o
                      where o.id <> g.id and o.archived_at is null
                        and lower(trim(o.name)) = lower(x.name));
  -- Deleted there: whoever manages it may put it away here too.
  update private.grid_tables g set airtable_gone = not g.airtable_gone
   where g.source = 'airtable' and g.airtable_id is not null and g.practice_of is null
     and jsonb_array_length(r#>'{body,tables}') > 0
     and g.airtable_gone = exists (
       select 1 from jsonb_array_elements(r#>'{body,tables}') t where t->>'id' = g.airtable_id);
  return v_added;
end $$;

-- As in 20270108100000_grid_import.sql, but not both in one go: a table
-- taken in, and another copied.
create or replace function private.grid_import_next()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_local timestamp := now() at time zone 'Africa/Nairobi';
  v_night boolean := extract(hour from v_local) between 3 and 5;
  v_from timestamptz := (date_trunc('day', v_local) + interval '3 hours')
                        at time zone 'Africa/Nairobi';
  v_table bigint;
  v_error text;
  v_new int := 0;
begin
  select i.table_id into v_table
    from private.grid_imports i join private.grid_tables t on t.id = i.table_id
   where t.source = 'airtable' and t.archived_at is null and not t.airtable_gone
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
      v_new := private.grid_import_schema();
    exception when others then
      v_error := left(sqlerrm, 200);
    end;
    -- Tried again in an hour; records are still copied with the columns
    -- known, and what doesn't fit shows in the check.
    update private.grid_import_state
       set schema_at = now(), schema_error = v_error where id = 1;
  end if;
  -- One was taken in: whoever makes, renames or deletes a table waits for
  -- this to end, so the copying starts with the next minute.
  if v_new > 0 then return jsonb_build_object('added', v_new); end if;
  return private.grid_import(v_table) || jsonb_build_object('table', v_table);
end $$;

-- ---- 4. Making it ----------------------------------------------------------

-- Makes a table: [p] is {ref, name, fields | copy_of, where}. 'ref' is chosen
-- by the app and stays the same when it asks again; 'where' is 'airtable'
-- (there too) or 'app'. Returns {table, source, left_out}, or {unsure: true}
-- when Airtable didn't answer: ask again with the same ref to find out.
create or replace function public.grid_table_make(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  v_ref text := coalesce(p->>'ref', '');
  v_there boolean := coalesce(p->>'where', 'airtable') <> 'app';
  v_admin boolean;
  v_name text;
  v_new jsonb;
  v_base text;
  v_resp jsonb;
  v_status int;
  v_tables jsonb;
  v_air jsonb;
  v_same text;
  v_id bigint;
  t private.grid_tables;
  w private.grid_tables_expected;
begin
  if not private.grid_may_make(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_ref !~ '^[A-Za-z0-9]{16}$' then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  -- One at a time: the names are looked at in turn.
  perform pg_advisory_xact_lock(hashtextextended('grid_table_make', 0));
  -- Sent twice: it's there.
  select * into t from private.grid_tables where made_ref = v_ref;
  if t.id is not null then
    if t.created_by is distinct from me then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    return jsonb_build_object('table', t.id, 'source', t.source, 'left_out', '[]'::jsonb);
  end if;
  v_name := private.grid_table_name(me, p->>'name');
  v_new := private.grid_new_fields(me, p);

  -- One of theirs that Airtable didn't answer about.
  select * into w from private.grid_tables_expected
   where user_id = me and (ref = v_ref or lower(name) = lower(v_name))
   order by ref = v_ref desc limit 1;
  if w.ref is null then
    v_admin := exists (select 1 from private.app_users where id = me and role = 'admin');
    -- Against tables without end: 5 a day and 50 in all, 30 a day for admins.
    if (select count(*) from private.grid_tables
         where created_by = me and created_at > now() - interval '24 hours')
       + (select count(*) from private.grid_tables_expected where user_id = me)
         >= (case when v_admin then 30 else 5 end)
       or not v_admin and (select count(*) from private.grid_tables
                            where created_by = me and archived_at is null) >= 50 then
      raise exception 'too_many_tables' using errcode = '22023';
    end if;
  end if;

  if v_there or w.ref is not null then
    perform private.grid_call_may();
    select base_id into v_base from private.airtable_config where id = 1;
    v_resp := private.grid_call('GET', 'meta/bases/' || v_base || '/tables');
    v_status := (v_resp->>'status')::int;
    if v_status in (401, 403, 404) then
      raise exception 'airtable_table_denied' using errcode = 'P0001';
    end if;
    perform private.grid_call_check(v_resp);
    v_tables := coalesce(v_resp#>'{body,tables}', '[]');
    if w.ref is not null then
      v_air := private.grid_table_found(v_tables, w.ref, w.name);
      if v_air is not null then
        v_id := private.grid_table_keep(me, w.ref, w.name, w.fields, v_air, true);
        delete from private.grid_tables_expected where ref = w.ref;
        return jsonb_build_object('table', v_id, 'source', 'airtable', 'left_out', '[]'::jsonb);
      elsif w.at > now() - interval '30 seconds' then
        -- It may still be on its way.
        return jsonb_build_object('unsure', true);
      end if;
      delete from private.grid_tables_expected where ref = w.ref;
    end if;
    -- The same, when even that wasn't noted (the database gave up waiting).
    v_air := private.grid_table_found(v_tables, v_ref, v_name);
    if v_air is not null then
      v_id := private.grid_table_keep(me, v_ref, v_name, v_new->'fields', v_air, true);
      return jsonb_build_object('table', v_id, 'source', 'airtable', 'left_out', v_new->'left_out');
    end if;
    -- A name Airtable has already. Nothing is said about a table that isn't
    -- in the app, or that isn't open to them.
    select x->>'id' into v_same from jsonb_array_elements(v_tables) x
     where lower(trim(regexp_replace(x->>'name', '\s+', ' ', 'g'))) = lower(v_name) limit 1;
    if v_same is not null then
      raise exception '%', case when exists (
          select 1 from private.grid_tables g
           where g.airtable_id = v_same and g.archived_at is null
             and private.grid_level(me, g.id) > 0)
        then 'table_name_taken' else 'name_not_allowed' end using errcode = '22023';
    end if;
  end if;

  if not v_there then
    v_id := private.grid_table_keep(me, v_ref, v_name, v_new->'fields', null, false);
    return jsonb_build_object('table', v_id, 'source', 'app', 'left_out', v_new->'left_out');
  end if;

  begin
    v_resp := null;
    v_resp := private.grid_call('POST', 'meta/bases/' || v_base || '/tables',
      jsonb_build_object('name', v_name,
        'description', 'Made in the S&A Hub app (ref ' || v_ref || ').',
        'fields', (select jsonb_agg(private.grid_field_for_airtable(me, e) order by n)
                     from jsonb_array_elements(v_new->'fields') with ordinality y(e, n))));
  exception when others then
    if sqlerrm <> 'airtable_unsure' then raise; end if;
  end;
  v_status := (v_resp->>'status')::int;
  if v_status in (401, 403, 404) then
    raise exception 'airtable_table_denied' using errcode = 'P0001';
  elsif v_status = 422 then
    raise exception '%', case when v_resp::text ~* 'duplicate' then 'name_not_allowed'
      else 'airtable_table_refused' end using errcode = 'P0001';
  elsif v_status = 429 then
    perform private.grid_call_check(v_resp, true);
  end if;
  if v_status is distinct from 200 or v_resp#>>'{body,id}' is null then
    insert into private.grid_tables_expected (ref, user_id, name, fields)
      values (v_ref, me, v_name, v_new->'fields');
    -- Its tables are read again soon, and it's taken in if it's there.
    update private.grid_import_state set schema_at = null where id = 1;
    return jsonb_build_object('unsure', true);
  end if;
  v_id := private.grid_table_keep(me, v_ref, v_name, v_new->'fields', v_resp->'body', false);
  return jsonb_build_object('table', v_id, 'source', 'airtable', 'left_out', v_new->'left_out');
end $$;

-- What the caller may do besides what grid_list says: {make, tables: [{id,
-- share, change, deleted_at}]}. 'change': to rename and delete it.
create or replace function public.grid_tables_mine(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return jsonb_build_object('make', private.grid_may_make(me),
    'tables', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id,
          'share', private.grid_may_share(me, t.id),
          'change', private.grid_app_only(t.id), 'deleted_at', t.archived_at) order by t.id)
        from private.grid_tables t where private.grid_level(me, t.id) = 3), '[]'::jsonb));
end $$;

-- ---- 5. Renaming, deleting and putting back --------------------------------

-- As before (a table's name, group, order and whether it's put away), but
-- only a table that is nowhere but in the app is renamed or deleted here,
-- and only an admin puts one back.
create or replace function public.grid_table_save(p_token text, p jsonb)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_id bigint := (p->>'id')::bigint;
  v_name text;
begin
  if v_id is null then
    perform private.grid_require_admin(me);
  else
    perform private.grid_require(me, v_id, 3);
    if (p ? 'name' or p ? 'archived') and not private.grid_app_only(v_id) then
      raise exception 'table_read_only' using errcode = '22023';
    end if;
    if p->>'archived' = 'false' then
      perform private.grid_require_admin(me);
    end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('grid_table_make', 0));
  if v_id is null or p ? 'name' then
    v_name := private.grid_table_name(me, p->>'name', v_id);
  elsif p->>'archived' = 'false' then
    -- Its name may have been given to another meanwhile.
    perform private.grid_table_name(me, name, id) from private.grid_tables
      where id = v_id and archived_at is not null;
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
       set name = coalesce(v_name, name),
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

-- ---- 6. Sharing it ---------------------------------------------------------

create or replace function public.grid_access_read(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if not private.grid_may_share(me, p_table) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'rules', public.grid_access_list(p_token, p_table),
    -- Admins manage every table already.
    'people', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id,
          'name', coalesce(nullif(trim(u.full_name), ''), u.username),
          'role', u.role, 'role_id', u.role_id, 'department_id', u.department_id)
          order by lower(coalesce(nullif(trim(u.full_name), ''), u.username)), u.id)
        from private.app_users u where u.active and u.role <> 'admin'), '[]'::jsonb),
    'roles', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name)
          order by lower(r.name), r.id)
        from private.account_roles r), '[]'::jsonb),
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name)
          order by lower(d.name), d.id)
        from public.departments d
       where d.active or exists (select 1 from private.grid_access a
              where a.table_id = p_table and a.department_id = d.id)), '[]'::jsonb));
end $$;

-- As before for admins. Whoever made the table gives others view or edit;
-- who manages it stays as an admin left it.
create or replace function public.grid_access_set(p_token text, p_table bigint, p_rules jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_managers text[];
  v_now text[];
begin
  if not private.grid_may_share(me, p_table) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  perform private.grid_require(me, p_table, 3);
  if jsonb_typeof(p_rules) is distinct from 'array' or jsonb_array_length(p_rules) > 500 then
    raise exception 'bad_access' using errcode = '22023';
  end if;
  perform private.grid_bump(p_table);
  select array_agg(distinct format('%s/%s/%s/%s', user_id, role_id, department_id, everyone))
    into v_managers from private.grid_access where table_id = p_table and level = 3;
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
  select array_agg(distinct format('%s/%s/%s/%s', user_id, role_id, department_id, everyone))
    into v_now from private.grid_access where table_id = p_table and level = 3;
  if v_now is distinct from v_managers and not exists (
       select 1 from private.app_users where id = me and role = 'admin') then
    raise exception 'manage_by_admin' using errcode = '42501';
  end if;
end $$;

-- ---- 7. Several records at once --------------------------------------------

-- Adds [p_rows] ([{rec, cells}]), all or none: up to 10 where Airtable is in
-- charge (one call there), up to 100 otherwise. Returns how many.
create or replace function public.grid_rows_add(p_token text, p_table bigint, p_rows jsonb)
returns int language plpgsql security definer set search_path = ''
  set statement_timeout = '25s' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 2);
  v_there boolean := (select source = 'airtable' from private.grid_tables where id = p_table);
  v_n int;
  v_records jsonb := '[]';
  v_fields jsonb;
  v_mine text[] := '{}';
  v_resp jsonb;
  f private.grid_fields;
  v_to jsonb;
  x jsonb;
  k text;
  c jsonb;
begin
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  v_n := jsonb_array_length(p_rows);
  if v_n not between 1 and (case when v_there then 10 else 100 end)
     or exists (select 1 from jsonb_array_elements(p_rows) r
                 where jsonb_typeof(r->'cells') is distinct from 'object') then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  if not v_there then
    for x in select r from jsonb_array_elements(p_rows) with ordinality y(r, n) order by n loop
      perform public.grid_add(p_token, p_table, x->>'rec', x->'cells');
    end loop;
    return v_n;
  end if;
  for x in select r from jsonb_array_elements(p_rows) with ordinality y(r, n) order by n loop
    v_fields := '{}';
    for k, c in select * from jsonb_each(x->'cells') loop
      f := private.grid_airtable_field(me, v_level, p_table, k);
      v_to := private.grid_clean(f, c);
      continue when v_to is null;
      v_fields := v_fields || jsonb_build_object(f.airtable_id, private.grid_to_airtable(f, v_to));
      v_mine := v_mine || k;
    end loop;
    v_records := v_records || jsonb_build_array(jsonb_build_object('fields', v_fields));
  end loop;
  perform private.grid_call_may();
  select private.grid_call('POST', a.base_id || '/' || t.airtable_id,
           jsonb_build_object('records', v_records, 'returnFieldsByFieldId', true))
    into v_resp
    from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
  perform private.grid_call_check(v_resp, true);
  perform 1 from private.grid_tables where id = p_table for share;
  for x in select r from jsonb_array_elements(v_resp#>'{body,records}') with ordinality y(r, n)
            order by n loop
    perform private.grid_take(p_table, x->>'id', coalesce(x->'fields', '{}'),
                              (x->>'createdTime')::timestamptz, me, v_mine);
  end loop;
  return v_n;
end $$;

-- ---- 8. Who may call what --------------------------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_may_make', 'grid_may_share',
                    'grid_app_only', 'grid_table_name', 'grid_new_fields', 'grid_table_keep',
                    'grid_table_found', 'grid_tables_adopt', 'grid_import_schema',
                    'grid_import_next')
               or n.nspname = 'public' and p.proname in ('grid_table_make', 'grid_tables_mine',
                    'grid_table_save', 'grid_access_read', 'grid_access_set', 'grid_rows_add')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
