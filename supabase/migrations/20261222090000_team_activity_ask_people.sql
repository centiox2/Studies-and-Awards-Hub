-- 3.6.0 Overview and reports.
--
-- * team_activity: what changed across the team on a day (tasks finished,
--   sent for review, approved or returned, comments, client numbers,
--   payments, application milestones, student notes), newest first. Each
--   person sees only what their pages and task access already show them.
-- * AI questions can be about people and periods ("Who saw the most new
--   clients this month?"). People reach Gemini only as codes (P1, P2…);
--   the map from code to name stays in the database with the question and
--   names are put back into the answer when the person who asked reads it.

-- ---------------------------------------------------------------------------
-- Team activity
-- ---------------------------------------------------------------------------

create or replace function public.team_activity(p_token text, p_day date default null)
returns jsonb language plpgsql security definer set search_path = ''
set "TimeZone" to 'Africa/Nairobi' as $$
declare
  uid bigint;
  r text := private.token_role(p_token);
  pg text[] := private.token_pages(p_token);
  d date := coalesce(p_day, private.today());
  t0 timestamptz;
  t1 timestamptz;
  v_all boolean := false;
  out jsonb := '[]';
begin
  uid := private.token_user(p_token);
  if uid is null then raise exception 'not_signed_in' using errcode = '28000'; end if;
  -- Today or up to a week back.
  if d > private.today() or d < private.today() - 7 then
    raise exception 'bad_day' using errcode = '22023';
  end if;
  t0 := d::timestamp at time zone 'Africa/Nairobi';
  t1 := (d + 1)::timestamp at time zone 'Africa/Nairobi';
  select u.role = 'admin' or u.report_access = 'manager' or u.role = 'director'
         or u.sees_all_students
    into v_all from private.app_users u where u.id = uid;

  with ev as (
    -- Tasks added, given, finished or blocked (only tasks this person sees).
    select a.at, coalesce(nullif(w.full_name, ''), a.actor) who,
           case when a.action = 'added' and t.assigned_by is not null
                     and t.assigned_by <> t.user_id then 'task_given'
                when a.action = 'added' then 'task_added'
                when (a.new_row->>'status') = 'done' and 'status' = any (a.changed) then 'task_done'
                when (a.new_row->>'status') = 'blocked' and 'status' = any (a.changed) then 'task_blocked'
           end kind,
           t.description title,
           case when a.action = 'added' and t.assigned_by is not null
                     and t.assigned_by <> t.user_id
                then (select coalesce(nullif(o.full_name, ''), o.username)
                        from private.app_users o where o.id = t.user_id) end detail,
           t.id task_id, null::text student_id, null::bigint amount_cents
      from private.audit_log a
      join public.activity_reports t on t.id::text = a.record_id
      left join private.app_users w on w.id = a.actor_id
     where a.table_name = 'activity_reports' and a.at >= t0 and a.at < t1
       and a.action in ('added', 'changed') and a.actor_id is not null
       and (pg is null or 'dailyReports' = any (pg))
       and private.can_see_task(uid, t)
    union all
    -- Sent for review, approved, returned, commented on.
    select c.created_at, coalesce(nullif(w.full_name, ''), w.username),
           'task_' || c.kind, t.description,
           case when c.kind in ('comment', 'returned') then left(c.body, 140) end,
           t.id, null, null
      from public.report_comments c
      join public.activity_reports t on t.id = c.report_id
      left join private.app_users w on w.id = c.user_id
     where c.created_at >= t0 and c.created_at < t1
       and (pg is null or 'dailyReports' = any (pg))
       and private.can_see_task(uid, t)
    union all
    -- Client numbers: one line per person who entered them.
    select max(a.at), coalesce(nullif(w.full_name, ''), a.actor), 'clients',
           null, count(distinct a.new_row->>'staff_id')::text, null, null, null
      from private.audit_log a
      left join private.app_users w on w.id = a.actor_id
     where a.table_name = 'client_counts' and a.at >= t0 and a.at < t1
       and a.action in ('added', 'changed') and a.actor_id is not null
       and private.may_sync(pg, 'client_counts')
     group by a.actor_id, w.full_name, a.actor
    union all
    -- Payments (admins and directors with the Revenue page).
    select a.at, coalesce(nullif(w.full_name, ''), a.actor), 'payment',
           nullif(trim(a.new_row->>'purpose'), ''), null, null, null,
           (a.new_row->>'amount_cents')::bigint
      from private.audit_log a
      left join private.app_users w on w.id = a.actor_id
     where a.table_name = 'revenue_entries' and a.action = 'added'
       and a.at >= t0 and a.at < t1
       and r in ('admin', 'director') and private.may_sync(pg, 'revenue_entries')
    union all
    -- Application milestones from Airtable (the latest 30, so a busy
    -- sync day doesn't push everything else out).
    select * from (
      select coalesce(s.edited_at,
                      case when pg_input_is_valid(c.changed_at, 'timestamp with time zone')
                           then c.changed_at::timestamptz end),
             coalesce(nullif(s.editor_name, ''), 'Airtable'),
             case c.field when 'status' then 'app_status'
                          when 'offer_date' then 'app_offer'
                          when 'coe_date' then 'app_coe'
                          else 'app_added' end,
             c.student,
             case when c.field = 'status' then nullif(trim(c.new_value), '') end,
             null::bigint, null::text, null::bigint
        from public.application_changes c
        left join private.application_status_audit s on s.change_id = c.id
       where private.may_sync(pg, 'application_changes')
         and (c.field = 'status'
              or (c.field in ('offer_date', 'coe_date') and trim(c.old_value) = ''
                  and trim(c.new_value) <> '')
              or c.field = 'added')
         and coalesce(s.edited_at,
                      case when pg_input_is_valid(c.changed_at, 'timestamp with time zone')
                           then c.changed_at::timestamptz end) >= t0
         and coalesce(s.edited_at,
                      case when pg_input_is_valid(c.changed_at, 'timestamp with time zone')
                           then c.changed_at::timestamptz end) < t1
       order by 1 desc limit 30) apps
    union all
    -- Student tracker changes made from the app.
    select a.at, coalesce(nullif(w.full_name, ''), a.actor),
           case when a.new_row ? 'Notes' then 'student_note'
                when a.new_row ? 'POC' then 'student_contact'
                else 'student_update' end,
           st.name, null, null, st.rec_id, null
      from private.audit_log a
      join private.students st on st.rec_id = a.record_id
      left join private.app_users w on w.id = a.actor_id
     where a.table_name = 'airtable_students' and a.at >= t0 and a.at < t1
       and (pg is null or 'students' = any (pg))
       and (v_all or a.actor_id = uid)
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'at', e.at, 'who', e.who, 'kind', e.kind, 'title', e.title,
           'detail', e.detail, 'task_id', e.task_id, 'student_id', e.student_id,
           'amount_cents', e.amount_cents)) order by e.at desc), '[]')
    into out
    from (select * from ev where kind is not null and at is not null
          order by at desc limit 80) e;
  return jsonb_build_object('day', d, 'events', out);
