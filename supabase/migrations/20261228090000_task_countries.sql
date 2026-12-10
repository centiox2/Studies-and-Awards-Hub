-- Countries on a Daily reports task, shown as flags: Australia, Germany,
-- New Zealand, the UK, Canada and Ireland. Saved with the task (new ones
-- too, and ones saved offline and sent later); a task that repeats keeps
-- them; every task already sends its columns (report_json), so they show.

alter table public.activity_reports
  add column if not exists countries text[] not null default '{}';

-- The countries a task can have, in the order they're shown; anything
-- else is dropped.
create or replace function private.clean_countries(p jsonb)
returns text[] language sql immutable set search_path to '' as $$
  select coalesce(array_agg(c order by o), '{}')
    from unnest(array['australia', 'germany', 'new_zealand', 'uk', 'canada',
                      'ireland']) with ordinality as k(c, o)
   where jsonb_typeof(p) = 'array'
     and exists (select 1 from jsonb_array_elements_text(p) x where x = k.c);
$$;
revoke all on function private.clean_countries(jsonb) from public, anon, authenticated;

select private.patch_function('public.report_save(text,jsonb)', array[
  -- A new task.
  array[$o$due_time, opened_at, checklist, reviewer_id)
      values (v_owner,$o$,
        $n$due_time, opened_at, checklist, reviewer_id, countries)
      values (v_owner,$n$],
  array[$o$v_due_time, case when v_owner = me then now() end, v_checklist, v_reviewer)$o$,
        $n$v_due_time, case when v_owner = me then now() end, v_checklist, v_reviewer,
        private.clean_countries(p_report->'countries'))$n$],
  -- A change: only when countries are sent (older apps don't send them).
  array[$o$        checklist = v_checklist,
        updated_at = now()
      where id = rid$o$,
        $n$        checklist = v_checklist,
        countries = case when p_report ? 'countries'
                         then private.clean_countries(p_report->'countries')
                         else before.countries end,
        updated_at = now()
      where id = rid$n$],
  -- The next one of a repeating task.
  array[$o$assigned_by, review, repeat, due_time, opened_at, checklist, reviewer_id)$o$,
        $n$assigned_by, review, repeat, due_time, opened_at, checklist, reviewer_id,
        countries)$n$],
  array[$o$        saved.reviewer_id)
      returning * into nxt;$o$,
        $n$        saved.reviewer_id, saved.countries)
      returning * into nxt;$n$]
]);
