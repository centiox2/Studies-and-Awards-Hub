-- News AI: OpenRouter as a second provider (for example Perplexity's
-- models, which search the web themselves). Each provider keeps its own
-- key in Vault, so switching back and forth needs no new key.

alter table private.news_ai_config
  add column provider text not null default 'gemini'
    check (provider in ('gemini', 'openrouter')),
  add column openrouter_key_id uuid,
  add column openrouter_model text not null default 'perplexity/sonar'
    check (openrouter_model ~ '^[a-z0-9][a-z0-9._-]{0,60}/[A-Za-z0-9][A-Za-z0-9._:-]{0,100}$');

alter table private.news_digests
  add column provider text not null default 'gemini'
    check (provider in ('gemini', 'openrouter'));

create or replace function public.news_ai_settings(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_admin(p_token);
  return (select jsonb_build_object(
            'enabled', c.enabled,
            'provider', c.provider,
            'configured', case c.provider when 'openrouter'
                            then c.openrouter_key_id is not null
                            else c.key_id is not null end,
            'gemini_configured', c.key_id is not null,
            'openrouter_configured', c.openrouter_key_id is not null,
            'model', c.model,
            'openrouter_model', c.openrouter_model)
          from private.news_ai_config c);
end $$;

drop function public.news_ai_configure(text, boolean, text, text);

-- p_model and p_key are for p_provider; the other provider's settings stay.
create function public.news_ai_configure(
  p_token text, p_enabled boolean, p_model text, p_key text default null,
  p_provider text default 'gemini')
returns void language plpgsql security definer set search_path = '' as $$
declare c private.news_ai_config; kid uuid; k text := nullif(btrim(p_key), '');
begin
  perform private.news_admin(p_token);
  if p_provider is null or p_provider not in ('gemini', 'openrouter') then
    raise exception 'invalid_provider' using errcode = '22023';
  end if;
  if p_model is null or (p_provider = 'gemini' and p_model !~ '^gemini-[a-zA-Z0-9.-]{1,80}$')
     or (p_provider = 'openrouter'
         and p_model !~ '^[a-z0-9][a-z0-9._-]{0,60}/[A-Za-z0-9][A-Za-z0-9._:-]{0,100}$') then
    raise exception 'invalid_model' using errcode = '22023';
  end if;
  select * into c from private.news_ai_config for update;
  kid := case p_provider when 'openrouter' then c.openrouter_key_id else c.key_id end;
  if k is not null then
    if length(k) < 20 or length(k) > 512 then
      raise exception 'invalid_key' using errcode = '22023';
    end if;
    if kid is null then
      kid := vault.create_secret(k,
        case p_provider when 'openrouter' then 'news_ai_openrouter_key' else 'news_ai_gemini_key' end);
    else
      perform vault.update_secret(kid, k);
    end if;
  end if;
  if p_enabled and kid is null then
    raise exception 'news_ai_key_required' using errcode = '22023';
  end if;
  if p_provider = 'openrouter' then
    update private.news_ai_config
      set enabled = coalesce(p_enabled, false), provider = p_provider,
          openrouter_model = p_model, openrouter_key_id = kid
      where id;
  else
    update private.news_ai_config
      set enabled = coalesce(p_enabled, false), provider = p_provider,
          model = p_model, key_id = kid
      where id;
  end if;
end $$;

revoke all on function public.news_ai_configure(text, boolean, text, text, text)
  from public, anon, authenticated;
grant execute on function public.news_ai_configure(text, boolean, text, text, text)
  to anon, authenticated;

create or replace function private.news_ai_start(p_by bigint) returns uuid
language plpgsql security definer set search_path = '' as $$
declare c private.news_ai_config; d date := private.today(); run uuid := gen_random_uuid();
  secret text; m text;
begin
  select * into c from private.news_ai_config;
  if (case c.provider when 'openrouter' then c.openrouter_key_id else c.key_id end) is null then
    raise exception 'news_ai_key_required' using errcode = '22023';
  end if;
  m := case c.provider when 'openrouter' then c.openrouter_model else c.model end;
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_ai_job_token';
  if secret is null then raise exception 'job_not_configured'; end if;
  insert into private.news_digests as g
      (digest_date, status, run_id, lease_until, model, provider, requested_by)
    values (d, 'running', run, now() + interval '4 minutes', m, c.provider, p_by)
  on conflict (digest_date) do update
    set status = 'running', run_id = run, started_at = now(),
        lease_until = now() + interval '4 minutes', model = m, provider = c.provider,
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

create or replace function private.news_ai_scheduled() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.news_ai_config where enabled
                 and (case provider when 'openrouter' then openrouter_key_id else key_id end) is not null) then
    return;
  end if;
  begin
    perform private.news_ai_start(null);
  exception when others then
    null;
  end;
