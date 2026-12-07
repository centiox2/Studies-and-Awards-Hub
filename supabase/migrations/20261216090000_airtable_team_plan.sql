-- Airtable's Team plan: 100,000 API calls a month per workspace (the free
-- plan allowed 1,000). Applications and Student tracker now check for
-- changes every 5 minutes, 8 am to 7 pm Kenya time, Monday to Saturday
-- (each check reads only what changed: about one call). That's roughly
-- 7,000 calls a month together, nightly and weekly full reads included.
-- The slow-down and stop points keep their old proportions.

create or replace function private.airtable_budget()
returns jsonb language sql immutable set search_path = '' as $$
  select '{"limit": 100000, "slow": 70000, "stop_changes": 85000,
           "stop_nightly": 92000, "stop_manual": 98000,
           "students_stop": 65000, "students_manual": 98000}'::jsonb;
$$;

-- Student tracker: its stop points come from the same budget.
create or replace function private.students_run(p_full boolean, p_manual boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  used int := private.airtable_calls_this_month();
  b jsonb := private.airtable_budget();
  r jsonb;
  v_msg text;
begin
  if used >= (case when p_manual then (b->>'students_manual')::int
                   else (b->>'students_stop')::int end) then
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

-- Every 5 minutes, 05:00-15:59 UTC (8 am to 7 pm in Kenya), Monday to
-- Saturday; Student tracker two minutes after Applications so they don't
-- read at the same moment.
do $$
begin
  if exists (select 1 from cron.job where jobname = 'airtable-saturday') then
    perform cron.unschedule('airtable-saturday');
  end if;
  perform cron.schedule('airtable-changes', '*/5 5-15 * * 1-6',
    $job$select private.airtable_scheduled('changes')$job$);
  perform cron.schedule('students-changes', '2-59/5 5-15 * * 1-6',
    $job$select private.students_scheduled('changes')$job$);
end $$;
