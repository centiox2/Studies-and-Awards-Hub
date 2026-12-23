-- Practice copies (docs/tables.md, "Try"): a table's columns and records,
-- copied into a table of the app's own, so changing records can be tried
-- before the app takes over from Airtable.
--
-- * It never reaches Airtable, and the nightly copy leaves it alone: it
--   has no Airtable id.
-- * One per table. Only admins make, renew or remove one, and only admins
--   see it until someone is given access.
-- * Sensitive columns stay sensitive in the copy.
-- Safe to run again.

alter table private.grid_tables add column if not exists practice_of bigint
  references private.grid_tables (id) on delete cascade;
create unique index if not exists grid_tables_practice_idx
  on private.grid_tables (practice_of) where practice_of is not null;

-- Copies [p_table] into a practice table and returns its id. One already
-- there is started again, keeping its id and who has access.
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
      values (v_id, f.name, f.type, f.options, f.position, f.sensitive)
      returning id into v_field;
    v_ids := v_ids || jsonb_build_object(f.id::text, v_field::text);
  end loop;
  insert into private.grid_rows (table_id, rec, cells, position, version, created_at)
    select v_id, r.rec,
           coalesce((select jsonb_object_agg(v_ids->>c.k, c.v)
                       from jsonb_each(r.cells) c(k, v) where v_ids ? c.k), '{}'),
           r.position, v_version, r.created_at
      from private.grid_rows r
     where r.table_id = p_table and r.deleted_at is null;
  return v_id;
end $$;

-- Removes a practice copy, and everything tried in it. Never a real table.
create or replace function public.grid_practice_remove(p_token text, p_table bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  delete from private.grid_tables where id = p_table and practice_of is not null;
  if not found then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
end $$;

-- As before, and which table a practice copy is of.
create or replace function public.grid_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id, 'name', t.name, 'group', t.grp, 'icon', t.icon,
        'source', t.source, 'level', l.level, 'archived', t.archived_at is not null,
        'practice_of', t.practice_of,
        'records', (select count(*) from private.grid_rows r
                     where r.table_id = t.id and r.deleted_at is null))
      order by t.position, lower(t.name), t.id)
    from private.grid_tables t
    cross join lateral (select private.grid_level(me, t.id) as level) l
    where l.level > 0 and (t.archived_at is null or l.level = 3)), '[]'::jsonb);
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('grid_practice_make', 'grid_practice_remove', 'grid_list')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;