end $$;

create or replace function public.news_ai_claim(p_job_token text, p_run uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g private.news_digests; c private.news_ai_config; key text;
begin
  perform private.news_ai_job(p_job_token);
  select * into g from private.news_digests
    where run_id = p_run and status = 'running' and lease_until > now() for update;
  if not found then return null; end if;
  select * into c from private.news_ai_config;
  select decrypted_secret into key from vault.decrypted_secrets
    where id = case g.provider when 'openrouter' then c.openrouter_key_id else c.key_id end;
  if key is null then
    update private.news_digests set status = 'failed', error_code = 'news_ai_key_required'
      where run_id = p_run;
    return null;
  end if;
  update private.news_digests set lease_until = now() + interval '4 minutes'
    where run_id = p_run;
  return jsonb_build_object(
    'date', g.digest_date,
    'provider', g.provider,
    'model', g.model,
    'key', key,
    'articles', coalesce((select jsonb_agg(jsonb_build_object(
        'id', x.id, 'title', x.title, 'summary', left(x.summary, 300),
        'url', x.url, 'source', x.source, 'country', x.country,
        'published_at', x.published_at) order by x.published_at desc)
      from (select a.id, a.title, a.summary, a.url, s.name as source,
                   coalesce(a.country_override, a.country) as country, a.published_at
            from private.news_articles a
            join private.news_sources s on s.id = a.source_id
            where not a.hidden and a.published_at > now() - interval '4 days'
              and coalesce(a.country_override, a.country) <> 'usa'
            order by a.published_at desc limit 80) x), '[]'::jsonb));
end $$;

create or replace function public.news_today(p_token text, p_date date default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.news_reader(p_token);
  d date := coalesce(p_date, private.today());
  t private.news_digests;
  shown private.news_digests;
  c private.news_ai_config;
begin
  select * into c from private.news_ai_config;
  select * into t from private.news_digests where digest_date = private.today();
  select * into shown from private.news_digests
    where digest_date <= d and content is not null
    order by digest_date desc limit 1;
  return jsonb_build_object(
    'today', private.today(),
    'configured', (case c.provider when 'openrouter' then c.openrouter_key_id
                   else c.key_id end) is not null,
    'enabled', c.enabled,
    'provider', c.provider,
    'model', case c.provider when 'openrouter' then c.openrouter_model else c.model end,
    'status', case
       when t.digest_date is null then 'waiting'
       when t.status = 'running' and t.lease_until < now() then 'failed'
       else t.status end,
    'error', case when t.status = 'running' and t.lease_until < now()
                  then 'timeout' else t.error_code end,
    'error_detail', case when t.status = 'failed' then t.error_detail end,
    'digest', case when shown.digest_date is null then null else jsonb_build_object(
       'date', shown.digest_date, 'generated_at', shown.generated_at,
       'model', shown.model, 'provider', shown.provider, 'content', shown.content) end,
    'days', coalesce((select jsonb_agg(x.digest_date order by x.digest_date desc)
       from (select digest_date from private.news_digests where content is not null
             order by digest_date desc limit 14) x), '[]'::jsonb));
end $$;
