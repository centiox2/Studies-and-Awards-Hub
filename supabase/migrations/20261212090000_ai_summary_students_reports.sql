-- 2.9.6 AI summary: Daily reports and Student tracker in the daily report,
-- for admins and managers only.
--
-- * The snapshot gains Student tracker figures (by stage, no note in 30
--   days, per contact person) and Daily reports per person. The worker
--   builds those sections itself from these numbers: nothing new is sent
--   to Gemini, and no student is named.
-- * The worker keeps those sections apart (template.restricted). Reading
--   the report, admins and managers get them added to the detailed report;
--   everyone else gets the report without them. Older reports and the
--   worker deployed before this change are unaffected.

-- Admins, and accounts whose Daily reports access is "manager" (the same
-- rule as Student tracker's managers).
create or replace function private.ai_full_access(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $function$
  select coalesce((select u.active and (u.role = 'admin' or u.report_access = 'manager')
                     from private.app_users u where u.id = p_user), false);
$function$;

-- The same, for whoever holds a sign-in token (an old shared admin
-- profile counts as admin; anyone else needs an account).
create or replace function private.ai_token_full_access(p_token text)
returns boolean language plpgsql stable security definer set search_path = '' as $function$
declare
  t private.admin_tokens;
begin
  select * into t from private.admin_tokens
   where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
     and expires_at > now();
  if t.token_hash is null then return false; end if;
  if t.user_id is null then return t.role = 'admin'; end if;
  return private.ai_full_access(t.user_id);
end $function$;

-- Student tracker in figures: no names of students.
create or replace function private.ai_student_facts()
returns jsonb language sql stable security definer set search_path = '' as $function$
with s as (
  select coalesce(nullif(trim(contact), ''), 'Unassigned') as contact,
         case when lower(coalesce(status, '')) ~ '(granted|enrolled)' then 'granted'
              when lower(coalesce(status, '')) ~ '(refund|withdr|drop|denied)' then 'closed'
              when lower(coalesce(status, '')) ~ '(hold|undecided|not decided|unreachable)' then 'hold'
              else 'active' end as stage,
         upper(coalesce(contact, '')) like 'NO FURTHER TRACKING%' as finished,
         regexp_match(coalesce(fields->>'Notes', ''),
                      '^\s*(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})') as m
    from private.students
   where not done
), d as (
  select s.*,
         case when m is not null then
           format('%s-%s-%s',
                  case when length(m[3]) <= 2 then 2000 + m[3]::int else m[3]::int end,
                  lpad(m[2], 2, '0'), lpad(m[1], 2, '0'))
         end as note_text
    from s
), q as (
  select d.*,
         stage in ('active', 'hold') and not finished and (
           case when note_text is null or not pg_input_is_valid(note_text, 'date')
                then true
                else private.today() - note_text::date > 30 end) as quiet
    from d
)
select jsonb_build_object(
  'total', count(*) filter (where not finished),
  'by_stage', jsonb_build_object(
    'active', count(*) filter (where not finished and stage = 'active'),
    'hold', count(*) filter (where not finished and stage = 'hold'),
    'granted', count(*) filter (where not finished and stage = 'granted'),
    'closed', count(*) filter (where not finished and stage = 'closed')),
  'quiet', count(*) filter (where quiet),
  'quiet_days', 30,
  'by_contact', coalesce((
    select jsonb_agg(jsonb_build_object(
             'contact', c.contact, 'total', c.total, 'active', c.active,
             'hold', c.hold, 'granted', c.granted, 'closed', c.closed,
             'quiet', c.quiet) order by c.total desc, c.contact)
      from (select contact, count(*) as total,
                   count(*) filter (where stage = 'active') as active,
                   count(*) filter (where stage = 'hold') as hold,
                   count(*) filter (where stage = 'granted') as granted,
                   count(*) filter (where stage = 'closed') as closed,
                   count(*) filter (where quiet) as quiet
              from q where not finished
             group by contact
             order by count(*) desc, contact
             limit 40) c), '[]'::jsonb))
from q;
$function$;

-- Daily reports per person: open, overdue and blocked tasks, and what was
-- done or sent today.
create or replace function private.ai_report_people_facts()
returns jsonb language sql stable security definer set search_path = '' as $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', p.full_name, 'open', p.open, 'overdue', p.overdue,
           'blocked', p.blocked, 'done_today', p.done_today,
           'submitted_today', p.submitted_today)
           order by p.overdue desc, p.open desc, lower(p.full_name)), '[]'::jsonb)
  from (
    select u.full_name,
           count(*) filter (where r.status <> 'done' or r.review = 'returned') as open,
           count(*) filter (where (r.status <> 'done' or r.review = 'returned')
                              and r.due_date < private.today()) as overdue,
           count(*) filter (where r.status = 'blocked') as blocked,
           count(*) filter (where r.status = 'done'
                              and r.updated_at >= private.today()::timestamp at time zone 'Africa/Nairobi') as done_today,
           count(*) filter (where r.submitted_at >= private.today()::timestamp at time zone 'Africa/Nairobi') as submitted_today
      from public.activity_reports r
      join private.app_users u on u.id = r.user_id and u.active
     where r.report_date <= private.today()
     group by u.id, u.full_name
    having count(*) filter (where r.status <> 'done' or r.review = 'returned') > 0
        or count(*) filter (where r.status = 'done'
                              and r.updated_at >= private.today()::timestamp at time zone 'Africa/Nairobi') > 0
        or count(*) filter (where r.submitted_at >= private.today()::timestamp at time zone 'Africa/Nairobi') > 0
     order by 3 desc, 2 desc
     limit 40) p;
