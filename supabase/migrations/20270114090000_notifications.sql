-- Notifications, 1: one list of the kinds there are, titles and links from
-- the server, and only what the person may still see. Safe to run again.
--
-- ADDING A KIND is one row in private.notification_kinds (in a migration of
-- your own), for example:
--
--   insert into private.notification_kinds
--     (kind, label, hint, pops_up, page, sort) values
--     ('my_kind', 'What it is, in Settings', 'When it comes', true, null, 200)
--   on conflict (kind) do update set label = excluded.label,
--     hint = excluded.hint, pops_up = excluded.pops_up,
--     page = excluded.page, sort = excluded.sort;
--
-- and then, where it happens:
--
--   perform private.notify_open(v_user, 'my_kind', me,
--     v_name || ' commented on ' || v_record,   -- the title
--     v_comment,                                -- the line under it
--     'sahub://table/' || v_table || '/' || v_rec,  -- where a tap goes
--     'my_kind:' || v_comment_id || ':' || v_user); -- once (or null)
--
-- The bell, the Windows and Android pop-ups, instant notifications and the
-- switches in Settings follow, also in app versions from 3.33 on that don't
-- know the kind. An icon and colour of its own: lib/models/
-- notification_kind.dart. A link to a table shows only to people who still
-- have that table.

create table if not exists private.notification_kinds (
  kind text primary key check (kind ~ '^[a-z][a-z0-9_]{1,40}$'),
  -- Settings › Notifications: what, and when.
  label text not null,
  hint text not null default '',
  -- Also shown on a phone or computer straight away; else it only waits
  -- under the bell.
  pops_up boolean not null default true,
  -- The page it is about: people without that page don't get to see it.
  -- Null: everyone.
  page text,
  sort int not null default 100
);
alter table private.notification_kinds enable row level security;
revoke all on private.notification_kinds from public, anon, authenticated;

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('assigned', 'A task is given to you', 'Or a task of yours is updated', true, 'dailyReports', 1),
  ('reassigned', 'Your task is given to someone else', '', false, 'dailyReports', 2),
  ('submitted', 'A task you gave is sent for review', '', false, 'dailyReports', 3),
  ('approved', 'Your task is approved', '', false, 'dailyReports', 4),
  ('returned', 'Your task is returned', 'With what to fix', true, 'dailyReports', 5),
  ('comment', 'Comments on your tasks', '', false, 'dailyReports', 6),
  ('mention', 'Someone mentions you', 'With @ in a comment or a task', true, 'dailyReports', 7),
  ('blocked', 'Someone is blocked on a task', 'Tasks you gave or oversee', false, 'dailyReports', 8),
  -- (No longer sent; older ones may still be there.)
  ('due_today', '', '', false, 'dailyReports', 9),
  ('overdue', 'A task isn’t sent for review by its due time', 'Yours, or one you gave (5 pm when it has no time)', true, 'dailyReports', 10),
  ('reminder', 'Daily report reminder', 'When a manager reminds you', true, 'dailyReports', 11),
  ('follow_up', 'Students to follow up', 'Each morning, yours with no dated note in Airtable for 30 days', true, 'students', 12),
  ('doc_expiry', 'A client’s document expires soon', 'Passport, visa and the like: 30, 14 and 7 days before, and on the day', true, 'students', 13),
  ('digest', 'Morning summary', 'What’s due, overdue, to review and unread, at the time you choose', true, 'dailyReports', 14),
  ('leave_request', 'Someone asks for leave', 'When you approve their leave (department heads and admins)', true, null, 15),
  ('leave_decision', 'Your leave is approved or declined', '', true, null, 16)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- A notification can bring its own title and where a tap on it goes
