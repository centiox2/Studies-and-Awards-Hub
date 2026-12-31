-- A record made here is added to Airtable once, also when the run that
-- added it is stopped half way.
--
-- A run is one transaction. Stopped (it took too long, the server restarted),
-- it forgets what it had added, and the next one would add it again. So each
-- addition is counted in a sequence, which isn't taken back with the rest.
-- When it's ahead of what was written down (grid_mirror_seen), the new
-- records wait until the compare has looked which ones are there.
-- * A run stops by itself after 40 seconds, and doesn't compare after adding.
-- * The compare knows a record by its name when it was changed here since,
--   and doesn't send one again while Airtable has one that could be it.
-- Safe to run again. No table has been moved yet: nothing changes for now.

create sequence if not exists private.grid_mirror_posts;
create table if not exists private.grid_mirror_seen (
  id boolean primary key default true check (id),
  -- The last addition whose outcome is written down.
  post bigint not null default 0
);
insert into private.grid_mirror_seen (id) values (true) on conflict do nothing;
alter table private.grid_mirror_seen enable row level security;
revoke all on private.grid_mirror_seen from public, anon, authenticated;
revoke all on sequence private.grid_mirror_posts from public, anon, authenticated;

-- (As in 20270201100000_grid_move.sql, with the count and the time.)
create or replace function private.grid_mirror_send(p_table bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare
  x record;
  f private.grid_fields;
  v jsonb;
  v_path text;
  v_resp jsonb;
  v_status text;
  v_fields jsonb;
  v_keys text[];
  v_cells jsonb;
  v_start timestamptz;
  v_post bigint;
  v_stop text;
begin
  select a.base_id || '/' || t.airtable_id into v_path
    from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
  for x in
    select * from private.grid_mirror_waiting(p_table) w
     where not w.unsure
       -- Refused: again once it's changed, or the next day.
       and (w.tried_at is null or w.updated_at > w.tried_at
            or w.tried_at < now() - interval '1 day')
       -- A new record is mostly filled in right after it's made.
       and (w.air_rec is not null or w.created_at < now() - interval '2 minutes')
     -- New ones first: others may link to them.
     order by w.air_rec is not null, w.updated_at limit 25
  loop
    -- Well within the time a run has: the rest goes the next minute.
    exit when clock_timestamp() > now() + interval '40 seconds';
    v_start := clock_timestamp();
    v_fields := '{}';
    v_keys := '{}';
    for f in select * from private.grid_fields where id::text = any (x.keys)
              order by position, id loop
      v := private.grid_mirror_value(f, x.cells->f.id::text);
      continue when v is null;
      v_keys := v_keys || f.id::text;
      if x.air_rec is not null or x.cells ? f.id::text then
        v_fields := v_fields || jsonb_build_object(f.airtable_id, v);
      end if;
    end loop;
    continue when x.air_rec is not null and v_fields = '{}';
    -- What Airtable has when this goes well.
    select coalesce(jsonb_object_agg(k, c), '{}') into v_cells
      from jsonb_each(x.cells) e(k, c) where k = any (v_keys);
    v_stop := null;
    if x.air_rec is null then v_post := nextval('private.grid_mirror_posts'); end if;
    begin
      v_resp := private.grid_call(case when x.air_rec is null then 'POST' else 'PATCH' end,
        v_path || coalesce('/' || x.air_rec, ''),
        -- (typecast: an option that's new here is made there too.)
        jsonb_build_object('fields', v_fields, 'typecast', true, 'returnFieldsByFieldId', true));
      v_status := v_resp->>'status';
    exception when others then
      if sqlerrm <> 'airtable_unsure' then v_stop := left(sqlerrm, 200); end if;
      v_status := 'none';
    end;
    -- How that one went is written down below, with this.
    if x.air_rec is null then update private.grid_mirror_seen set post = v_post; end if;
    if v_stop is not null then return v_stop; end if;
    if v_status = '200' then
      insert into private.grid_mirror as m (table_id, rec, air_rec, cells)
        values (p_table, x.rec, v_resp#>>'{body,id}', v_cells)
        on conflict (table_id, rec) do update
          set air_rec = coalesce(m.air_rec, excluded.air_rec),
              cells = (m.cells - v_keys) || excluded.cells, tried_at = null, error = null;
    elsif v_status in ('403', '404', '422') then
      insert into private.grid_mirror as m (table_id, rec, tried_at, error)
        values (p_table, x.rec, v_start,
                case v_status when '422' then 'airtable_bad_value' else 'airtable_gone' end)
        on conflict (table_id, rec) do update
          set tried_at = excluded.tried_at, error = excluded.error;
    elsif x.air_rec is null and v_status not in ('401', '429') then
      -- Made there or not? The compare finds out; never twice.
      insert into private.grid_mirror as m (table_id, rec, cells, tried_at, unsure)
        values (p_table, x.rec, v_cells, v_start, true)
        on conflict (table_id, rec) do update
          set cells = excluded.cells, tried_at = excluded.tried_at, unsure = true;
      update private.grid_moves set check_at = null where table_id = p_table;
      return 'airtable_unreachable';
    else
      return case v_status when '401' then 'airtable_write_denied'
        when '429' then 'airtable_limit' else 'airtable_unreachable' end;
    end if;
    perform pg_sleep(0.25); -- Airtable takes 5 a second.
  end loop;
  return null;
end $$;

-- A run was stopped after it had added something: every new record may be in
-- Airtable already, so they wait for the compare. (Called by the one run at
-- a time that there is.)
create or replace function private.grid_mirror_lost()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_post bigint := (select case when is_called then last_value else 0 end from private.grid_mirror_posts);
begin
  if v_post <= (select post from private.grid_mirror_seen) then return false; end if;
  insert into private.grid_mirror as m (table_id, rec, cells, tried_at, unsure)
    select g.table_id, w.rec, coalesce((
             select jsonb_object_agg(f.id::text, w.cells->f.id::text)
               from private.grid_fields f
              where f.id::text = any (w.keys) and w.cells ? f.id::text
                and private.grid_mirror_value(f, w.cells->f.id::text) is not null), '{}'),
           -- It can't be there since longer than it's here.
           w.created_at, true
      from private.grid_moves g
      join private.grid_tables t on t.id = g.table_id and t.source = 'app'
      cross join lateral private.grid_mirror_waiting(g.table_id) w
     where w.air_rec is null and not w.unsure and w.created_at < now() - interval '2 minutes'
    on conflict (table_id, rec) do update
      set cells = excluded.cells, tried_at = excluded.tried_at, unsure = true;
  update private.grid_moves g set check_at = null
   where exists (select 1 from private.grid_mirror m where m.table_id = g.table_id and m.unsure);
  update private.grid_mirror_seen set post = v_post;
  return true;
end $$;

create or replace function private.grid_mirror_check(p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_start timestamptz := clock_timestamp();
  v_version bigint := (select version from private.grid_versions where table_id = p_table);
  v_path text;
  v_offset text;
  v_resp jsonb;
  v_calls int := 0;
  v_error text;
  v_n int;
  v_sample jsonb;
  m private.grid_mirror;
  v_found text;
  v_near text[];
  v_held boolean;
  v_took boolean := false;
begin
  update private.grid_moves set check_at = v_start where table_id = p_table;
  begin
    select a.base_id || '/' || t.airtable_id into v_path
      from private.airtable_config a, private.grid_tables t where a.id = 1 and t.id = p_table;
    delete from private.grid_staged where table_id = p_table;
    loop
      v_calls := v_calls + 1;
      v_resp := private.grid_call('GET', v_path || '?pageSize=100&returnFieldsByFieldId=true'
        || coalesce('&offset=' || extensions.urlencode(v_offset), ''));
      perform private.grid_call_check(v_resp);
      insert into private.grid_staged (table_id, rec, raw, position, created_at)
        select p_table, x->>'id', coalesce(x->'fields', '{}'), v_calls * 100 + n::int,
               (x->>'createdTime')::timestamptz
          from jsonb_array_elements(v_resp#>'{body,records}') with ordinality y(x, n)
        on conflict (table_id, rec) do update set raw = excluded.raw;
      v_offset := v_resp#>>'{body,offset}';
      exit when v_offset is null;
      if v_calls >= 100 then
        raise exception 'airtable_too_many_pages' using errcode = 'P0001';
      end if;
      perform pg_sleep(0.25);
    end loop;

    -- Added without an answer: there after all, or to be sent again.
    for m in select * from private.grid_mirror
              where table_id = p_table and unsure and tried_at <= v_start loop
      select g.rec into v_found from private.grid_staged g
       where g.table_id = p_table and g.created_at > m.tried_at - interval '1 minute'
         -- (One with nothing in it is only like another empty one.)
         and (m.cells <> '{}' or g.raw = '{}')
         and not exists (select 1 from private.grid_mirror o
                          where o.table_id = p_table and o.air_rec = g.rec)
         and not exists (select 1 from private.grid_fields f
                          where f.table_id = p_table and m.cells ? f.id::text
                            and private.grid_mirror_same(f, g.raw->f.airtable_id,
                                                         m.cells->f.id::text) is not true)
       order by g.created_at limit 1;
      if v_found is null then
        -- Changed here since it was sent? Then by its name.
        select coalesce(array_agg(g.rec order by g.created_at)
                          filter (where private.grid_mirror_same(n.f, g.raw->(n.f).airtable_id,
                                                                 m.cells->(n.f).id::text)
                                    and m.cells ? (n.f).id::text), '{}'), count(*) > 0
          into v_near, v_held
          from private.grid_staged g
          left join lateral (select f from private.grid_fields f
                              where f.table_id = p_table and f.deleted_at is null
                                and f.airtable_id is not null
                              order by f.position, f.id limit 1) n on true
         where g.table_id = p_table and g.created_at > m.tried_at - interval '1 minute'
           and not exists (select 1 from private.grid_mirror o
                            where o.table_id = p_table and o.air_rec = g.rec);
        if cardinality(v_near) = 1 then
          v_found := v_near[1];
        elsif v_held then
          -- It could be one of those only Airtable has: not sent again
          -- while one is there (it shows as a difference).
          continue;
        end if;
      end if;
      -- It's that one: what differs there is sent again. None: all of it.
      update private.grid_mirror
         set air_rec = v_found, unsure = false, tried_at = null, cells = (
           select coalesce(jsonb_object_agg(f.id::text, case
                    when private.grid_mirror_same(f, g.raw->f.airtable_id, m.cells->f.id::text)
                      then m.cells->f.id::text else 'null'::jsonb end)
                    filter (where m.cells ? f.id::text or private.grid_mirror_same(
                      f, g.raw->f.airtable_id, m.cells->f.id::text) is not true), '{}')
             from private.grid_fields f
             join private.grid_staged g on g.table_id = p_table and g.rec = v_found
            where f.table_id = p_table and f.deleted_at is null and f.airtable_id is not null
              and f.type not in ('files', 'people'))
       where table_id = p_table and rec = m.rec;
      v_took := v_took or v_found is not null;
    end loop;

    with waiting as materialized (
      select w.rec from private.grid_mirror_waiting(p_table) w
    ), known as materialized (
      select k.rec, k.air_rec, r.cells, g.raw, g.rec is null as gone
        from private.grid_mirror k
        join private.grid_rows r on r.table_id = p_table and r.rec = k.rec and r.deleted_at is null
        left join private.grid_staged g on g.table_id = p_table and g.rec = k.air_rec
       where k.table_id = p_table and k.air_rec is not null
         -- Changed while Airtable was read, or on its way there.
         and r.updated_at < v_start
         and not exists (select 1 from waiting w where w.rec = k.rec)
    ), wrong as (
      select k.rec, f.name as col, f.position as pos from known k
        join private.grid_fields f on f.table_id = p_table and f.deleted_at is null
         and f.airtable_id is not null and f.type not in ('files', 'people')
       where not k.gone
         and private.grid_mirror_same(f, k.raw->f.airtable_id, k.cells->f.id::text) is not true
      union all
      select k.rec, 'not in Airtable any more', 0 from known k where k.gone
      union all
      select g.rec, 'only in Airtable', 0 from private.grid_staged g
       where g.table_id = p_table and not exists (
         select 1 from private.grid_mirror k where k.table_id = p_table and k.air_rec = g.rec)
    )
    select count(*), coalesce((select jsonb_agg(jsonb_build_object('rec', y.rec, 'column', y.col))
                                 from (select * from wrong order by rec, pos limit 20) y), '[]')
      into v_n, v_sample from wrong;
    update private.grid_moves
       set checked_at = v_start, checked_version = v_version, check_error = null,
           differences = v_n, sample = v_sample,
           -- One that was held may have a free way now: looked at again.
           check_at = case when v_took and exists (
             select 1 from private.grid_mirror u where u.table_id = p_table and u.unsure)
             then null else check_at end
     where table_id = p_table;
    delete from private.grid_staged where table_id = p_table;
  exception when others then
    v_error := left(sqlerrm, 200);
    update private.grid_moves set check_at = v_start, check_error = v_error
     where table_id = p_table;
  end;
  return jsonb_build_object('differences', v_n, 'error', v_error);
end $$;

create or replace function private.grid_mirror_next()
returns int language plpgsql security definer set search_path = '' as $$
declare
  t record;
  v_version bigint;
  v_error text;
  v_n int := 0;
  v_local timestamp := now() at time zone 'Africa/Nairobi';
  v_table bigint;
  v_post bigint;
begin
  if not exists (select 1 from private.grid_moves where until > now())
     or private.airtable_calls_this_month() >=
        coalesce((private.airtable_budget()->>'stop_changes')::int, 85000)
     or not pg_try_advisory_xact_lock(hashtext('grid_mirror')) then
    return 0;
  end if;
  perform private.grid_mirror_lost();
  v_post := (select post from private.grid_mirror_seen);
  for t in select m.table_id, m.sent_version from private.grid_moves m
             join private.grid_tables g on g.id = m.table_id and g.source = 'app'
            where m.until > now()
              and (m.error is null or m.tried_at < now() - interval '5 minutes')
            order by m.table_id loop
    v_version := (select version from private.grid_versions where table_id = t.table_id);
    continue when v_version is not distinct from t.sent_version;
    v_error := private.grid_mirror_send(t.table_id);
    v_n := v_n + 1;
    update private.grid_moves
       set tried_at = now(), error = v_error,
           sent_version = case when v_error is null and not exists (
             select 1 from private.grid_mirror_waiting(t.table_id)) then v_version end
     where table_id = t.table_id;
  end loop;
  select m.table_id into v_table from private.grid_moves m
    join private.grid_tables g on g.id = m.table_id and g.source = 'app'
   where m.until > now()
     and (m.check_at is null
          or extract(hour from v_local) between 3 and 5
             and m.check_at < (date_trunc('day', v_local) + interval '3 hours')
                              at time zone 'Africa/Nairobi')
   order by m.check_at nulls first, m.table_id limit 1;
  -- One table is read at a time, copies too. Never in a run that added
  -- something or took long: reading may take all the time there is.
  if v_table is not null and v_post = (select post from private.grid_mirror_seen)
     and clock_timestamp() < now() + interval '15 seconds' and pg_try_advisory_xact_lock(hashtext('grid_import')) then
    perform private.grid_mirror_check(v_table);
  end if;
  return v_n;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_mirror_send', 'grid_mirror_check',
                    'grid_mirror_next', 'grid_mirror_lost')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
