-- Records of the Tables page linked to tasks, both ways (docs/tables.md).
--
-- * private.task_records: which record goes with which task. Anyone who sees
--   the task and may open the table can link one, or take it off again.
--   Changing the record itself goes by the table's own rules (grid_save).
-- * task_records: a task's records with their main fields, for its panel.
--   Records in tables that aren't open to the person are only counted.
-- * grid_record_tasks: the tasks a record is linked to that the person sees.
-- * report_save: a new task's "records" are linked to it as it's saved, as
--   its payments are, so a task made offline has them when it's sent.

create table if not exists private.task_records (
  report_id bigint not null references public.activity_reports (id) on delete cascade,
  table_id bigint not null,
  rec text not null,
  linked_by bigint references private.app_users (id) on delete set null,
  linked_at timestamptz not null default now(),
  primary key (report_id, table_id, rec),
  foreign key (table_id, rec) references private.grid_rows (table_id, rec) on delete cascade
);
create index if not exists task_records_rec_idx on private.task_records (table_id, rec);
create index if not exists task_records_linked_by_idx on private.task_records (linked_by);
alter table private.task_records enable row level security;
revoke all on private.task_records from public, anon, authenticated;

-- The columns of [p_table] a task shows for [p_level]: its name, then the
-- six that say most (a status, a deadline, other choices, dates, money…),
-- in the table's own order. Never notes, files or links.
create or replace function private.grid_main_fields(p_table bigint, p_level int)
returns jsonb language sql stable security definer set search_path = '' as $$
  with f as (
    select x.*, row_number() over (order by x.position, x.id) as nth
      from private.grid_fields x
     where x.table_id = p_table and x.deleted_at is null
       and (p_level = 3 or not x.sensitive)
  ), ranked as (
    select f.id, row_number() over (order by case
        when f.type = 'choice' and f.name ~* 'status|stage|progress' then 0
        when f.type in ('date', 'datetime')
             and f.name ~* 'due|deadline|intake|expir|follow|appointment' then 1
        when f.type in ('choice', 'people') then 2
        when f.type in ('date', 'datetime') then 3
        when f.type in ('choices', 'money', 'number') then 4
        when f.type = 'checkbox' then 5
        else 6 end, f.nth) as n
      from f
     where f.nth > 1 and f.type not in ('long_text', 'files', 'links')
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name,
           'type', f.type, 'options', f.options, 'sensitive', f.sensitive)
           order by f.nth), '[]'::jsonb)
    from f
   where f.nth = 1 or f.id in (select id from ranked where n <= 6);
$$;

