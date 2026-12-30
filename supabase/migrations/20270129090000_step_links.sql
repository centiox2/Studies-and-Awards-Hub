-- Records and files on a checklist's steps (docs/tables.md).
--
-- * A step keeps which records of the Tables page and which of the task's
--   files it is about, by number only: {"records": [{"table", "rec"}],
--   "files": [1, 2]}. Names come from the task's own records and files, so
--   nobody reads here what isn't open to them.
-- * A step sent without them (by an app from before this) keeps those it had.
-- * A record on a step is one of its task's records too.

create or replace function private.clean_step_records(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('table', b.t, 'rec', b.rec) order by b.k), '[]'::jsonb)
    from (select a.t, a.rec, min(a.k) k, row_number() over (order by min(a.k)) n
            from (select (x->>'table')::bigint t, x->>'rec' rec, k
                    from jsonb_array_elements(
                           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
                         with ordinality y(x, k)
                   where case when jsonb_typeof(x) = 'object'
                              then coalesce(x->>'table', '') ~ '^[1-9][0-9]{0,14}$'
                               and coalesce(x->>'rec', '') ~ '^rec[A-Za-z0-9]{3,30}$'
                              else false end) a
           group by a.t, a.rec) b
   where b.n <= 10;
$function$;

create or replace function private.clean_step_files(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(b.f order by b.k), '[]'::jsonb)
    from (select a.f, min(a.k) k, row_number() over (order by min(a.k)) n
            from (select (x #>> '{}')::bigint f, k
                    from jsonb_array_elements(
                           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
                         with ordinality y(x, k)
                   where case when jsonb_typeof(x) = 'number'
                              then x #>> '{}' ~ '^[1-9][0-9]{0,14}$' else false end) a
           group by a.f) b
   where b.n <= 10;
$function$;

-- As before, now keeping "records" and "files" (when sent).
create or replace function private.clean_checklist(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', left(coalesce(nullif(trim(i->>'id'), ''), md5(i::text || n::text)), 40),
        'text', left(trim(i->>'text'), 300),
        'done', coalesce((i->>'done')::boolean, false))
      || case when s.students <> '[]'::jsonb
           then jsonb_build_object('students', s.students) else '{}'::jsonb end
      || case when s.payments <> '[]'::jsonb
           then jsonb_build_object('payments', s.payments) else '{}'::jsonb end
      || case when jsonb_typeof(i->'match') = 'array'
           then jsonb_build_object('match', private.clean_match(i->'match'))
           else '{}'::jsonb end
      || case when jsonb_typeof(i->'records') = 'array'
           then jsonb_build_object('records', private.clean_step_records(i->'records'))
           else '{}'::jsonb end
      || case when jsonb_typeof(i->'files') = 'array'
           then jsonb_build_object('files', private.clean_step_files(i->'files'))
           else '{}'::jsonb end
      || case when i->>'auto' = 'true' then '{"auto": true}'::jsonb else '{}'::jsonb end
      order by n), '[]'::jsonb)
    from jsonb_array_elements(
           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
         with ordinality x(i, n)
    cross join lateral (
      select
        (select coalesce(jsonb_agg(v order by k), '[]'::jsonb)
           from (select distinct on (lower(trim(st #>> '{}')))
                        to_jsonb(left(trim(st #>> '{}'), 90)) v, k
                   from jsonb_array_elements(
                          case when jsonb_typeof(i->'students') = 'array'
                               then i->'students' else '[]'::jsonb end)
                        with ordinality y(st, k)
                  where jsonb_typeof(st) = 'string'
                    and length(trim(st #>> '{}')) > 0
                  order by lower(trim(st #>> '{}')), k) a
          where k <= 10) students,
        (select coalesce(jsonb_agg(distinct pa), '[]'::jsonb)
           from (select (pv #>> '{}')::bigint pa
                   from jsonb_array_elements(
                          case when jsonb_typeof(i->'payments') = 'array'
                               then i->'payments' else '[]'::jsonb end)
                        with ordinality z(pv, k)
                  where jsonb_typeof(pv) = 'number' and k <= 10) b) payments
    ) s
   where n <= 50
     and jsonb_typeof(i) = 'object'
     and length(trim(coalesce(i->>'text', ''))) > 0;
$function$;

-- As before; records and files stay as they were unless they're sent.
create or replace function private.keep_step_meta(p_role text, p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(
      (n.i - 'match' - 'auto' - 'records' - 'files')
      || case when w.records <> '[]'::jsonb
           then jsonb_build_object('records', w.records) else '{}'::jsonb end
      || case when w.files <> '[]'::jsonb
           then jsonb_build_object('files', w.files) else '{}'::jsonb end
      || case when w.words <> '[]'::jsonb
           then jsonb_build_object('match', w.words) else '{}'::jsonb end
      || case when o.i is not null
               and o.i->>'auto' = 'true'
               and o.i->>'done' = 'true'
               and n.i->>'done' = 'true'
           then '{"auto": true}'::jsonb else '{}'::jsonb end
      order by n.k), '[]'::jsonb)
    from jsonb_array_elements(coalesce(p_new, '[]'::jsonb)) with ordinality n(i, k)
    left join lateral (
      select x from jsonb_array_elements(coalesce(p_old, '[]'::jsonb)) x
       where x->>'id' = n.i->>'id' limit 1) o(i) on true
    cross join lateral (
      select private.clean_match(
        case when p_role in ('own', 'assigner') and n.i ? 'match' then n.i->'match'
             else coalesce(o.i->'match', '[]'::jsonb) end) words,
        private.clean_step_records(
          case when n.i ? 'records' then n.i->'records' else o.i->'records' end) records,
        private.clean_step_files(
          case when n.i ? 'files' then n.i->'files' else o.i->'files' end) files) w;
$function$;

-- A step's records join the task's own, up to its 20: also for the next of
-- a repeating task, which starts with the same steps.
create or replace function private.step_records_link()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  insert into private.task_records (report_id, table_id, rec)
  select new.id, r.table_id, r.rec
    from (select distinct (x->>'table')::bigint t, x->>'rec' rec
            from jsonb_array_elements(coalesce(new.checklist, '[]'::jsonb)) s,
                 jsonb_array_elements(private.clean_step_records(s->'records')) x
          except
          select (x->>'table')::bigint, x->>'rec'
            from jsonb_array_elements(
                   case when tg_op = 'UPDATE' then coalesce(old.checklist, '[]'::jsonb)
                        else '[]'::jsonb end) s,
                 jsonb_array_elements(private.clean_step_records(s->'records')) x) w
    join private.grid_rows r on r.table_id = w.t and r.rec = w.rec and r.deleted_at is null
   where not exists (select 1 from private.task_records h
                      where h.report_id = new.id and h.table_id = r.table_id and h.rec = r.rec)
   limit greatest(0, 20 - (select count(*) from private.task_records where report_id = new.id))
  on conflict do nothing;
  return null;
end $function$;

drop trigger if exists step_records_link on public.activity_reports;
create trigger step_records_link
  after insert or update of checklist on public.activity_reports
  for each row when (new.checklist::text like '%"records"%')
  execute function private.step_records_link();

revoke all on function private.clean_step_records(jsonb), private.clean_step_files(jsonb),
  private.clean_checklist(jsonb), private.keep_step_meta(text, jsonb, jsonb),
  private.step_records_link() from public, anon, authenticated;
