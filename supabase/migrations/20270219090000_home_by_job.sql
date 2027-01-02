-- Home by job (4.0, docs/client-file.md, part D): how far the clients one
-- looks after are, and what waits in the tables for one's department.
--
-- * Clients by step are counted from what private.clients already keeps, so
--   Home asks one small question. Mine, my department's or everybody's: only
--   what the person may see in the Student tracker anyway.
-- * What waits is a list (private.home_jobs): which department, which table,
--   and which cells say so. Columns and choices are kept by their number, so
--   a renamed one goes on working. A table the person can't open, or a column
--   they may not see, isn't counted.
-- * An offer letter that is late is said by the server, so also with the app
--   closed.
-- * Only reads; nothing is written to a table or to Airtable.
-- Safe to run again.

create table if not exists private.home_jobs (
  key text primary key,
  title text not null,
  position int not null default 0,
  departments bigint[] not null default '{}'
);

-- needs: [{f: column, is: [choices]} | {f, isnt: [choices]} | {f, empty: true}
--   | {f, from: days, to: days}], all of them true.
create table if not exists private.home_job_tables (
  key text not null references private.home_jobs (key) on delete cascade,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  needs jsonb not null check (jsonb_typeof(needs) = 'array' and jsonb_array_length(needs) > 0),
  primary key (key, table_id)
);
alter table private.home_jobs enable row level security;
alter table private.home_job_tables enable row level security;
revoke all on private.home_jobs, private.home_job_tables from public, anon, authenticated;

insert into private.home_jobs (key, title, position, departments)
select v.key, v.title, v.pos, coalesce((select array_agg(d.id) from public.departments d
         where lower(btrim(d.name)) = any (v.deps)), '{}')
  from (values
    ('welcome', 'New clients to welcome', 1, array['client relations']),
    ('referrals', 'Referrals to follow up', 2, array['client relations']),
    ('checks', 'Checks waiting', 3, array['compliance department']),
    ('issues', 'Papers with an issue', 4, array['compliance department']),
    ('audits', 'Visa audits to do', 5, array['compliance department']),
    ('maturing', 'Statements maturing in 30 days', 6, array['sacco & welfare']),
    ('returns', 'Matured, funds not returned', 7, array['sacco & welfare']),
    ('refunds', 'Refunds in progress', 8, array['admin & finance', 'sacco & welfare'])
  ) v(key, title, pos, deps)
on conflict (key) do update set departments = excluded.departments
  where home_jobs.departments = '{}';

-- A table is only added when every column, and a choice of each, is there.
insert into private.home_job_tables (key, table_id, needs)
select v.key, t.id, n.needs
  from (values
    ('welcome', 'student onboarding tracker',
      '[["welcome message sent","empty",[]],["status","is",["new"]]]'::jsonb),
    ('referrals', 'student referrals tracker 2026', '[["profile","is",["new","fresh"]]]'),
    ('checks', 'compliance and verification tracker', '[["verification status","is",["pending","in progress"]]]'),
    ('issues', 'compliance and verification tracker', '[["verification status","is",["issue arising"]]]'),
    ('issues', 'documentation tracker', '[["progress","is",["issue arising"]]]'),
    ('audits', 'visa allocation tracker', '[["visa status","is",["visa audit 1","visa audit 2","final audit"]]]'),
    ('maturing', 'combined bank statement tracker',
      '[["date of maturity","days",[0,30]],["status","isnt",["funds returned","refund in progress"]]]'),
    ('maturing', 'masomo welfare bank statement per day tracker',
      '[["date of maturity","days",[0,30]],["status of funding","isnt",["funds returned","money refunded"]]]'),
    ('returns', 'combined bank statement tracker',
      '[["date of maturity","days",[-365,-1]],["status","isnt",["funds returned","refund in progress"]]]'),
    ('returns', 'masomo welfare bank statement per day tracker',
      '[["date of maturity","days",[-365,-1]],["status of funding","isnt",["funds returned","money refunded"]]]'),
    ('refunds', 'student onboarding tracker', '[["status","is",["to be refunded"]]]'),
    ('refunds', 'masomo welfare tracker 2026',
      '[["status - a/c building","is",["refund in progress","request for refund made"]]]'),
    ('refunds', 'masomo welfare 2026 a/c building clients',
      '[["status","is",["refund in progress","to be refunded","request for refund made"]]]'),
    ('refunds', 'combined bank statement tracker', '[["status","is",["refund in progress"]]]'),
    ('refunds', 'bank statement tracker', '[["priority","is",["to be refunded","refund in process"]]]')
  ) v(key, tbl, rules)
  join private.grid_tables t on lower(btrim(t.name)) = v.tbl and t.practice_of is null and t.archived_at is null
  cross join lateral (
    select count(*) as found, jsonb_agg(jsonb_build_object('f', f.id) || case r->>1
             when 'empty' then '{"empty": true}'::jsonb
             when 'days' then jsonb_build_object('from', r->2->0, 'to', r->2->1)
             else jsonb_build_object(r->>1, c.ids) end) as needs
      from jsonb_array_elements(v.rules) r
      join private.grid_fields f on f.table_id = t.id and f.deleted_at is null and lower(btrim(f.name)) = r->>0
      left join lateral (select jsonb_agg(o->'id') as ids from jsonb_array_elements(f.options->'choices') o
                          where r->2 ? lower(btrim(o->>'name'))) c on true
     where r->>1 in ('empty', 'days') or c.ids is not null) n
 where n.found = jsonb_array_length(v.rules)
