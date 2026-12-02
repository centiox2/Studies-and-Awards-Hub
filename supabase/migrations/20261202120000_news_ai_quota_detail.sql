-- News AI: keep which quota Google said was used up, so "usage limit
-- reached" on a new key can be told apart from a key whose plan has no
-- quota for the model (or for Google Search) at all.

alter table private.news_digests
  add column error_detail text check (length(error_detail) <= 200);

drop function public.news_ai_finish(text, uuid, jsonb, text);

create function public.news_ai_finish(
  p_job_token text, p_run uuid, p_content jsonb default null,
  p_error text default null, p_detail text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_ai_job(p_job_token);
  if p_content is not null then
    if jsonb_typeof(p_content) <> 'object'
       or jsonb_typeof(p_content -> 'items') <> 'array'
       or jsonb_array_length(p_content -> 'items') > 20
       or jsonb_typeof(p_content -> 'overview') <> 'string'
       or length(p_content::text) > 60000 then
      raise exception 'invalid_content' using errcode = '22023';
    end if;
    update private.news_digests
      set status = 'ready', content = p_content, generated_at = now(),
          error_code = null, error_detail = null
      where run_id = p_run and status = 'running';
  else
    update private.news_digests
      set status = 'failed',
          error_code = left(coalesce(p_error, 'research_failed'), 60),
          error_detail = left(p_detail, 200)
      where run_id = p_run and status = 'running';
  end if;
end $$;

revoke all on function public.news_ai_finish(text, uuid, jsonb, text, text)
  from public, anon, authenticated;
grant execute on function public.news_ai_finish(text, uuid, jsonb, text, text)
  to service_role;

-- A new run clears the last run's reason.
create or replace function private.news_ai_start(p_by bigint) returns uuid
language plpgsql security definer set search_path = '' as $$
declare c private.news_ai_config; d date := private.today(); run uuid := gen_random_uuid();
  secret text;
begin
  select * into c from private.news_ai_config;
  if c.key_id is null then
    raise exception 'news_ai_key_required' using errcode = '22023';
  end if;
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_ai_job_token';
  if secret is null then raise exception 'job_not_configured'; end if;
  insert into private.news_digests as g
      (digest_date, status, run_id, lease_until, model, requested_by)
    values (d, 'running', run, now() + interval '4 minutes', c.model, p_by)
  on conflict (digest_date) do update
    set status = 'running', run_id = run, started_at = now(),
        lease_until = now() + interval '4 minutes', model = c.model,
        error_code = null, error_detail = null, requested_by = p_by
    where g.status <> 'running' or g.lease_until < now();
  if not found then
    raise exception 'research_running' using errcode = '55P03';
  end if;
  perform net.http_post(
    url := private.news_ai_dispatch_url(),
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-news-ai-token', secret),
    body := jsonb_build_object('run', run),
    timeout_milliseconds := 150000);
  return run;
end $$;

-- The reader also gets the quota's name (and the model) when a run failed.
create or replace function public.news_today(p_token text, p_date date default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.news_reader(p_token);
  d date := coalesce(p_date, private.today());
  t private.news_digests;
  shown private.news_digests;
begin
  select * into t from private.news_digests where digest_date = private.today();
  select * into shown from private.news_digests
    where digest_date <= d and content is not null
    order by digest_date desc limit 1;
  return jsonb_build_object(
    'today', private.today(),
    'configured', (select key_id is not null from private.news_ai_config),
    'enabled', (select enabled from private.news_ai_config),
    'model', (select model from private.news_ai_config),
    'status', case
       when t.digest_date is null then 'waiting'
       when t.status = 'running' and t.lease_until < now() then 'failed'
       else t.status end,
    'error', case when t.status = 'running' and t.lease_until < now()
                  then 'timeout' else t.error_code end,
    'error_detail', case when t.status = 'failed' then t.error_detail end,
    'digest', case when shown.digest_date is null then null else jsonb_build_object(
       'date', shown.digest_date, 'generated_at', shown.generated_at,
       'model', shown.model, 'content', shown.content) end,
    'days', coalesce((select jsonb_agg(x.digest_date order by x.digest_date desc)
       from (select digest_date from private.news_digests where content is not null
             order by digest_date desc limit 14) x), '[]'::jsonb));
end $$;
