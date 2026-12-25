-- Table access for many tables at once (Settings › People › Tables), so an
-- admin doesn't open each table to let staff in:
--
-- * grid_access_all: who has each table, and everyone they can be given to.
-- * grid_access_give: gives several tables to the same people. Whoever else
--   has them keeps them, unless p_clear (then only those named have them).
--
-- Admins only, both. Safe to run again.

create or replace function public.grid_access_all(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.grid_require_admin(me);
  return jsonb_build_object(
    'tables', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name,
          'group', t.grp, 'source', t.source, 'level', 3,
          'rules', coalesce((
            select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('user', a.user_id,
                'role', a.role_id, 'department', a.department_id,
                'everyone', nullif(a.everyone, false), 'level', a.level)) order by a.id)
              from private.grid_access a where a.table_id = t.id), '[]'::jsonb))
          order by t.position, lower(t.name), t.id)
        from private.grid_tables t
       where t.archived_at is null and t.practice_of is null), '[]'::jsonb),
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
        from public.departments d where d.active), '[]'::jsonb));
end $$;

create or replace function public.grid_access_give(
  p_token text, p_tables bigint[], p_rules jsonb, p_clear boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_ids bigint[];
begin
  perform private.grid_require_admin(me);
  if jsonb_typeof(p_rules) is distinct from 'array' or jsonb_array_length(p_rules) > 500 then
    raise exception 'bad_access' using errcode = '22023';
  end if;
  -- One order for everyone, so two admins saving at once wait, not clash.
  select array_agg(distinct x order by x) into v_ids from unnest(p_tables) x;
  if coalesce(cardinality(v_ids), 0) not between 1 and 500
     or (select count(*) from private.grid_tables where id = any (v_ids)) <> cardinality(v_ids) then
    raise exception 'unknown_table' using errcode = '22023';
  end if;
  perform private.grid_bump(x) from unnest(v_ids) x;
  if p_clear then
    delete from private.grid_access where table_id = any (v_ids);
  end if;
  begin
    -- Named again: what they're given now is what they have.
    delete from private.grid_access a
     using jsonb_array_elements(p_rules) r
     where a.table_id = any (v_ids)
       and (a.user_id = (r->>'user')::bigint or a.role_id = (r->>'role')::bigint
            or a.department_id = (r->>'department')::bigint
            or a.everyone and coalesce((r->>'everyone')::boolean, false));
    insert into private.grid_access (table_id, user_id, role_id, department_id, everyone, level)
      select t.id, (r->>'user')::bigint, (r->>'role')::bigint,
             (r->>'department')::bigint, coalesce((r->>'everyone')::boolean, false),
             (r->>'level')::smallint
        from unnest(v_ids) t(id) cross join jsonb_array_elements(p_rules) r;
  exception when others then
    raise exception 'bad_access' using errcode = '22023';
  end;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public'
              and p.proname in ('grid_access_all', 'grid_access_give')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;