end $$;

revoke all on function public.team_activity(text, date) from public;
grant execute on function public.team_activity(text, date) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- AI questions about people and periods
-- ---------------------------------------------------------------------------

alter table private.ai_questions add column if not exists people jsonb;

-- Clients per person and period, open applications per person, and each
-- period's totals. People are codes; 'people' (code → name) is kept out of
-- what Gemini sees.
create or replace function private.ai_ask_people_facts(p_user bigint)
returns jsonb language plpgsql stable security definer set search_path = ''
set "TimeZone" to 'Africa/Nairobi' as $$
declare
  t date := private.today();
  wk date := t - (extract(isodow from t)::int - 1);
  mo date := date_trunc('month', t)::date;
  yr date := date_trunc('year', t)::date;
  money boolean;
  periods jsonb := '{}';
  p record;
  codes jsonb;
  staff jsonb;
  apps jsonb;
begin
  select u.role in ('admin', 'director') into money from private.app_users u where u.id = p_user;

  -- Everyone who saw clients since last January, or handles an open
  -- application: one code each, by name.
  with names as (
    select distinct on (lower(trim(n))) trim(n) n from (
      select s.name n from public.staff s
       where s.active = 1 or exists (
         select 1 from public.client_counts c join public.work_days d on d.id = c.day_id
          where c.staff_id = s.id and d.date >= ((yr - interval '1 year')::date)::text
            and c.new_clients + c.existing_clients > 0)
      union all
      select a.assignee from public.applications a
       where trim(coalesce(a.assignee, '')) not in ('', 'Archived')
         and coalesce(a.status, '') not ilike 'ARCHIVED%'
    ) x where trim(coalesce(n, '')) <> ''
    order by lower(trim(n)), n
  )
  select jsonb_object_agg('P' || rn, n) into codes
    from (select n, row_number() over (order by lower(n)) rn from names) y;
  codes := coalesce(codes, '{}');

  for p in select * from (values
      ('this_week', wk, t),
      ('last_week', wk - 7, wk - 1),
      ('this_month', mo, t),
      ('last_month', (mo - interval '1 month')::date, mo - 1),
      ('this_year', yr, t),
      ('last_year', (yr - interval '1 year')::date, yr - 1)) v(name, f, l) loop
    periods := periods || jsonb_build_object(p.name, (
      select jsonb_strip_nulls(jsonb_build_object(
        'from', p.f, 'to', p.l,
        'clients_new', coalesce(sum(c.new_clients), 0),
        'clients_existing', coalesce(sum(c.existing_clients), 0),
        'applications_submitted', (select count(*) from public.applications a
                                    where a.app_date between p.f::text and p.l::text),
        'offers', (select count(*) from public.applications a
                    where a.offer_date between p.f::text and p.l::text),
        'coes', (select count(*) from public.applications a
                  where a.coe_date between p.f::text and p.l::text),
        'revenue_amount', case when money then (
          select coalesce(sum(e.amount_cents), 0) / 100.0 from public.revenue_entries e
           where e.date between p.f::text and p.l::text) end))
        from public.client_counts c join public.work_days d on d.id = c.day_id
       where d.date between p.f::text and p.l::text
         and not exists (select 1 from public.staff_day_off o
                          where o.day_id = c.day_id and o.staff_id = c.staff_id)));
  end loop;

  select coalesce(jsonb_agg(row_to_json(z)::jsonb order by z.person), '[]') into staff from (
    select k.key person,
      coalesce(sum(c.new_clients) filter (where d.date between wk::text and t::text), 0) this_week_new,
      coalesce(sum(c.existing_clients) filter (where d.date between wk::text and t::text), 0) this_week_existing,
      coalesce(sum(c.new_clients) filter (where d.date between (wk - 7)::text and (wk - 1)::text), 0) last_week_new,
      coalesce(sum(c.existing_clients) filter (where d.date between (wk - 7)::text and (wk - 1)::text), 0) last_week_existing,
      coalesce(sum(c.new_clients) filter (where d.date between mo::text and t::text), 0) this_month_new,
      coalesce(sum(c.existing_clients) filter (where d.date between mo::text and t::text), 0) this_month_existing,
      coalesce(sum(c.new_clients) filter (where d.date between ((mo - interval '1 month')::date)::text and (mo - 1)::text), 0) last_month_new,
      coalesce(sum(c.existing_clients) filter (where d.date between ((mo - interval '1 month')::date)::text and (mo - 1)::text), 0) last_month_existing,
      coalesce(sum(c.new_clients) filter (where d.date between yr::text and t::text), 0) this_year_new,
      coalesce(sum(c.existing_clients) filter (where d.date between yr::text and t::text), 0) this_year_existing
    from jsonb_each_text(codes) k
    join public.staff s on lower(trim(s.name)) = lower(k.value)
    left join public.client_counts c on c.staff_id = s.id
    left join public.work_days d on d.id = c.day_id
     and d.date >= ((yr - interval '1 year')::date)::text
     and not exists (select 1 from public.staff_day_off o
                      where o.day_id = c.day_id and o.staff_id = c.staff_id)
    group by k.key) z;

  select coalesce(jsonb_agg(row_to_json(z)::jsonb order by z.person), '[]') into apps from (
    select k.key person,
      count(*) filter (where coalesce(a.status, '') not ilike 'ARCHIVED%') open,
      count(*) filter (where coalesce(a.status, '') not ilike 'ARCHIVED%'
                         and coalesce(a.offer_date, '') <> '' and coalesce(a.coe_date, '') = '') open_with_offer_no_coe,
      count(*) filter (where a.coe_date between mo::text and t::text) coes_this_month,
      count(*) filter (where a.coe_date between yr::text and t::text) coes_this_year
    from jsonb_each_text(codes) k
    join public.applications a on lower(trim(a.assignee)) = lower(k.value)
    group by k.key) z;

  return jsonb_build_object('people', codes, 'periods', periods,
                            'clients_by_person', staff, 'applications_by_person', apps);