create or replace function private.task_records_json(p_user bigint, p_report bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  with l as (
    select t.table_id, t.linked_at, g.name, g.source, r as rw,
           private.grid_told_level(p_user, t.table_id) as level
      from private.task_records t
      join private.grid_tables g on g.id = t.table_id and g.archived_at is null
      join private.grid_rows r on r.table_id = t.table_id and r.rec = t.rec
                              and r.deleted_at is null
     where t.report_id = p_report
  ), m as materialized (
    select x.table_id, private.grid_main_fields(x.table_id, x.level) as fields
      from (select distinct table_id, level from l where level > 0) x
  )
  select jsonb_build_object(
    'tables', coalesce((
      select jsonb_agg(jsonb_build_object('id', z.table_id, 'name', z.name,
               'source', z.source, 'level', z.level, 'fields', z.fields, 'rows', z.rows)
               order by z.first, z.table_id)
        from (select l.table_id, l.name, l.source, l.level, m.fields,
                     min(l.linked_at) as first,
                     jsonb_agg(jsonb_set(private.grid_row_json(l.rw, l.level), '{cells}',
                       coalesce((select jsonb_object_agg(c.k, c.v)
                                   from jsonb_each(private.grid_visible(l.table_id, (l.rw).cells, l.level)) c(k, v)
                                  where exists (select 1 from jsonb_array_elements(m.fields) f
                                                 where f->>'id' = c.k)), '{}'::jsonb))
                       order by l.linked_at, (l.rw).rec) as rows
                from l join m on m.table_id = l.table_id
               where l.level > 0
               group by l.table_id, l.name, l.source, l.level, m.fields) z), '[]'::jsonb),
    'other', (select count(*) from l where level = 0));
$$;

create or replace function public.task_records(p_token text, p_report bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.chat_task(p_token, p_report);
  return private.task_records_json(me, p_report);
end $$;

-- Links a record to a task, or takes it off ([p_on] false). Returns the
-- task's records.
create or replace function public.task_record_set(
  p_token text, p_report bigint, p_table bigint, p_rec text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.chat_task(p_token, p_report);
  perform private.grid_require(me, p_table, 1);
  if coalesce(p_on, true) then
    perform private.grid_require_rec(p_table, p_rec);
    -- One at a time for a task, so the limit holds.
    perform 1 from public.activity_reports where id = p_report for update;
    if (select count(*) from private.task_records
         where report_id = p_report and (table_id, rec) <> (p_table, p_rec)) >= 20 then
      raise exception 'too_many_records' using errcode = '22023';
    end if;
    insert into private.task_records (report_id, table_id, rec, linked_by)
      values (p_report, p_table, p_rec, me)
      on conflict do nothing;
  else
    delete from private.task_records
     where report_id = p_report and table_id = p_table and rec = p_rec;
  end if;
  return private.task_records_json(me, p_report);
end $$;

-- The tasks linked to a record that the person sees, open ones first.
create or replace function public.grid_record_tasks(p_token text, p_table bigint, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.grid_require(me, p_table, 1);
  -- Tasks aren't among this person's pages: nothing to open.
  begin
    perform private.require_page(p_token, 'dailyReports');
  exception when insufficient_privilege then
    return '[]'::jsonb;
  end;
  return coalesce((
    select jsonb_agg(z.j order by z.finished, z.id desc)
      from (select a.id, a.review is not distinct from 'approved' as finished,
                   jsonb_build_object('id', a.id, 'title', a.description,
                     'user', coalesce(u.full_name, ''), 'status', a.status,
                     'review', a.review, 'due', a.due_date) as j
              from private.task_records t
              join public.activity_reports a on a.id = t.report_id
              left join private.app_users u on u.id = a.user_id
             where t.table_id = p_table and t.rec = p_rec
               and private.can_see_task(me, a)
             order by finished, a.id desc limit 50) z), '[]'::jsonb);
end $$;

-- A new task's records, as it's saved: those the person may link.
create or replace function private.task_records_new(p_user bigint, p_report bigint, p jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into private.task_records (report_id, table_id, rec, linked_by)
  select p_report, r.table_id, r.rec, p_user
    from (select x->>'table' as t, x->>'rec' as rec
            from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]' end)
                 with ordinality y(x, n)
           where jsonb_typeof(x) = 'object' order by n limit 20) w
    join private.grid_rows r on r.table_id::text = w.t and r.rec = w.rec and r.deleted_at is null
   where private.grid_told_level(p_user, r.table_id) > 0
  on conflict do nothing;
$$;

select private.patch_function(
  'public.report_save(text,jsonb)'::regprocedure,
  array[array[
$o$  perform private.notify_step_mentions(
    case when rid is null$o$,
$n$  if rid is null then
    perform private.task_records_new(me, saved.id, p_report->'records');
  end if;
  perform private.notify_step_mentions(
    case when rid is null$n$]])
 where position('task_records_new' in
   pg_get_functiondef('public.report_save(text,jsonb)'::regprocedure)) = 0;

revoke all on function private.grid_main_fields(bigint, int),
  private.task_records_json(bigint, bigint),
  private.task_records_new(bigint, bigint, jsonb) from public, anon, authenticated;
revoke all on function public.task_records(text, bigint),
  public.task_record_set(text, bigint, bigint, text, boolean),
  public.grid_record_tasks(text, bigint, text) from public;
grant execute on function public.task_records(text, bigint),
  public.task_record_set(text, bigint, bigint, text, boolean),
  public.grid_record_tasks(text, bigint, text) to anon, authenticated;
