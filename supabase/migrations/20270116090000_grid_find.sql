-- Finding things in Tables (docs/tables.md):
--
-- * public.grid_search: every record holding the words looked for, from
--   every table the caller may see, a few per table with how many more
--   there are; or more of one table. Columns the caller may not see are
--   never searched, deleted records and archived tables neither.
-- * public.grid_about: what the app needs beside a table's records: where
--   it is in Airtable, and which columns say whose a record is, with the
--   values there that mean the caller ("My records"). Who a name is, is
--   worked out as for the Student tracker (private.student_contact_user).
-- Changes no data. Safe to run again.

-- ---- 1. Searching every table ----------------------------------------------

create or replace function public.grid_search(
  p_token text, p_query text, p_table bigint default null, p_limit int default 5)
returns jsonb language plpgsql security definer set search_path = ''
  set statement_timeout = '10s' as $$
declare
  me bigint := private.token_user(p_token);
  v_query text := lower(btrim(left(coalesce(p_query, ''), 100)));
  v_words text[];
  v_people jsonb;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if p_table is not null then
    perform private.grid_require(me, p_table, 1);
  end if;
  select coalesce(array_agg(distinct w), '{}') into v_words
    from regexp_split_to_table(v_query, '\s+') w where w <> '';
  if length(v_query) < 2 then
    return jsonb_build_object('tables', '[]'::jsonb);
  end if;
  p_limit := greatest(1, least(coalesce(p_limit, 5), 50));
  select coalesce(jsonb_object_agg(id::text, coalesce(full_name, username)), '{}')
    into v_people from private.app_users;

  return jsonb_build_object('tables', coalesce((
    with t as materialized (
      select g.id, g.name, g.position, g.practice_of is not null as practice, l.level
        from private.grid_tables g
        cross join lateral (select private.grid_level(me, g.id) as level) l
       where g.archived_at is null and l.level > 0
         and (p_table is null or g.id = p_table)
    ),
    -- Dates and ticks aren't searched ("May" is also a name), nor links:
    -- the record they lead to is found itself, by who may see it.
    f as materialized (
      select x.id, x.id::text as key, x.table_id, x.name, x.type,
             row_number() over (partition by x.table_id order by x.position, x.id) as nth,
             case when x.type in ('choice', 'choices') then coalesce((
               select jsonb_object_agg(c->>'id', c->>'name')
                 from jsonb_array_elements(coalesce(x.options->'choices', '[]')) c
                where c->>'id' is not null), '{}') end as names
        from private.grid_fields x
        join t on t.id = x.table_id
       where x.deleted_at is null and (t.level = 3 or not x.sensitive)
    ),
    cell as (
      select r.id, r.table_id, f.id as field, f.nth, f.type,
        case f.type
          when 'choice' then f.names->>(c.v #>> '{}')
          when 'choices' then case when jsonb_typeof(c.v) = 'array' then (
            select string_agg(f.names->>e, ', ')
              from jsonb_array_elements_text(c.v) e) end
          when 'people' then case when jsonb_typeof(c.v) = 'array' then (
            select string_agg(v_people->>e, ', ')
              from jsonb_array_elements_text(c.v) e) end
          when 'files' then case when jsonb_typeof(c.v) = 'array' then (
            select string_agg(e->>'name', ', ')
              from jsonb_array_elements(c.v) e) end
          else c.v #>> '{}' end as txt
        from private.grid_rows r
        cross join lateral jsonb_each(r.cells) c(k, v)
        join f on f.table_id = r.table_id and f.key = c.k
       where r.deleted_at is null
         and (f.type not in ('date', 'datetime', 'checkbox', 'links') )
    ),
    -- What else a cell is found by: a number with its commas, and a phone
    -- number without its spaces, as 07… and as +2547…
    said as (
      select id, table_id, field, nth, txt, lower(txt
        || case
          when type in ('number', 'money') and txt ~ '^-?\d{4,15}(\.\d+)?$'
            then ' ' || to_char(trunc(txt::numeric), 'FM999,999,999,999,999')
          when length(txt) between 7 and 24 and txt ~ '^[+0-9 ()./-]+$' then ' ' || (
            select d || case
                when d ~ '^254\d{9}$' then ' 0' || substr(d, 4) || ' +' || d
                when d ~ '^0\d{9}$' then ' +254' || substr(d, 2)
                else '' end
              from (select regexp_replace(txt, '\D', '', 'g') as d) p)
          else '' end) as low
        from cell where txt <> ''
    ),
    hay as materialized (
      select id, table_id, array_agg(field order by nth) as fields,
             array_agg(txt order by nth) as txts, array_agg(low order by nth) as lows,
             max(low) filter (where nth = 1) as name
        from said group by id, table_id
    ),
    hit as materialized (
      select h.*, case
          when h.name is null then 3
          when starts_with(h.name, v_query) then 0
          when not exists (select 1 from unnest(v_words) w where strpos(h.name, w) = 0) then 1
          else 2 end as rank
        from hay h
       where not exists (
         select 1 from unnest(v_words) w
          where strpos(array_to_string(h.lows, E'\n'), w) = 0)
    ),
    best as (
      select h.*, r.rec, count(*) over (partition by h.table_id) as total,
             min(h.rank) over (partition by h.table_id) as top,
             row_number() over (partition by h.table_id
                                order by h.rank, r.position, r.id) as n
        from hit h join private.grid_rows r on r.id = h.id
    ),
    shown as (
      select b.table_id, b.n, b.total, b.top, jsonb_build_object(
          'rec', b.rec,
          'name', left(coalesce((select x.txt from unnest(b.fields, b.txts) x(field, txt)
                                  join f on f.id = x.field and f.nth = 1), ''), 200),
          'hits', coalesce((
            select jsonb_agg(jsonb_build_object('field', y.field, 'name', y.name, 'text', y.txt)
                             order by y.nth)
              from (
                select f.id as field, f.name, f.nth,
                       -- A long note: the part round the first word found.
                       case when length(x.txt) <= 160 then x.txt
                         else case when p.at > 50 then '…' else '' end
                           || substr(x.txt, greatest(p.at - 50, 1), 160)
                           || case when greatest(p.at - 50, 1) + 160 <= length(x.txt)
                                then '…' else '' end end as txt
                  from unnest(b.fields, b.txts, b.lows) x(field, txt, low)
                  join f on f.id = x.field
                  cross join lateral (
                    select min(nullif(strpos(x.low, w), 0)) as at
                      from unnest(v_words) w) p
                 where p.at is not null
                 order by f.nth limit 4) y), '[]'::jsonb)) as j
        from best b where b.n <= p_limit
    )
    select jsonb_agg(z.j order by z.practice, z.top, z.position, z.id)
      from (select t.id, t.practice, t.position, min(s.top) as top,
                   jsonb_build_object('id', t.id, 'name', t.name,
                     'total', min(s.total), 'rows', jsonb_agg(s.j order by s.n)) as j
              from shown s join t on t.id = s.table_id
             group by t.id, t.name, t.position, t.practice) z), '[]'::jsonb));
end $$;

-- ---- 2. Whose a record is --------------------------------------------------

-- The account a name in a table means: as the Student tracker has it, or
-- else the one active account with exactly that full name (Airtable's own
-- people come over by their full name). "Visa (Tori)" is Tori.
create or replace function private.grid_person(p_name text)
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare
  n text;
  uid bigint;
  hits bigint[];
begin
  select c.name into n from private.student_contact_name(p_name) c;
  uid := private.student_contact_user(n);
  if uid is not null
     or exists (select 1 from private.student_contacts c
                 where lower(c.name) = lower(btrim(coalesce(n, '')))) then
    return uid;
  end if;
  n := lower(regexp_replace(btrim(coalesce(n, '')), '\s+', ' ', 'g'));
  if n = '' then return null; end if;
  select array_agg(u.id) into hits from private.app_users u
   where u.active and lower(regexp_replace(btrim(u.full_name), '\s+', ' ', 'g')) = n;
  return case when array_length(hits, 1) = 1 then hits[1] end;
end $$;

-- Whether [p_text] ("Jem", or "Jem, Tori" for two) names [p_user].
create or replace function private.grid_names_user(p_text text, p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from regexp_split_to_table(left(coalesce(p_text, ''), 300),
                                        '\s*[,;/&+\n]\s*|\s+and\s+') x
     -- (Longer isn't a name, and comparing it would fail.)
     where case when length(btrim(x)) between 1 and 100
                then private.grid_person(x) = p_user else false end);
$$;

-- Whether column [f] says whose a record is: people, or one called so.
create or replace function private.grid_says_whose(f private.grid_fields)
returns boolean language sql immutable security definer set search_path = '' as $$
  select f.type = 'people'
      or f.type in ('text', 'choice', 'choices') and btrim(f.name) ~* (
        '^(contact|assigned|staff( (member|name))?)$'
        || '|\m(poc|point of contact|contact person|assignee|assigned (to|person|staff|officer|counsell?or)'
        || '|counsell?or|handled by|handler|officer|(person )?responsible|in charge'
        || '|(case|record|task) (owner|manager))\M');
$$;

-- What cells of [f] hold when they mean [p_user]: account ids, choice ids,
-- or the words (in small letters).
create or replace function private.grid_mine_values(f private.grid_fields, p_user bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(case
    when f.type = 'people' then jsonb_build_array(p_user::text)
    when f.type in ('choice', 'choices') then (
      select jsonb_agg(c->>'id')
        from jsonb_array_elements(coalesce(f.options->'choices', '[]')) c
       where private.grid_names_user(c->>'name', p_user))
    else (
      select jsonb_agg(x.v) from (
        select distinct lower(btrim(r.cells->>f.id::text)) as v
          from private.grid_rows r
         where r.table_id = f.table_id and r.deleted_at is null
           and btrim(r.cells->>f.id::text) <> '' limit 3000) x
       where private.grid_names_user(x.v, p_user)) end, '[]'::jsonb);
$$;

create or replace function public.grid_about(p_token text, p_table bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
begin
  return jsonb_build_object(
    -- Base and table ids: not secret, and useless without signing in there.
    'airtable', (
      select a.base_id || '/' || t.airtable_id
        from private.grid_tables t, private.airtable_config a
       where a.id = 1 and t.id = p_table and t.source = 'airtable'),
    'mine', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name,
                         'values', private.grid_mine_values(f, me))
                       order by f.position, f.id)
        from private.grid_fields f
       where f.table_id = p_table and f.deleted_at is null
         and (v_level = 3 or not f.sensitive)
         and private.grid_says_whose(f)), '[]'::jsonb));
end $$;

-- ---- 3. Who may call what --------------------------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_person',
                    'grid_names_user', 'grid_says_whose', 'grid_mine_values')
               or n.nspname = 'public' and p.proname in ('grid_search', 'grid_about')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