-- (sahub://…); without them the app words it by its kind, as before.
-- [remind_at]: put off by the person until then.
alter table public.report_notifications
  add column if not exists title text not null default '',
  add column if not exists link text not null default '',
  add column if not exists remind_at timestamptz;

-- The kinds are the ones in the list (instead of a check written out again
-- in every migration that adds one).
alter table public.report_notifications
  drop constraint if exists report_notifications_kind_check;
do $$
begin
  if not exists (select 1 from pg_constraint
                  where conname = 'report_notifications_kind_fkey'
                    and conrelid = 'public.report_notifications'::regclass) then
    alter table public.report_notifications
      add constraint report_notifications_kind_fkey
      foreign key (kind) references private.notification_kinds (kind)
      on update cascade;
  end if;
end $$;

create or replace function private.notify_kinds()
returns text[] language sql stable security definer set search_path = '' as $$
  select array_agg(kind order by sort, kind) from private.notification_kinds
$$;

-- Tells [p_user] something, with its own title and where a tap goes. Not
-- to the one who did it, nor to someone who switched the kind off.
create or replace function private.notify_open(
  p_user bigint, p_kind text, p_actor bigint, p_title text,
  p_body text default '', p_link text default '', p_dedupe text default null)
returns void language sql security definer set search_path = '' as $$
  insert into public.report_notifications
    (user_id, kind, actor_id, title, body, link, dedupe)
  select p_user, p_kind, p_actor, left(btrim(coalesce(p_title, '')), 150),
         left(coalesce(p_body, ''), 300),
         case when p_link ~ '^sahub://' and length(p_link) <= 300
              then p_link else '' end,
         p_dedupe
   where p_user is not null and p_user is distinct from p_actor
     and exists (select 1 from private.app_users
                  where id = p_user and active and not (p_kind = any (notify_off)))
  on conflict (dedupe) do nothing;
$$;

-- Whether [p_user] may still see [n]: their account is on, they have the
-- page it is about, and the task or table it is about is still theirs to
-- see. ('reassigned' says the task went to someone else.)
create or replace function private.notification_visible(
  p_user bigint, n public.report_notifications)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
      select 1 from private.app_users u, private.notification_kinds k
       where u.id = p_user and u.active and k.kind = n.kind
         and (k.page is null or u.pages is null or k.page = any (u.pages)))
    and (n.report_id is null or n.kind = 'reassigned' or exists (
      select 1 from public.activity_reports r
       where r.id = n.report_id and private.can_see_task(p_user, r)))
    and case when n.link ~ '^sahub://table/[0-9]{1,15}(/|$)'
             then exists (select 1 from private.grid_tables t
                    where t.id = substring(n.link from '^sahub://table/([0-9]+)')::bigint
                      and t.archived_at is null and private.grid_level(p_user, t.id) > 0)
             else true end
$$;

-- What the bell counts and lists. [latest]: the newest unread one, so the
-- app notices a new one also when another was read meanwhile. Everyone has
-- the bell; what's in it follows their pages.
create or replace function public.report_badge(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_tasks boolean;
  v_unread int;
  v_latest bigint;
begin
  select pages is null or 'dailyReports' = any (pages) into v_tasks
    from private.app_users where id = me;
  select count(*), max(n.id) into v_unread, v_latest
    from public.report_notifications n
   where n.user_id = me and n.read_at is null and n.remind_at is null
     and private.notification_visible(me, n);
  return jsonb_build_object(
    'unread', v_unread,
    'latest', coalesce(v_latest, 0),
    'to_review', case when v_tasks then
      (select count(*) from public.activity_reports r
        where r.review = 'submitted' and private.can_review(me, r)) else 0 end,
    'submitted_today', exists (select 1 from public.activity_reports
                                where user_id = me and report_date = private.today()),
    'needs_report', v_tasks and
      (select department_id from private.app_users where id = me) is not null);
end $$;

-- The newest 60, and anything older that is still unread (so the list
-- holds what the number on the bell counts).
create or replace function public.report_notifications(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', n.id, 'kind', n.kind, 'report_id', n.report_id, 'body', n.body,
      'title', n.title, 'link', n.link, 'pops_up', k.pops_up,
      'created_at', n.created_at, 'read', n.read_at is not null,
      'actor_name', (select full_name from private.app_users where id = n.actor_id),
      -- (Its own title says it all: older apps would show the text twice.)
      'task', case when r.id is not null then r.description
                   when n.title <> '' then '' else n.body end,
      'urgency', r.urgency,
      'student_id', n.student_id,
      'report', case when r.id is not null then private.report_json(r) end)
      order by n.id desc)
    from (select t.* from public.report_notifications t
           where t.id in (
             (select x.id from public.report_notifications x
               where x.user_id = me and x.remind_at is null
                 and private.notification_visible(me, x)
               order by x.id desc limit 60)
             union
             (select x.id from public.report_notifications x
               where x.user_id = me and x.remind_at is null and x.read_at is null
                 and private.notification_visible(me, x)
               order by x.id desc limit 200))) n
    join private.notification_kinds k on k.kind = n.kind
    left join lateral (
      select x.* from public.activity_reports x
       where x.id = n.report_id and private.can_see_task(me, x)) r on true), '[]'::jsonb);