end $$;
revoke all on function private.ai_ask_people_facts(bigint) from public, anon, authenticated;

-- The worker: as before, plus the coded people and periods. The names stay
-- here, with the question.
create or replace function public.ai_ask_claim(p_job_token text, p_run_id uuid, p_ask uuid)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare c private.ai_summary_config; secret text; api_key text; q private.ai_questions; facts jsonb;
begin
  select * into c from private.ai_summary_config;
  select decrypted_secret into secret from vault.decrypted_secrets where id = c.job_key_id;
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
  select decrypted_secret into api_key from vault.decrypted_secrets where id = c.key_id;
  if api_key is null or not coalesce(c.ask_enabled, false) then return null; end if;
  select * into q from private.ai_questions where id = p_ask for update;
  if q.id is null or q.status <> 'queued' or q.lease_until <= now() then return null; end if;
  -- The account is checked again now.
  if not private.ai_full_access(q.user_id) then
    update private.ai_questions set status = 'failed', error_code = 'access_denied' where id = q.id;
    return null;
  end if;
  facts := private.ai_ask_people_facts(q.user_id);
  update private.ai_questions
     set status = 'running', run_id = p_run_id, lease_until = now() + interval '2 minutes',
         people = facts->'people'
   where id = q.id;
  return jsonb_build_object('model', c.model, 'key', api_key, 'question', q.question,
                            'figures', private.ai_ask_context(q.user_id)
                                       || jsonb_build_object('people_facts', facts - 'people'));
