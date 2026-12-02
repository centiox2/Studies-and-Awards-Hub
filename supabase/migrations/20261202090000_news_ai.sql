-- News AI: its own Gemini key (not the daily summary's), which researches
-- current news that could help or hurt an agency in Kenya sending students
-- to the app's destination countries, and writes the day's news brief.
--
-- The key is kept in Vault and never returned to the app. The `news-ai`
-- Edge Function is called by the database (twice a day, or when an admin
-- asks) with a job token held in Vault; it checks every link and date it
-- is given before the brief is stored. Only titles, short summaries, links
-- and dates are stored, never article text.

create table private.news_ai_config (
  id boolean primary key default true check (id),
  enabled boolean not null default false,
  model text not null default 'gemini-3.5-flash'
    check (model ~ '^gemini-[a-zA-Z0-9.-]{1,80}$'),
  key_id uuid,
  job_key_id uuid not null
);
insert into private.news_ai_config (job_key_id) values (
  vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'news_ai_job_token'));

-- One brief a day. A new run keeps the last good brief until it succeeds.
create table private.news_digests (
  digest_date date primary key,
  status text not null check (status in ('running', 'ready', 'failed')),
  run_id uuid not null,
  started_at timestamptz not null default now(),
  lease_until timestamptz not null,
  generated_at timestamptz,
  model text not null,
  content jsonb,
  error_code text check (length(error_code) <= 60),
  requested_by bigint
);

alter table private.news_ai_config enable row level security;
alter table private.news_digests enable row level security;
revoke all on private.news_ai_config, private.news_digests from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Settings (admin).

create function public.news_ai_settings(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_admin(p_token);
  return (select jsonb_build_object('enabled', c.enabled,
            'configured', c.key_id is not null, 'model', c.model)
          from private.news_ai_config c);
end $$;

create function public.news_ai_configure(
  p_token text, p_enabled boolean, p_model text, p_key text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare c private.news_ai_config;
begin
  perform private.news_admin(p_token);
  if p_model is null or p_model !~ '^gemini-[a-zA-Z0-9.-]{1,80}$' then
    raise exception 'invalid_model' using errcode = '22023';
  end if;
  select * into c from private.news_ai_config for update;
  if nullif(btrim(p_key), '') is not null then
    if length(btrim(p_key)) < 20 or length(btrim(p_key)) > 512 then
      raise exception 'invalid_key' using errcode = '22023';
    end if;
    if c.key_id is null then
      c.key_id := vault.create_secret(btrim(p_key), 'news_ai_gemini_key');
    else
      perform vault.update_secret(c.key_id, btrim(p_key));
    end if;
  end if;
  if p_enabled and c.key_id is null then
    raise exception 'news_ai_key_required' using errcode = '22023';
  end if;
  update private.news_ai_config
    set enabled = coalesce(p_enabled, false), model = p_model, key_id = c.key_id
    where id;
end $$;

-- ---------------------------------------------------------------------
-- Running the research.

create function private.news_ai_dispatch_url() returns text
language plpgsql stable security invoker set search_path = '' as $$
declare endpoint text;
begin
  select decrypted_secret into endpoint
    from vault.decrypted_secrets where name = 'news_ai_dispatch_url';
  if endpoint is null or endpoint !~ '^https://[A-Za-z0-9.-]+/functions/v1/news-ai$' then
    raise exception 'job_not_configured';
  end if;
  return endpoint;
end $$;

-- Starts today's research (replacing a finished run). Returns the run id.
create function private.news_ai_start(p_by bigint) returns uuid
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
        error_code = null, requested_by = p_by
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

create function private.news_ai_scheduled() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.news_ai_config where enabled and key_id is not null) then
    return;
  end if;
  begin
    perform private.news_ai_start(null);
  exception when others then
    -- Already running, or not set up: the next slot tries again.
    null;
  end;
end $$;

create function public.news_ai_research_now(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me bigint := private.news_admin(p_token);
begin
  if exists (select 1 from private.news_digests where requested_by is not null
             and started_at > now() - interval '2 minutes') then
    raise exception 'research_running' using errcode = '55P03';
  end if;
  return private.news_ai_start(me);
end $$;

-- ---------------------------------------------------------------------
-- The Edge Function's side.

create function private.news_ai_job(p_job_token text) returns void
language plpgsql stable security definer set search_path = '' as $$
declare secret text;
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_ai_job_token';
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
end $$;

-- What a run needs: the model and key, the day, and the recent articles
-- the collector found (so the brief can sort them too).
create function public.news_ai_claim(p_job_token text, p_run uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare g private.news_digests; c private.news_ai_config; key text;
begin
  perform private.news_ai_job(p_job_token);
  select * into g from private.news_digests
    where run_id = p_run and status = 'running' and lease_until > now() for update;
  if not found then return null; end if;
  select * into c from private.news_ai_config;
  select decrypted_secret into key from vault.decrypted_secrets where id = c.key_id;
  if key is null then
    update private.news_digests set status = 'failed', error_code = 'news_ai_key_required'
      where run_id = p_run;
    return null;
  end if;
  update private.news_digests set lease_until = now() + interval '4 minutes'
    where run_id = p_run;
  return jsonb_build_object(
    'date', g.digest_date,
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

-- The finished brief, or why it failed. The last good brief stays when a
-- run fails.
create function public.news_ai_finish(
  p_job_token text, p_run uuid, p_content jsonb default null, p_error text default null)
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
      set status = 'ready', content = p_content, generated_at = now(), error_code = null
      where run_id = p_run and status = 'running';
  else
    update private.news_digests
      set status = 'failed', error_code = left(coalesce(p_error, 'research_failed'), 60)
      where run_id = p_run and status = 'running';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Reading (everyone who may open the News page).

-- The brief for a day (today by default; the latest one before it when the
-- day has none), the state of today's run, and the days that have one.
create function public.news_today(p_token text, p_date date default null)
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
    'status', case
       when t.digest_date is null then 'waiting'
       when t.status = 'running' and t.lease_until < now() then 'failed'
       else t.status end,
    'error', case when t.status = 'running' and t.lease_until < now()
                  then 'timeout' else t.error_code end,
    'digest', case when shown.digest_date is null then null else jsonb_build_object(
       'date', shown.digest_date, 'generated_at', shown.generated_at,
       'model', shown.model, 'content', shown.content) end,
    'days', coalesce((select jsonb_agg(x.digest_date order by x.digest_date desc)
       from (select digest_date from private.news_digests where content is not null
             order by digest_date desc limit 14) x), '[]'::jsonb));
end $$;

revoke all on function
  public.news_ai_settings(text), public.news_ai_configure(text, boolean, text, text),
  public.news_ai_research_now(text), public.news_today(text, date),
  public.news_ai_claim(text, uuid), public.news_ai_finish(text, uuid, jsonb, text),
  private.news_ai_dispatch_url(), private.news_ai_start(bigint),
  private.news_ai_scheduled(), private.news_ai_job(text)
  from public, anon, authenticated;
grant execute on function
  public.news_ai_settings(text), public.news_ai_configure(text, boolean, text, text),
  public.news_ai_research_now(text), public.news_today(text, date)
  to anon, authenticated;
grant execute on function
  public.news_ai_claim(text, uuid), public.news_ai_finish(text, uuid, jsonb, text)
  to service_role;

-- 6:40 am and 1:40 pm Nairobi time.
select cron.schedule('news-ai', '40 3,10 * * *', 'select private.news_ai_scheduled()');
