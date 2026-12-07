-- Instant notifications on phones (Firebase Cloud Messaging), 3.0.3.
--
-- A phone registers its Firebase token with the signed-in account. When a
-- Daily reports notification that pops up (a task given to you or
-- returned, an @mention) is added, the push-sender edge function is woken
-- (pg_net); it takes what's waiting with push_claim and sends it. Nothing
-- is sent until Firebase is set up: the function needs the
-- FIREBASE_SERVICE_ACCOUNT secret, and Vault needs push_sender_url.

-- Each phone belongs to the sign-in it registered with: signing out (or
-- being signed out from Settings) removes it with the session.
create table if not exists private.push_devices (
  fcm_token text primary key check (length(fcm_token) between 20 and 4096),
  user_id bigint not null references private.app_users(id) on delete cascade,
  token_hash text not null
    references private.admin_tokens(token_hash) on delete cascade,
  platform text not null default 'android' check (platform in ('android')),
  updated_at timestamptz not null default now()
);
create index if not exists push_devices_user_idx on private.push_devices (user_id);
create index if not exists push_devices_session_idx on private.push_devices (token_hash);
alter table private.push_devices enable row level security;
revoke all on private.push_devices from public, anon, authenticated;

-- Whether sending works (set by push-sender: Firebase answered, or the
-- secret is missing). Phones keep their 15-minute check until it does.
create table if not exists private.push_config (
  id boolean primary key default true check (id),
  ready boolean not null default false,
  checked_at timestamptz
);
insert into private.push_config (id) values (true) on conflict do nothing;
alter table private.push_config enable row level security;
revoke all on private.push_config from public, anon, authenticated;

alter table public.report_notifications
  add column if not exists pushed_at timestamptz;
create index if not exists report_notifications_unpushed_idx
  on public.report_notifications (created_at) where pushed_at is null;

-- A phone's token, for the account signed in on it (a token moves with
-- whoever signs in). Answers whether sending works yet.
create or replace function public.push_register(p_token text, p_fcm_token text,
    p_platform text default 'android')
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
begin
  if p_fcm_token is null or length(p_fcm_token) not between 20 and 4096 then
    raise exception 'invalid_push_token';
  end if;
  insert into private.push_devices (fcm_token, user_id, token_hash, platform,
      updated_at)
  values (p_fcm_token, me,
    encode(extensions.digest(p_token, 'sha256'), 'hex'),
    coalesce(p_platform, 'android'), now())
  on conflict (fcm_token) do update
    set user_id = excluded.user_id, token_hash = excluded.token_hash,
        platform = excluded.platform, updated_at = now();
  return jsonb_build_object('ready',
    coalesce((select ready from private.push_config), false));
end $$;

-- Signing out on the phone: no more notifications to it.
create or replace function public.push_unregister(p_token text, p_fcm_token text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me bigint := private.token_user(p_token);
begin
  delete from private.push_devices where fcm_token = p_fcm_token and user_id = me;
end $$;

revoke all on function public.push_register(text, text, text),
  public.push_unregister(text, text) from public;
grant execute on function public.push_register(text, text, text),
  public.push_unregister(text, text) to anon, authenticated;

-- push-sender (service role): what's waiting, with where it goes. Each is
-- taken once. Only recent ones: a late wake-up doesn't send old news.
create or replace function public.push_claim(p_job_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  expected text;
  taken jsonb;
begin
  select decrypted_secret into expected
    from vault.decrypted_secrets where name = 'push_job_token';
  if expected is null or p_job_token is distinct from expected then
    raise exception 'not_allowed';
  end if;
  with everything as (
    update public.report_notifications n set pushed_at = now()
    where n.pushed_at is null and n.read_at is null
      and n.kind in ('assigned', 'returned', 'mention')
      and n.created_at > now() - interval '15 minutes'
      and exists (select 1 from private.push_devices d
                  join private.admin_tokens t on t.token_hash = d.token_hash
                  where d.user_id = n.user_id and t.expires_at > now())
    returning n.id, n.user_id, n.kind, n.body, n.actor_id, n.report_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'kind', e.kind, 'body', e.body,
      'actor_name', (select full_name from private.app_users where id = e.actor_id),
      'task', (select description from public.activity_reports where id = e.report_id),
      'tokens', (select jsonb_agg(d.fcm_token) from private.push_devices d
                 join private.admin_tokens t on t.token_hash = d.token_hash
                 where d.user_id = e.user_id and t.expires_at > now()))
      order by e.id), '[]'::jsonb)
    into taken
    from everything e;
  -- What wasn't sent in time, or to no one, isn't sent later.
  update public.report_notifications set pushed_at = now()
    where pushed_at is null and created_at <= now() - interval '15 minutes';
  return taken;
end $$;

-- push-sender: a token Firebase no longer knows (the app was removed), and
-- whether sending works.
create or replace function public.push_report(p_job_token text,
    p_ready boolean, p_dead text[] default '{}')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  expected text;
begin
  select decrypted_secret into expected
    from vault.decrypted_secrets where name = 'push_job_token';
  if expected is null or p_job_token is distinct from expected then
    raise exception 'not_allowed';
  end if;
  -- (a WHERE: requests through the API refuse an UPDATE without one)
  update private.push_config set ready = p_ready, checked_at = now() where id;
  delete from private.push_devices where fcm_token = any(coalesce(p_dead, '{}'));
end $$;

revoke all on function public.push_claim(text), public.push_report(text, boolean, text[])
  from public, anon, authenticated;
grant execute on function public.push_claim(text), public.push_report(text, boolean, text[])
  to service_role;

-- The job's token: made here, kept in Vault, never shown.
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'push_job_token') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'),
      'push_job_token', 'push-sender: proves a call came from this database');
  end if;
end $$;

-- A notification that pops up was added: wake push-sender (once per
-- statement, without waiting for it). Quiet until push_sender_url is set.
create or replace function private.push_wake()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows
                 where kind in ('assigned', 'returned', 'mention')) then
    return null;
  end if;
  if not exists (select 1 from private.push_devices) then
    return null;
  end if;
  select decrypted_secret into endpoint
    from vault.decrypted_secrets where name = 'push_sender_url';
  select decrypted_secret into job
    from vault.decrypted_secrets where name = 'push_job_token';
  if endpoint is null or job is null
     or endpoint !~ '^https://[A-Za-z0-9.-]+/functions/v1/push-sender$' then
    return null;
  end if;
  perform net.http_post(url := endpoint,
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-push-job-token', job),
    body := '{}'::jsonb, timeout_milliseconds := 30000);
  return null;
exception when others then
  -- Sending is extra: never stop the notification being saved.
  return null;
end $$;
revoke all on function private.push_wake() from public, anon, authenticated;

drop trigger if exists report_notifications_push on public.report_notifications;
create trigger report_notifications_push
  after insert on public.report_notifications
  referencing new table as new_rows
  for each statement execute function private.push_wake();
