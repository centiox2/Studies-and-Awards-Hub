-- 2.9.6 AI summary: ask questions about the data (admins and managers).
--
-- * The app sends only the question. The database checks the account,
--   the length (5-300 characters), one question at a time and 20 a day,
--   stores it for that person, and wakes the daily-ai-summary worker with
--   the question's id (the same job token as the report; the Gemini key
--   stays in Vault and reaches only the worker).
-- * The worker claims the question and gets back figures only: totals and
--   counts, no student, client or staff names, and revenue only for admins
--   and directors. Gemini answers from those figures; the answer is stored
--   with the question for the person who asked.
-- * Off until ask_enabled is set, after the worker that understands
--   questions is deployed: the worker deployed before this change would
--   take the wake-up for a scheduled report.

alter table private.ai_summary_config
  add column if not exists ask_enabled boolean not null default false;

create table if not exists private.ai_questions (
  id uuid primary key default gen_random_uuid(),
  user_id bigint not null references private.app_users(id) on delete cascade,
  question text not null check (length(question) between 5 and 300),
  status text not null default 'queued'
    check (status in ('queued', 'running', 'ready', 'failed')),
  answer jsonb,
  error_code text,
  run_id uuid,
  lease_until timestamptz not null,
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
create index if not exists ai_questions_user_created
  on private.ai_questions (user_id, created_at desc);
alter table private.ai_questions enable row level security;
revoke all on private.ai_questions from public, anon, authenticated;

-- What a question may be answered from: the report's own figures, minus
-- every list that names someone.
create or replace function private.ai_ask_context(p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare ctx jsonb := private.ai_summary_context(); role text;
begin
  select u.role into role from private.app_users u where u.id = p_user;
  ctx := ctx - 'template_facts' - 'daily_reports_people';
  ctx := jsonb_set(ctx, '{staff}', coalesce(ctx->'staff', '{}'::jsonb) - 'activity');
  if jsonb_typeof(ctx->'students') = 'object' then
    ctx := jsonb_set(ctx, '{students}', (ctx->'students') - 'by_contact');
  end if;
  if role is distinct from 'admin' and role is distinct from 'director' then
    ctx := ctx - 'revenue';
  end if;
  return ctx;
end $function$;

-- The app: ask.
create or replace function public.ai_ask(p_token text, p_question text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  c private.ai_summary_config; secret text; uid bigint; q text; used int; new_id uuid;
begin
  if not public.ai_summary_access(p_token) or not private.ai_token_full_access(p_token) then
    raise exception 'access_denied' using errcode = '42501';
  end if;
  uid := private.token_user(p_token);
  q := trim(regexp_replace(coalesce(p_question, ''), '\s+', ' ', 'g'));
  if length(q) < 5 or length(q) > 300 then raise exception 'ask_length'; end if;
  select * into c from private.ai_summary_config;
  select decrypted_secret into secret from vault.decrypted_secrets where vault.decrypted_secrets.id = c.job_key_id;
  if not coalesce(c.ask_enabled, false) or c.key_id is null or secret is null then
    raise exception 'ask_not_ready';
  end if;
  -- One person's questions, one at a time.
  perform pg_advisory_xact_lock(hashtext('ai_ask'), (uid % 2147483647)::int);
  if exists (select 1 from private.ai_questions
              where user_id = uid and status in ('queued', 'running') and lease_until > now()) then
    raise exception 'ask_busy';
  end if;
  select count(*) into used from private.ai_questions
   where user_id = uid and created_at >= private.today()::timestamp at time zone 'Africa/Nairobi';
  if used >= 20 then raise exception 'ask_limit'; end if;
  delete from private.ai_questions where created_at < now() - interval '90 days';
  insert into private.ai_questions (user_id, question, lease_until)
  values (uid, q, now() + interval '3 minutes') returning ai_questions.id into new_id;
  perform net.http_post(url := private.ai_summary_dispatch_url(),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-summary-job-token', secret),
    body := jsonb_build_object('ask_job_id', new_id), timeout_milliseconds := 120000);
  return jsonb_build_object('status', 'queued', 'id', new_id, 'left_today', 19 - used);
end $function$;

-- The app: whether asking is on, and the person's own recent questions.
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
        'answer', case when x.state = 'ready' then x.answer end,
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

-- The worker: claim a question (same job token as the report).
create or replace function public.ai_ask_claim(p_job_token text, p_run_id uuid, p_ask uuid)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare c private.ai_summary_config; secret text; api_key text; q private.ai_questions;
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
  update private.ai_questions
     set status = 'running', run_id = p_run_id, lease_until = now() + interval '2 minutes'
   where id = q.id;
  return jsonb_build_object('model', c.model, 'key', api_key, 'question', q.question,
                            'figures', private.ai_ask_context(q.user_id));
end $function$;

-- The worker: the answer (or why there is none).
create or replace function public.ai_ask_finish(p_run_id uuid, p_answer jsonb default null, p_error text default null)
returns void language plpgsql security definer set search_path = '' as $function$
begin
  if p_answer is not null and (jsonb_typeof(p_answer) <> 'object'
      or jsonb_typeof(p_answer->'answer') <> 'string' or length(p_answer::text) > 8000) then
    raise exception 'invalid_answer';
  end if;
  update private.ai_questions
     set status = case when p_answer is null then 'failed' else 'ready' end,
         answer = p_answer,
         error_code = case when p_answer is null then left(coalesce(p_error, 'generation_failed'), 80) end,
         answered_at = now()
   where run_id = p_run_id and status = 'running' and lease_until > now();
end $function$;

revoke all on function private.ai_ask_context(bigint) from public, anon, authenticated;
revoke all on function public.ai_ask(text, text) from public;
revoke all on function public.ai_ask_list(text) from public;
grant execute on function public.ai_ask(text, text) to anon, authenticated, service_role;
grant execute on function public.ai_ask_list(text) to anon, authenticated, service_role;
revoke all on function public.ai_ask_claim(text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.ai_ask_finish(uuid, jsonb, text) from public, anon, authenticated;
grant execute on function public.ai_ask_claim(text, uuid, uuid) to service_role;
grant execute on function public.ai_ask_finish(uuid, jsonb, text) to service_role;