on conflict (key, table_id) do nothing;

-- Whether a record's cells are what a job looks for.
create or replace function private.home_job_fits(p_cells jsonb, p_needs jsonb, p_today date)
returns boolean language sql stable set search_path = '' as $$
  select coalesce(bool_and(case
      when n ? 'empty' then coalesce(v, 'false') in ('false', 'null', '""')
      when n ? 'is' then coalesce(n->'is' @> v, false)
      when n ? 'isnt' then not coalesce(n->'isnt' @> v, false)
      when n ? 'from' then coalesce(private.client_day(v #>> '{}')
        between p_today + (n->>'from')::int and p_today + (n->>'to')::int, false)
      else false end), false)
    from (select n, p_cells -> (n->>'f') as v from jsonb_array_elements(p_needs) n) x $$;

-- The jobs of [p_user], with the tables of each that they may count in.
create or replace function private.home_jobs_of(p_user bigint)
returns table (key text, title text, pos int, table_id bigint, needs jsonb)
language sql stable security definer set search_path = '' as $$
  select j.key, j.title, j.position, x.table_id, x.needs
    from private.app_users u
    join private.home_jobs j on u.role = 'admin' or u.department_id = any (j.departments)
    join private.home_job_tables x on x.key = j.key
    join private.grid_tables t on t.id = x.table_id and t.archived_at is null
    cross join lateral (select private.grid_level(p_user, x.table_id) as level) l
   where u.id = p_user and u.active and l.level > 0
     and not exists (select 1 from jsonb_array_elements(x.needs) n
           left join private.grid_fields f on f.id = (n->>'f')::bigint and f.deleted_at is null
          where f.id is null or (f.sensitive and l.level < 3)) $$;

create or replace function public.home_work(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
-- (Asked for first: with nothing to read, it wouldn't be asked at all.)
declare me bigint := private.token_user(p_token);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('key', x.key, 'title', x.title, 'n', x.n) order by x.pos), '[]')
    from (select j.key, j.title, j.pos, count(g.id) as n
            from private.home_jobs_of(me) j
            left join private.grid_rows g on g.table_id = j.table_id and g.deleted_at is null
                 and private.home_job_fits(g.cells, j.needs, (now() at time zone 'Africa/Nairobi')::date)
           group by 1, 2, 3) x);
end $$;

-- The records behind one of them, the first 100.
create or replace function public.home_work_list(p_token text, p_key text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
-- (Asked for first: with nothing to read, it wouldn't be asked at all.)
declare me bigint := private.token_user(p_token);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('t', x.table_id, 'table', x.name, 'rec', x.rec,
           'name', (private.client_says(x.table_id, x.cells)).name, 'cells', coalesce(c.cells, '[]'))
           order by x.tp, x.table_id, x.gp), '[]')
    from (select j.table_id, j.needs, t.name, t.position as tp, g.rec, g.cells, g.position as gp
            from private.home_jobs_of(me) j
            join private.grid_tables t on t.id = j.table_id
            join private.grid_rows g on g.table_id = j.table_id and g.deleted_at is null
           where j.key = p_key
             and private.home_job_fits(g.cells, j.needs, (now() at time zone 'Africa/Nairobi')::date)
           order by t.position, t.id, g.position limit 100) x
    left join lateral (
      select jsonb_agg(jsonb_build_array(f.name, f.type, left(private.client_cell(f, x.cells), 120)) order by f.position) as cells
        from private.grid_fields f
       where f.table_id = x.table_id and f.id in (select (n->>'f')::bigint from jsonb_array_elements(x.needs) n)
         and private.client_cell(f, x.cells) <> '') c on true);
end $$;

-- ---- Clients by step -------------------------------------------------------------------------

-- Whose clients [p_user] may count: their own; a head's department; everybody's.
create or replace function private.home_scopes(p_user bigint)
returns text[] language sql stable security definer set search_path = '' as $$
  select array_remove(array['mine',
      case when u.report_access = 'head' and u.department_id is not null then 'team' end,
      case when private.user_sees_all_students(u.id) then 'all' end], null)
    from private.app_users u where u.id = p_user and u.active $$;

