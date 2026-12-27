-- The tables along the top of the Tables page, as in Airtable:
--
-- * description: what a table is for, shown behind the ⓘ on its tab. Airtable's
--   own comes with the nightly copy; one only in the app is written here.
-- * hidden: left out of the tabs and kept in the list of all tables, for
--   everyone. It is about order, not rights: who may open it stays the same.
-- * grid_tables_order: the order of the tabs, for everyone.
--
-- Hiding and ordering are the admins'. Safe to run again.

alter table private.grid_tables add column if not exists description text not null default ''
  check (length(description) <= 1000);
alter table private.grid_tables add column if not exists hidden boolean not null default false;

-- As in 20270109090000_grid_practice.sql, with those two.
create or replace function public.grid_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'group', t.grp, 'icon', t.icon,
        'source', t.source, 'level', l.level, 'archived', t.archived_at is not null,
        'practice_of', t.practice_of,
        'description', t.description, 'hidden', t.hidden,
        'records', (select count(*) from private.grid_rows r
                     where r.table_id = t.id and r.deleted_at is null))
      order by t.position, lower(t.name), t.id)
    from private.grid_tables t
    cross join lateral (select private.grid_level(me, t.id) as level) l
    where l.level > 0 and (t.archived_at is null or l.level = 3)), '[]'::jsonb);
end $$;

-- As in 20270117090000_grid_table_make.sql, with those two.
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
    if (p ? 'name' or p ? 'archived' or p ? 'description') and not private.grid_app_only(v_id) then
      raise exception 'table_read_only' using errcode = '22023';
    end if;
    if p->>'archived' = 'false' or p ? 'hidden' then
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
           description = case when p ? 'description'
                              then left(trim(coalesce(p->>'description', '')), 1000)
                              else description end,
           hidden = coalesce((p->>'hidden')::boolean, hidden),
           position = coalesce((p->>'position')::int, position),
           archived_at = case when not p ? 'archived' then archived_at
                              when (p->>'archived')::boolean then coalesce(archived_at, now()) end,
           updated_at = now()
     where id = v_id;
  end if;
  perform private.grid_bump(v_id);
  return v_id;
end $$;

-- Puts the tables in the order of [p_ids]. Those not named (made or deleted
-- meanwhile) come last, as they were.
create or replace function public.grid_tables_order(p_token text, p_ids jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.grid_require_admin(private.token_user(p_token));
  if jsonb_typeof(p_ids) is distinct from 'array' or jsonb_array_length(p_ids) > 1000 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  -- Two at once, or a table being made, wait for each other.
  perform pg_advisory_xact_lock(hashtextextended('grid_table_make', 0));
  update private.grid_tables t
     set position = o.n, updated_at = now()
    from (select x.id, row_number() over (
              order by w.n nulls last, x.position, lower(x.name), x.id) as n
            from private.grid_tables x
            left join (select e, min(n) n
                         from jsonb_array_elements(p_ids) with ordinality y(e, n)
                        group by e) w on w.e = to_jsonb(x.id)) o
   where t.id = o.id and t.position <> o.n;
end $$;

-- As in 20270117090000_grid_table_make.sql, and reads the descriptions.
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
  -- What it says there about the table, without the app's own reference.
  update private.grid_tables g set description = x.said, updated_at = now()
    from (select t->>'id' as id, left(trim(regexp_replace(coalesce(t->>'description', ''),
                   'Made in the S&A Hub app \(ref \w+\)\.', '')), 1000) as said
            from jsonb_array_elements(r#>'{body,tables}') t) x
   where g.airtable_id = x.id and g.source = 'airtable' and g.description <> x.said;
  -- Deleted there: whoever manages it may put it away here too.
  update private.grid_tables g set airtable_gone = not g.airtable_gone
   where g.source = 'airtable' and g.airtable_id is not null and g.practice_of is null
     and jsonb_array_length(r#>'{body,tables}') > 0
     and g.airtable_gone = exists (
       select 1 from jsonb_array_elements(r#>'{body,tables}') t where t->>'id' = g.airtable_id);
  return v_added;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname = 'grid_import_schema'
               or n.nspname = 'public'
                  and p.proname in ('grid_list', 'grid_table_save', 'grid_tables_order')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
