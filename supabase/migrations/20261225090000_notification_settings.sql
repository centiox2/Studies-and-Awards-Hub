-- Notifications, batch D: which kinds pop up on a phone or computer (apart
-- from which appear under the bell), quiet hours, and a morning digest.
-- Times are the office's (Africa/Nairobi), as for due times.

alter table private.app_users
  add column if not exists notify_push_off text[] not null default '{}',
  add column if not exists quiet_from smallint
    check (quiet_from between 0 and 1439),
  add column if not exists quiet_to smallint
    check (quiet_to between 0 and 1439),
  add column if not exists quiet_weekends boolean not null default false,
  add column if not exists digest_minute smallint
    check (digest_minute between 0 and 1439);

-- Every kind a person can switch (the bell and pop-ups).
create or replace function private.notify_kinds()
returns text[] language sql immutable set search_path to '' as $$
  select array['assigned','reassigned','submitted','approved','returned',
    'comment','mention','blocked','due_today','overdue','reminder',
    'follow_up','digest']
$$;

-- Within the person's quiet hours now (office time). A span past midnight
-- (22:00–07:00) wraps; weekends can be quiet all day.
create or replace function private.in_quiet_hours(p_user bigint)
returns boolean language sql stable security definer set search_path to ''
as $$
  select coalesce((
    select (u.quiet_weekends
             and extract(isodow from now() at time zone 'Africa/Nairobi') >= 6)
        or (u.quiet_from is not null and u.quiet_to is not null
            and u.quiet_from <> u.quiet_to
            and case
              when u.quiet_from < u.quiet_to then
                m >= u.quiet_from and m < u.quiet_to
              else m >= u.quiet_from or m < u.quiet_to
            end)
    from private.app_users u,
         lateral (select (extract(hour from now() at time zone 'Africa/Nairobi') * 60
                  + extract(minute from now() at time zone 'Africa/Nairobi'))::int as m) t
    where u.id = p_user), false)
$$;

create or replace function public.user_notify_prefs(p_token text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  return (select jsonb_build_object(
      'off', to_jsonb(u.notify_off),
      'push_off', to_jsonb(u.notify_push_off),
      'quiet_from', u.quiet_from,
      'quiet_to', u.quiet_to,
      'quiet_weekends', u.quiet_weekends,
      'digest_minute', u.digest_minute,
      'quiet_now', private.in_quiet_hours(me))
    from private.app_users u where u.id = me);
end $$;

-- The older save (the bell's switches only), now keeping every kind.
create or replace function public.user_notify_prefs_set(p_token text, p_off text[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  update private.app_users set notify_off = (
    select coalesce(array_agg(distinct k order by k), '{}')
      from unnest(coalesce(p_off, '{}')) as k
     where k = any(private.notify_kinds()))
   where id = me;
  return public.user_notify_prefs(p_token);
end $$;

-- Everything at once. Quiet hours need both ends (or neither).
create or replace function public.user_notify_settings_set(
  p_token text,
  p_off text[],
  p_push_off text[],
  p_quiet_from int,
  p_quiet_to int,
  p_quiet_weekends boolean,
  p_digest_minute int)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if (p_quiet_from is null) <> (p_quiet_to is null) then
    raise exception 'quiet_hours_need_both_ends';
  end if;
  if p_quiet_from not between 0 and 1439 or p_quiet_to not between 0 and 1439
     or p_digest_minute not between 0 and 1439 then
    raise exception 'bad_time';
  end if;
  update private.app_users set
    notify_off = (select coalesce(array_agg(distinct k order by k), '{}')
                    from unnest(coalesce(p_off, '{}')) as k
                   where k = any(private.notify_kinds())),
    notify_push_off = (select coalesce(array_agg(distinct k order by k), '{}')
                         from unnest(coalesce(p_push_off, '{}')) as k
                        where k = any(private.notify_kinds())),
    quiet_from = p_quiet_from,
    quiet_to = p_quiet_to,
    quiet_weekends = coalesce(p_quiet_weekends, false),
    digest_minute = p_digest_minute
   where id = me;
  return public.user_notify_prefs(p_token);
end $$;

revoke all on function public.user_notify_settings_set(text, text[], text[], int, int, boolean, int) from public;
grant execute on function public.user_notify_settings_set(text, text[], text[], int, int, boolean, int) to anon, authenticated;

-- Pop-ups: not the kinds the person switched off for their devices, and
-- nothing in their quiet hours (those wait under the bell).
create or replace function public.push_claim(p_job_token text)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
      and (n.kind in ('assigned', 'returned', 'mention', 'overdue', 'follow_up', 'digest')
           or (n.kind = 'reminder' and n.actor_id is not null))
      and n.created_at > now() - interval '15 minutes'
      and not exists (select 1 from private.app_users u
                      where u.id = n.user_id and n.kind = any(u.notify_push_off))
      and not private.in_quiet_hours(n.user_id)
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
  update public.report_notifications set pushed_at = now()
    where pushed_at is null and created_at <= now() - interval '15 minutes';
  return taken;
end $$;

-- Wake the sender for follow-ups and the digest too.
create or replace function private.push_wake()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows
                 where kind in ('assigned', 'returned', 'mention', 'overdue',
                                'follow_up', 'digest')
                    or (kind = 'reminder' and actor_id is not null)) then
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
  return null;
end $$;

-- The morning digest: once a working day at the person's chosen time, what
-- waits for them, in one line. Nothing is sent when nothing waits.
create or replace function private.digest_line(p_user bigint)
returns text language sql stable security definer set search_path to '' as $$
  with today as (select (now() at time zone 'Africa/Nairobi')::date as d),
  open_tasks as (
    select a.* from public.activity_reports a
     where a.user_id = p_user
       and a.review not in ('submitted', 'approved')
       and not (a.status = 'done' and a.review = 'none')
  ),
  counts as (
    select
      (select count(*) from open_tasks, today where due_date = today.d) as due,
      (select count(*) from open_tasks, today where due_date < today.d) as late,
      (select count(*) from public.activity_reports a
        where a.reviewer_id = p_user and a.review = 'submitted') as review,
      (select count(*) from public.report_notifications n
        where n.user_id = p_user and n.read_at is null
          and n.kind <> 'digest') as unread
  )
  select nullif(concat_ws(' · ',
    case when due > 0 then due || ' due today' end,
    case when late > 0 then late || ' overdue' end,
    case when review > 0 then review || ' to review' end,
    case when unread > 0 then unread || ' unread' end), '')
  from counts
$$;

create or replace function private.digest_run()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  u record;
  line text;
  n int := 0;
  local_now timestamp := now() at time zone 'Africa/Nairobi';
  m int := extract(hour from local_now) * 60 + extract(minute from local_now);
begin
  if extract(isodow from local_now) >= 6 then return 0; end if;
  for u in select id, digest_minute from private.app_users
            where active and digest_minute is not null
              and not ('digest' = any(notify_off))
              and m >= digest_minute and m < digest_minute + 15
  loop
    line := private.digest_line(u.id);
    if line is null then continue; end if;
    perform private.notify(u.id, 'digest', null, null, line,
      'digest:' || u.id || ':' || local_now::date);
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function private.digest_run() from public;
revoke all on function private.digest_line(bigint) from public;
revoke all on function private.in_quiet_hours(bigint) from public;

select cron.unschedule(jobid) from cron.job where jobname = 'notify-digest';
-- Every five minutes, every day: digest_run skips the office's weekend.
select cron.schedule('notify-digest', '*/5 * * * *', 'select private.digest_run()');