end $function$;

-- Puts names back for codes (P12 before P1).
create or replace function private.ai_named(p_text text, p_people jsonb)
returns text language plpgsql immutable set search_path = '' as $$
declare k record; s text := p_text;
begin
  if s is null or p_people is null or jsonb_typeof(p_people) <> 'object' then return s; end if;
  for k in select key, value from jsonb_each_text(p_people)
            order by length(key) desc, key desc loop
    s := regexp_replace(s, '\m' || k.key || '\M', replace(k.value, '\', '\\'), 'g');
  end loop;
  return s;
end $$;
revoke all on function private.ai_named(text, jsonb) from public, anon, authenticated;

create or replace function public.ai_ask_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare c private.ai_summary_config; uid bigint; used int;
begin
  if not public.ai_summary_access(p_token) or not private.ai_token_full_access(p_token) then
    raise exception 'access_denied' using errcode = '42501';
  end if;
  uid := private.token_user(p_token);
  select * into c from private.ai_summary_config;
  select count(*) into used from private.ai_questions
   where user_id = uid and created_at >= private.today()::timestamp at time zone 'Africa/Nairobi';
  return jsonb_build_object(
    'enabled', coalesce(c.ask_enabled, false) and c.key_id is not null,
    'limit', 20,
    'used_today', used,
    'questions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', x.id, 'question', x.question, 'status', x.state,
        'answer', case when x.state = 'ready' then jsonb_build_object(
            'answer', private.ai_named(x.answer->>'answer', x.people),
            'basis', coalesce((select jsonb_agg(private.ai_named(b, x.people))
                                 from jsonb_array_elements_text(
                                   case when jsonb_typeof(x.answer->'basis') = 'array'
                                        then x.answer->'basis' else '[]' end) b), '[]')) end,
        'error_message', case when x.state <> 'failed' then null
          when x.error_code in ('gemini_http_429', 'gemini_quota_exceeded')
            then 'Gemini’s quota or rate limit was reached. Try again later.'
          when x.error_code in ('gemini_temporarily_unavailable', 'gemini_timeout') or x.error_code is null
            then 'Gemini didn’t answer in time. Try asking again.'
          when x.error_code in ('gemini_key_rejected', 'gemini_model_unavailable')
            then 'Gemini isn’t available with the current key or model. Admin can check Settings.'
          when x.error_code = 'access_denied'
            then 'Your account can no longer ask questions.'
          else 'No answer could be made. Try asking again, perhaps in other words.' end,
        'asked_at', x.created_at) order by x.created_at desc)
      from (select q.*,
                   case when q.status in ('queued', 'running') and q.lease_until <= now()
                        then 'failed' else q.status end as state
              from private.ai_questions q
             where q.user_id = uid
             order by q.created_at desc limit 20) x), '[]'::jsonb));
end $function$;

revoke all on function public.ai_ask_list(text) from public;
grant execute on function public.ai_ask_list(text) to anon, authenticated, service_role;
revoke all on function public.ai_ask_claim(text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.ai_ask_claim(text, uuid, uuid) to service_role;
