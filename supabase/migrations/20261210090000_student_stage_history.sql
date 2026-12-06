-- Student tracker over time: Airtable keeps only each student's current
-- status, so how many students were at each stage is recorded here, one
-- row per stage per day, each time the tracker is read from Airtable
-- (weekdays at 6, 10 and 14, and the weekly full read). Reports › Student
-- tracker draws it. History starts the day this was added; nothing earlier
-- is guessed.

create table if not exists private.student_stage_days (
  day date not null,
  stage text not null check (stage in ('active', 'hold', 'granted', 'closed')),
  students int not null,
  primary key (day, stage)
);

-- The same four stages as the app (StudentStage.of in students_service.dart).
create or replace function private.student_stage(p_status text)
returns text language sql immutable set search_path = '' as $$
  select case
    when s like '%granted%' or s like '%enrolled%' then 'granted'
    when s like '%refund%' or s like '%withdr%' or s like '%drop%'
      or s like '%denied%' then 'closed'
    when s like '%hold%' or s like '%undecided%' or s like '%not decided%'
      or s like '%unreachable%' then 'hold'
    else 'active'
  end
  from (select lower(coalesce(p_status, '')) as s) x;
$$;

-- Today's counts (finished students left out, as on the page).
create or replace function private.student_stage_snapshot()
returns void language sql security definer set search_path = '' as $$
  insert into private.student_stage_days (day, stage, students)
  select private.today(), st.stage, count(s.rec_id)::int
    from (values ('active'), ('hold'), ('granted'), ('closed')) st(stage)
    left join private.students s
      on not s.done and private.student_stage(s.status) = st.stage
   group by st.stage
  on conflict (day, stage) do update set students = excluded.students;
$$;

create or replace function private.students_run(p_full boolean, p_manual boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  used int := private.airtable_calls_this_month();
  r jsonb;
  v_msg text;
begin
  if used >= (case when p_manual then 980 else 650 end) then
    return jsonb_build_object('skipped', 'budget', 'calls_this_month', used);
  end if;
  begin
    r := private.students_fetch(p_full);
  exception when others then
    get stacked diagnostics v_msg = message_text;
    update private.student_state
       set last_error = v_msg, last_error_at = now() where id = 1;
    return jsonb_build_object('error', v_msg);
  end;
  perform private.student_stage_snapshot();
  return r;
end $function$;

-- The recorded days, oldest first, for anyone with Student tracker.
create or replace function public.students_stage_history(p_token text, p_days int default 400)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform 1 from private.student_access(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'day', d.day,
             'active', d.active, 'hold', d.hold,
             'granted', d.granted, 'closed', d.closed) order by d.day)
      from (select day,
                   sum(students) filter (where stage = 'active')::int as active,
                   sum(students) filter (where stage = 'hold')::int as hold,
                   sum(students) filter (where stage = 'granted')::int as granted,
                   sum(students) filter (where stage = 'closed')::int as closed
              from private.student_stage_days
             where day > private.today() - least(greatest(coalesce(p_days, 400), 1), 1000)
             group by day) d), '[]'::jsonb);
end $$;

revoke all on function
  private.student_stage(text),
  private.student_stage_snapshot()
  from public, anon, authenticated;
revoke all on function public.students_stage_history(text, int) from public;
grant execute on function public.students_stage_history(text, int) to anon, authenticated;

-- Start with today.
select private.student_stage_snapshot();