end $$;

-- Marks them read. Old ones go after 60 days, but only read ones: an
-- unread one stays until it's read.
create or replace function public.report_notifications_read(p_token text, p_ids bigint[])
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  update public.report_notifications set read_at = now()
    where user_id = me and read_at is null and remind_at is null
      and (p_ids is null or id = any (p_ids));
  delete from public.report_notifications
    where user_id = me and read_at is not null and remind_at is null
      and created_at < now() - interval '60 days';
end $$;

-- "Remind me later": away from the bell until [p_at], then back as new
-- (private.notify_later_run). Null: back now, unread (Undo).
create or replace function public.report_notification_later(
  p_token text, p_id bigint, p_at timestamptz)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if p_at is not null and (p_at < now() + interval '1 minute'
                           or p_at > now() + interval '31 days') then
    raise exception 'bad_time' using errcode = '22023';
  end if;
  update public.report_notifications n
     set remind_at = p_at, read_at = null
   where n.id = p_id and n.user_id = me
     and private.notification_visible(me, n);
  if not found then
    raise exception 'unknown_notification' using errcode = '22023';
  end if;
end $$;

-- The ones put off whose time has come: each comes back as a new one (so
-- it pops up again and is at the top). It keeps its "once" key, or the
-- alert it came from would be made a second time.
create or replace function private.notify_later_run()
returns int language plpgsql security definer set search_path = '' as $$
declare
  r public.report_notifications;
  n int := 0;
begin
  for r in select * from public.report_notifications
            where remind_at <= now() order by remind_at, id
            for update skip locked
  loop
    delete from public.report_notifications where id = r.id;
    if private.notification_visible(r.user_id, r) then
      insert into public.report_notifications (user_id, kind, report_id,
        actor_id, body, dedupe, student_id, title, link)
      values (r.user_id, r.kind, r.report_id, r.actor_id, r.body, r.dedupe,
        r.student_id, r.title, r.link);
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;
create index if not exists report_notifications_later_idx
  on public.report_notifications (remind_at) where remind_at is not null;

-- The settings, with every kind there is: an app that doesn't know one yet
-- still shows its switches.
create or replace function public.user_notify_prefs(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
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
      'quiet_now', private.in_quiet_hours(me),
      'kinds', (select jsonb_agg(jsonb_build_object('kind', k.kind,
                  'label', k.label, 'hint', k.hint, 'pops_up', k.pops_up)
                  order by k.sort, k.kind)
                from private.notification_kinds k
               where k.label <> ''
                 and (k.page is null or u.pages is null or k.page = any (u.pages))))
    from private.app_users u where u.id = me);
end $$;

-- ------------------------------------------- instant notifications ---

-- The channel this phone's notifications go in: Android keeps the sound
-- with the channel, so each sound has its own (lib/services/alert_sound.dart).
alter table private.push_devices add column if not exists channel text
  check (channel ~ '^sahub_[a-z0-9_]{1,40}$');

