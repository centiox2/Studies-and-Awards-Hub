-- The records of a copied table in the order people see them in Airtable
-- (docs/tables.md). Without a view, Airtable gives them in no particular
-- order; so the order is read from the table's first grid view.
--
-- * grid_tables.airtable_view: that view, kept with the columns.
-- * private.grid_view_order: its records, in order. Only their order is
--   used: a view can leave records out (a filter), so which records there
--   are still comes from the table itself. Those left out come after.
-- * When it can't be read, the records stay in the order they have.
-- Safe to run again.

alter table private.grid_tables add column if not exists airtable_view text;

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
  v_added := private.grid_apply_schema(r#>'{body,tables}', p_add);
  update private.grid_tables g set airtable_view = x.view
    from (select t->>'id' as id,
                 (select v->>'id' from jsonb_array_elements(t->'views') with ordinality y(v, n)
                   where v->>'type' = 'grid' order by n limit 1) as view
            from jsonb_array_elements(r#>'{body,tables}') t) x
   where g.airtable_id = x.id and g.source = 'airtable'
     and g.airtable_view is distinct from x.view;
  return v_added;
end $$;

-- The record ids of a view, in its order; null when it can't be read.
-- [p_path]: the table's address with the view and one column, no page.
create or replace function private.grid_view_order(p_path text)
returns text[] language plpgsql security definer set search_path = '' as $$
declare
  v_resp jsonb;
  v_offset text;
  v_out text[] := '{}';
begin
  for i in 1..100 loop
    v_resp := private.airtable_get(p_path
      || coalesce('&offset=' || extensions.urlencode(v_offset), ''));
    if v_resp->>'status' is distinct from '200' then return null; end if;
    v_out := v_out || array(
      select x->>'id' from jsonb_array_elements(v_resp#>'{body,records}')
        with ordinality y(x, n) order by n);
    v_offset := v_resp#>>'{body,offset}';
    if v_offset is null then return v_out; end if;
    perform pg_sleep(0.25); -- Airtable takes 5 a second.
  end loop;
  return null;
exception when others then
  return null;
end $$;

-- As in 20270108100000_grid_import.sql, with the order put right before
-- the records are put in place.
create or replace function private.grid_import(p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t private.grid_tables;
  v_base text;
  v_offset text;
  v_resp jsonb;
  v_calls int := 0;
  v_pos int := 0;
  v_order text[];
  v_out jsonb;
  v_error text;
begin
  select * into t from private.grid_tables where id = p_table;
  select base_id into v_base from private.airtable_config where id = 1;
  begin
    if t.source is distinct from 'airtable' or t.airtable_id is null then
      raise exception 'table_not_airtable' using errcode = 'P0001';
    end if;
    delete from private.grid_staged where table_id = p_table;
    loop
      v_calls := v_calls + 1;
      v_resp := private.airtable_get(v_base || '/' || t.airtable_id
        || '?pageSize=100&returnFieldsByFieldId=true'
        || coalesce('&offset=' || extensions.urlencode(v_offset), ''));
      if v_resp->>'status' <> '200' then
        raise exception '%', case v_resp->>'status'
          when '401' then 'airtable_token_rejected' when '403' then 'airtable_token_rejected'
          when '404' then 'airtable_not_found' when '429' then 'airtable_limit'
          else 'airtable_error_' || coalesce(v_resp->>'status', 'none') end
          using errcode = 'P0001';
      end if;
      insert into private.grid_staged (table_id, rec, raw, position, created_at)
        select p_table, x->>'id', coalesce(x->'fields', '{}'), v_pos + n::int,
               (x->>'createdTime')::timestamptz
          from jsonb_array_elements(v_resp#>'{body,records}') with ordinality y(x, n)
        -- A record can move between pages while they're read.
        on conflict (table_id, rec) do update set raw = excluded.raw;
      v_pos := v_pos + 100;
      v_offset := v_resp#>>'{body,offset}';
      exit when v_offset is null;
      if v_calls >= 100 then
        raise exception 'airtable_too_many_pages' using errcode = 'P0001';
      end if;
      perform pg_sleep(0.25); -- Airtable takes 5 a second.
    end loop;
    if t.airtable_view is not null then
      -- One column is enough: only the ids are used.
      v_order := private.grid_view_order(v_base || '/' || t.airtable_id
        || '?pageSize=100&view=' || t.airtable_view || coalesce('&fields%5B%5D=' || (
             select airtable_id from private.grid_fields
              where table_id = p_table and deleted_at is null and airtable_id is not null
              order by position, id limit 1), ''));
      if v_order is not null then
        update private.grid_staged g set position = x.n
          from (select s.rec, row_number() over (order by o.n nulls last, s.position) as n
                  from private.grid_staged s
                  left join (select rec, min(n) as n from unnest(v_order)
                               with ordinality u(rec, n) group by rec) o on o.rec = s.rec
                 where s.table_id = p_table) x
         where g.table_id = p_table and g.rec = x.rec;
      else
        -- As they are, new ones at the end.
        update private.grid_staged g set position = x.n
          from (select s.rec, coalesce(r.position, m.top + s.position) as n
                  from private.grid_staged s
                  left join private.grid_rows r on r.table_id = p_table and r.rec = s.rec
                  cross join (select coalesce(max(position), 0) as top
                                from private.grid_rows where table_id = p_table) m
                 where s.table_id = p_table) x
         where g.table_id = p_table and g.rec = x.rec;
      end if;
    end if;
    v_out := private.grid_apply_staged(p_table);
  exception when others then
    v_error := left(sqlerrm, 200);
    -- The calls were made, though all else was taken back.
    insert into private.airtable_usage as u (month, calls)
      values (date_trunc('month', now() at time zone 'Africa/Nairobi')::date, v_calls)
      on conflict (month) do update set calls = u.calls + excluded.calls;
  end;
  insert into private.grid_imports as i (table_id, last_at, last_ok_at, tries, error)
    values (p_table, now(), case when v_error is null then now() end, 1, v_error)
    on conflict (table_id) do update
      set wanted_at = null, last_at = now(),
          last_ok_at = case when v_error is null then now() else i.last_ok_at end,
          tries = case when v_error is null then 0 else i.tries + 1 end,
          error = v_error;
  return coalesce(v_out, jsonb_build_object('error', v_error));
end $$;

revoke all on function private.grid_import_schema(text[]) from public, anon, authenticated;
revoke all on function private.grid_view_order(text) from public, anon, authenticated;
revoke all on function private.grid_import(bigint) from public, anon, authenticated;
