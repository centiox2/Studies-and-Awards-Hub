-- Columns, choices and access managed in the app (docs/tables.md, T6).
--
-- * grid_field_save: as before, and the first column can't be taken away or
--   kept from people, two columns can't be called the same, and a choice
--   someone else added meanwhile isn't lost.
-- * grid_fields_order: puts the columns in another order.
-- * grid_fields_deleted: the columns taken away, to put back.
-- * grid_access_read: who has a table, and everyone it can be given to.
-- Safe to run again.

-- Adds a column (no id) or changes one: its name, order, whether it's
-- sensitive, its choices, or takes it away (deleted true; false puts it
-- back). Its type stays. A choice left out is kept for the records that
-- have it, marked gone; one the caller hadn't seen yet (not in 'seen', the
-- choice ids they started from) was added meanwhile, and stays. The first
-- column names the records: it's always there, for everyone. While Airtable
-- is in charge only 'sensitive' may change here.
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
  if p ? 'name' and v_name is distinct from f.name and exists (
       select 1 from private.grid_fields o
        where o.table_id = p_table and o.deleted_at is null
          and o.id is distinct from f.id and lower(o.name) = lower(v_name)) then
    raise exception 'name_taken' using errcode = '22023';
  end if;
  if (coalesce((p->>'deleted')::boolean, false) or coalesce((p->>'sensitive')::boolean, false))
     and f.id = (select o.id from private.grid_fields o
                  where o.table_id = p_table and o.deleted_at is null
                  order by o.position, o.id limit 1) then
    raise exception 'first_column' using errcode = '22023';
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
      select jsonb_agg(case when p ? 'seen' and not (p->'seen') @> jsonb_build_array(o->'id')
                            then o else o || '{"gone": true}' end order by n) from jsonb_array_elements(v_options->'choices') with ordinality y(o, n)
       where not exists (select 1 from jsonb_array_elements(v_choices) c
                          where c->'id' = o->'id')), '[]');
    v_options := v_options || jsonb_build_object('choices', v_choices);
  end if;
  if v_type = 'money' and p ? 'currency' then
    v_options := v_options || jsonb_build_object('currency', left(coalesce(p->>'currency', ''), 8));
  end if;
  if v_type in ('number', 'money') and p ? 'precision' then
    if jsonb_typeof(p->'precision') <> 'number' or p->>'precision' !~ '^[0-8]$' then
      raise exception 'bad_value' using errcode = '22023';
    end if;
    v_options := v_options || jsonb_build_object('precision', p->'precision');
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

-- Puts the columns in the order of [p_ids], after the first one (which
-- stays). Columns not named (added meanwhile) come last, as they were.
create or replace function public.grid_fields_order(p_token text, p_table bigint, p_ids jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_first bigint;
begin
  perform private.grid_require(me, p_table, 3);
  if jsonb_typeof(p_ids) is distinct from 'array' or jsonb_array_length(p_ids) > 1000 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.grid_open(p_table);
  -- First: so two at once wait for each other.
  perform private.grid_bump(p_table, true);
  select id into v_first from private.grid_fields
   where table_id = p_table and deleted_at is null order by position, id limit 1;
  update private.grid_fields f
     set position = o.n, updated_at = now()
    from (select x.id, row_number() over (
              order by (x.id = v_first) desc, w.n nulls last, x.position, x.id) as n
            from private.grid_fields x
            left join (select e, min(n) n
                         from jsonb_array_elements(p_ids) with ordinality y(e, n)
                        group by e) w on w.e = to_jsonb(x.id)
           where x.table_id = p_table and x.deleted_at is null) o
   where f.id = o.id and f.position <> o.n;
end $$;

-- The columns taken away, the latest first, with how many records still
-- have something in them.
create or replace function public.grid_fields_deleted(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require(me, p_table, 3);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'type', f.type,
        'options', f.options, 'sensitive', f.sensitive, 'deleted_at', f.deleted_at,
        'records', (select count(*) from private.grid_rows r
                     where r.table_id = p_table and r.deleted_at is null
                       and r.cells ? f.id::text))
        order by f.deleted_at desc, f.id desc)
      from private.grid_fields f
     where f.table_id = p_table and f.deleted_at is not null), '[]'::jsonb);
end $$;

-- Who has access to a table, and the people, roles and departments it can
-- be given to (admins, who alone may give it).
create or replace function public.grid_access_read(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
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

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('grid_field_save', 'grid_fields_order',
                                'grid_fields_deleted', 'grid_access_read')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;