$function$;

-- The snapshot: what it was, plus the two.
do $$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'private' and p.proname = 'ai_summary_context_base') then
    alter function private.ai_summary_context() rename to ai_summary_context_base;
  end if;
end $$;

create or replace function private.ai_summary_context()
returns jsonb language sql security definer set search_path = '' as $function$
  select private.ai_summary_context_base() || jsonb_build_object(
    'students', private.ai_student_facts(),
    'daily_reports_people', private.ai_report_people_facts());
$function$;

-- What a reader may see of a stored report.
create or replace function private.ai_summary_visible_content(p_content jsonb, p_full boolean)
returns jsonb language sql immutable set search_path = '' as $function$
  select private.ai_summary_public_content(
    case
      when p_content#>>'{template,version}' = '1'
           and jsonb_typeof(p_content#>'{template,restricted}') = 'object' then
        case when p_full then
          jsonb_set(p_content #- '{template,restricted}', '{template,detailed}',
            (case when jsonb_typeof(p_content#>'{template,detailed}') = 'array'
                  then p_content#>'{template,detailed}' else '[]'::jsonb end) ||
            (case when jsonb_typeof(p_content#>'{template,restricted,detailed}') = 'array'
                  then p_content#>'{template,restricted,detailed}' else '[]'::jsonb end))
        else p_content #- '{template,restricted}' end
      else p_content end);
$function$;

create or replace function public.ai_summary_read(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare result jsonb; job private.ai_summary_jobs; state text; failure text; full_access boolean;
begin
 if not public.ai_summary_access(p_token) then raise exception 'access_denied' using errcode='42501'; end if;
 full_access := private.ai_token_full_access(p_token);
 select * into job from private.ai_summary_jobs where summary_date=private.today()
  or (status in ('queued','running') and lease_until>now())
 order by (status in ('queued','running') and lease_until>now()) desc,created_at desc,id desc limit 1;
 state:=case when job.status in ('queued','running') and job.lease_until<=now() then 'failed' else job.status end;
 if state is null then select status into state from private.ai_summaries where summary_date=private.today(); end if;
 failure:=case
  when job.error_code in ('gemini_http_503','gemini_http_500','gemini_http_502','gemini_http_504','gemini_temporarily_unavailable') then 'Gemini is temporarily busy. Please try generating the report again shortly.'
  when job.error_code in ('gemini_http_429','gemini_quota_exceeded') then 'Gemini quota or rate limit reached. Check your Google AI Studio usage and try again later.'
  when job.error_code in ('gemini_http_401','gemini_http_403','gemini_key_rejected') then 'Gemini rejected access. Admin should check the API key and its project permissions in Settings.'
  when job.error_code in ('gemini_http_404','gemini_model_unavailable') then 'The selected Gemini model is unavailable for this key. Admin can choose an available model in Settings.'
  when job.error_code='gemini_timeout' or (job.status in ('queued','running') and job.lease_until<=now()) then 'The report request timed out. Please try generating it again.'
  when job.error_code='gemini_request_invalid' then 'Gemini could not accept the report request. Check the selected model or contact Admin.'
  when job.error_code in ('gemini_incomplete','gemini_invalid_report') then 'Gemini returned an incomplete report. Please try generating it again.'
  else 'The report could not be generated. Please try again or contact Admin.' end;
 select jsonb_build_object('error_message',case when state='failed' then failure else null end,'enabled',c.enabled,'configured',c.key_id is not null,
  'can_generate',private.token_role(p_token)='admin','today',private.today(),'status',coalesce(state,'waiting'),
  'full_access', full_access,
  'missed',state is null and c.enabled and c.key_id is not null
    and (now() at time zone 'Africa/Nairobi')::time >= time '17:45',
  'summaries',coalesce((select jsonb_agg(to_jsonb(s) order by s.summary_date desc) from
   (select summary_date,generated_at,cutoff_at,model,private.ai_summary_visible_content(content, full_access) as content,
    case when content#>>'{template,version}' = '1' then null
    else jsonb_build_object(
      'weekly_tracker', input_snapshot->'weekly_tracker',
      'revenue', input_snapshot->'revenue',
      'applications', input_snapshot->'applications',
      'staff', input_snapshot->'staff'
    ) end as input_snapshot
    from private.ai_summaries
    where status='ready' order by summary_date desc limit 30) s),'[]'::jsonb)) into result from private.ai_summary_config c;
 return result;
end $function$;