drop function if exists public.push_register(text, text, text);
create or replace function public.push_register(p_token text, p_fcm_token text,
    p_platform text default 'android', p_channel text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_channel text := case when p_channel ~ '^sahub_[a-z0-9_]{1,40}$'
                         then p_channel end;
begin
  if p_fcm_token is null or length(p_fcm_token) not between 20 and 4096 then
    raise exception 'invalid_push_token';
  end if;
  insert into private.push_devices (fcm_token, user_id, token_hash, platform,
      channel, updated_at)
  values (p_fcm_token, me,
    encode(extensions.digest(p_token, 'sha256'), 'hex'),
    coalesce(p_platform, 'android'), v_channel, now())
  on conflict (fcm_token) do update
    set user_id = excluded.user_id, token_hash = excluded.token_hash,
        platform = excluded.platform, channel = excluded.channel,
        updated_at = now();
  return jsonb_build_object(
    'ready', coalesce((select ready from private.push_config), false),
    'channel', v_channel);
end $$;

-- What's waiting, with where it goes. Only what the person may still see,
-- and not the kinds they switched off for their devices or anything in
-- their quiet hours (those wait under the bell). [soon]: another one went
-- to them a moment ago, so this one makes no sound.
create or replace function public.push_claim(p_job_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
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
    where n.pushed_at is null and n.read_at is null and n.remind_at is null
      and n.kind in (select kind from private.notification_kinds where pops_up)
      and n.created_at > now() - interval '15 minutes'
      and not exists (select 1 from private.app_users u
                      where u.id = n.user_id and n.kind = any (u.notify_push_off))
      and not private.in_quiet_hours(n.user_id)
      and exists (select 1 from private.push_devices d
                  join private.admin_tokens t on t.token_hash = d.token_hash
                  where d.user_id = n.user_id and t.expires_at > now())
      and private.notification_visible(n.user_id, n)
    returning n.id, n.user_id, n.kind, n.body, n.actor_id, n.report_id,
              n.title, n.link
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', e.id, 'user', e.user_id, 'kind', e.kind, 'body', e.body,
      'title', e.title, 'link', e.link,
      'actor_name', (select full_name from private.app_users where id = e.actor_id),
      'task', (select description from public.activity_reports where id = e.report_id),
      -- (Read as it was before this call: the ones taken now don't count.)
      'soon', exists (select 1 from public.report_notifications p
                       where p.user_id = e.user_id and p.id <> e.id
                         and p.pushed_at > now() - interval '20 seconds'
                         and p.created_at > p.pushed_at - interval '15 minutes'),
      'devices', d.devices, 'tokens', d.tokens)
      order by e.id), '[]'::jsonb)
    into taken
    from everything e
    left join lateral (
      select jsonb_agg(jsonb_build_object('token', p.fcm_token,
               'channel', p.channel) order by p.fcm_token) as devices,
             jsonb_agg(p.fcm_token order by p.fcm_token) as tokens
        from private.push_devices p
        join private.admin_tokens t on t.token_hash = p.token_hash
       where p.user_id = e.user_id and t.expires_at > now()) d on true;
  update public.report_notifications set pushed_at = now()
    where pushed_at is null and created_at <= now() - interval '15 minutes';
  return taken;
end $$;

create or replace function private.push_wake()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  endpoint text;
  job text;
begin
  if not exists (select 1 from new_rows w
                   join private.notification_kinds k on k.kind = w.kind
                  where k.pops_up) then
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

-- The morning summary counts unread ones as the bell does.
create or replace function private.digest_line(p_user bigint)
returns text language sql stable security definer set search_path = '' as $$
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
        where n.user_id = p_user and n.read_at is null and n.remind_at is null
          and n.kind <> 'digest'
          and private.notification_visible(p_user, n)) as unread
  )
  select nullif(concat_ws(' · ',
    case when due > 0 then due || ' due today' end,
    case when late > 0 then late || ' overdue' end,
    case when review > 0 then review || ' to review' end,
    case when unread > 0 then unread || ' unread' end), '')
  from counts
$$;

-- ------------------------------------------------------ who may call ---

revoke all on function private.notify_kinds(), private.notify_later_run(),
  private.digest_line(bigint), private.push_wake(),
  private.notify_open(bigint, text, bigint, text, text, text, text),
  private.notification_visible(bigint, public.report_notifications)
  from public, anon, authenticated;
revoke all on function public.report_badge(text),
  public.report_notifications(text),
  public.report_notifications_read(text, bigint[]),
  public.report_notification_later(text, bigint, timestamptz),
  public.user_notify_prefs(text),
  public.push_register(text, text, text, text) from public;
grant execute on function public.report_badge(text),
  public.report_notifications(text),
  public.report_notifications_read(text, bigint[]),
  public.report_notification_later(text, bigint, timestamptz),
  public.user_notify_prefs(text),
  public.push_register(text, text, text, text) to anon, authenticated;
revoke all on function public.push_claim(text) from public, anon, authenticated;
grant execute on function public.push_claim(text) to service_role;

do $$
begin
  if to_regnamespace('cron') is not null then
    perform cron.schedule('notify-later', '*/5 * * * *',
      'select private.notify_later_run()');
  end if;
end $$;
