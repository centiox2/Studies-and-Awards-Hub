-- Payments chosen while adding or assigning a task, and students and
-- payments on checklist steps.
--
-- * report_save: a new task's "payment_ids" are linked to it as it is
--   saved (people who see all transactions only; unknown ids are skipped),
--   so a task saved offline links them when it's sent.
-- * clean_checklist: each step keeps up to 10 students (names) and up to
--   10 payments (revenue ids) besides its text and tick.

select private.patch_function(
  'public.report_save(text,jsonb)'::regprocedure,
  array[array[
$o$  perform private.notify_step_mentions(
    case when rid is null then '[]'::jsonb else before.checklist end, saved, me);
  return private.report_json(saved);$o$,
$n$  if rid is null and jsonb_typeof(p_report->'payment_ids') = 'array'
     and private.token_sees_money(p_token) then
    insert into public.revenue_task_links (revenue_id, report_id, linked_by)
      select e.id, saved.id, me
        from public.revenue_entries e
       where e.id in (select (x #>> '{}')::bigint
                        from jsonb_array_elements(p_report->'payment_ids') x
                       where jsonb_typeof(x) = 'number'
                       limit 20)
      on conflict do nothing;
  end if;
  perform private.notify_step_mentions(
    case when rid is null then '[]'::jsonb else before.checklist end, saved, me);
  return private.report_json(saved);$n$]]
);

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