-- On their way, in that scope, and in a table the person may look into.
create or replace function private.home_clients_of(p_user bigint, p_scope text)
returns setof private.clients language sql stable security definer set search_path = '' as $$
  with seen as materialized (
    select t.id from private.grid_tables t
     where t.practice_of is null and t.archived_at is null
       and (private.grid_level(p_user, t.id) > 0
         or t.airtable_id = (select table_id from private.student_config where id = 1)))
  select c.* from private.clients c
   where p_scope = any (private.home_scopes(p_user))
     and (p_scope = 'all' or c.contact_id = p_user or (p_scope = 'team' and c.contact_id in (
           select m.id from private.app_users m
            where m.department_id = (select department_id from private.app_users where id = p_user))))
     and c.step <> '' and c.step <> 'departed' and c.beside = ''
     and exists (select 1 from private.client_records r join seen s on s.id = r.table_id
                  where r.client_id = c.id) $$;

-- {scope, scopes, steps: {applied: 12, …}, refused}. Without a scope: one's
-- own clients, or the widest one may see when one has none.
create or replace function public.home_clients(p_token text, p_scope text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_scopes text[] := private.home_scopes(me);
  v_scope text := p_scope;
begin
  if v_scope is null then
    v_scope := case when exists (select 1 from private.home_clients_of(me, 'mine')) then 'mine'
                    else v_scopes[cardinality(v_scopes)] end;
  elsif not v_scope = any (v_scopes) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return (select jsonb_build_object('scope', v_scope, 'scopes', to_jsonb(v_scopes),
      'steps', coalesce(jsonb_object_agg(x.step, x.n), '{}'), 'refused', coalesce(sum(x.refused), 0))
    from (select c.step, count(*) filter (where c.outcome <> 'refused') as n,
                 count(*) filter (where c.outcome = 'refused') as refused
            from private.home_clients_of(me, v_scope) c group by 1) x);
end $$;

-- Who is at [p_step] ('refused' too), the longest waiting first; each with
-- a record to open.
create or replace function public.home_clients_at(p_token text, p_scope text, p_step text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if not coalesce(p_scope, '') = any (private.home_scopes(me)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('name', x.name, 'on', x.step_on, 'country', x.country,
             'contact', case when x.contact_id is not null and x.contact_id <> me then private.person(x.contact_id) end,
             'student', r.student, 't', r.table_id, 'rec', r.rec) order by x.step_on nulls last, x.name)
      from (select c.* from private.home_clients_of(me, p_scope) c
             where case when p_step = 'refused' then c.outcome = 'refused'
                        else c.step = p_step and c.outcome <> 'refused' end
             order by c.step_on nulls last, c.name limit 200) x
      join lateral (
        select cr.table_id, cr.rec, coalesce(t.airtable_id = (select table_id from private.student_config where id = 1), false) as student
          from private.client_records cr join private.grid_tables t on t.id = cr.table_id and t.archived_at is null
         where cr.client_id = x.id and private.client_may(me, cr.table_id, cr.rec)
         order by 3 desc, t.position limit 1) r on true), '[]');
end $$;

-- ---- Offers that are late -----------------------------------------------------------------------

-- (Until now each device said this by itself, once a day, from what it had.)
insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('offer_wait', 'An offer letter is late', 'Your clients who applied over 7 days ago: once, and a list on Mondays', true, 'applications', 17)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- Each working morning: who looks after them hears of the clients whose
-- offer became late since the last working day; on Mondays, of all of them.
create or replace function private.offers_wait_run(p_today date default (now() at time zone 'Africa/Nairobi')::date)
returns int language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_sent int := 0;
begin
  for r in
    select c.contact_id as uid, count(*) as n, array_agg(c.name order by c.step_on, c.name) as names
      from private.clients c
     where c.contact_id is not null and c.step = 'applied' and c.beside = '' and c.step_on is not null
       and case when extract(isodow from p_today) = 1 then c.step_on < p_today - 7
                else c.step_on = p_today - 8 end
     group by 1
  loop
    perform private.notify_open(r.uid, 'offer_wait', null,
      case r.n when 1 then 'An offer letter is late' else r.n || ' offer letters are late' end,
      r.names[1] || case when r.n = 1 then '' when r.n = 2 then ' and ' || r.names[2]
        else ', ' || r.names[2] || ' and ' || (r.n - 2) || ' more' end
        || ' applied over 7 days ago.',
      'sahub://page/applications', 'offer_wait:' || r.uid || ':' || p_today);
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end $$;

revoke all on all functions in schema private from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array['public.home_work(text)', 'public.home_work_list(text, text)',
    'public.home_clients(text, text)', 'public.home_clients_at(text, text, text)']
  loop
    execute 'revoke all on function ' || f || ' from public';
    execute 'grant execute on function ' || f || ' to anon, authenticated';
  end loop;
  perform cron.schedule('offers-wait', '10 5 * * 1-6', 'select private.offers_wait_run()');
end $$;
