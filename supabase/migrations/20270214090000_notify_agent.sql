-- Notifications on Windows with the app closed (docs/windows-agent.md): a
-- small program on the computer asks for what is new for its person. This
-- is the online half. Safe to run again.
--
-- * The program has a key of its own. It reads what should pop up for one
--   person and nothing else, and it belongs to the sign-in it was made with:
--   signing out (here, from another device, or by an admin), a new password
--   or a sign-in that ran out ends it.
-- * What pops up, for whom and when is decided here, by the rules the phones
--   follow (public.push_claim): the kinds that pop up, each person's own
--   choices, quiet hours, and what they may still open.
-- * The words are made here too (private.notification_words), the same as
--   the phones get (supabase/functions/push-sender/send.ts; a test compares
--   them).

create table if not exists private.notify_agents (
  -- One for each sign-in.
  token_hash text primary key
    references private.admin_tokens (token_hash) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  -- Only its fingerprint is kept.
  key_hash text not null unique,
  version text not null default '',
  made_at timestamptz not null default now(),
  seen_at timestamptz
);
create index if not exists notify_agents_user on private.notify_agents (user_id);
alter table private.notify_agents enable row level security;
revoke all on private.notify_agents from public, anon, authenticated;

-- ---- The words --------------------------------------------------------------

-- How a notification is titled and what it says, for one shown outside the
-- app: a kind that brings its own title is shown as the server wrote it.
create or replace function private.notification_words(
  p_kind text, p_title text, p_body text, p_actor text, p_task text, p_link text,
  out title text, out body text)
language plpgsql immutable set search_path = '' as $$
declare
  who text := coalesce(nullif(btrim(p_actor), ''), 'Someone');
  task text := btrim(coalesce(p_task, ''));
  said text := coalesce(p_body, '');
  about text;
  place text;
begin
  about := case when said = '' then task
                when task = '' then said
                else '“' || task || '”: ' || said end;
  if btrim(coalesce(p_title, '')) <> '' then
    title := btrim(p_title);
    body := said;
  else
    case p_kind
      when 'assigned' then
        title := who || case when said like 'Updated: %' then ' updated a task for you'
                             when said like 'Helping: %' then ' asked you to help on a task'
                             else ' assigned you a task' end;
        body := coalesce(nullif(task, ''), regexp_replace(said, '^(Updated|Helping): ', ''));
      when 'submitted' then
        title := who || ' sent a task for your review';
        body := coalesce(nullif(task, ''), said);
      when 'returned' then title := who || ' returned your task'; body := about;
      when 'comment' then title := who || ' commented on a task'; body := about;
      when 'approved' then title := who || ' approved your task'; body := about;
      when 'blocked' then title := who || ' is blocked on a task'; body := about;
      when 'reassigned' then
        title := who || ' gave your task to someone else';
        body := coalesce(nullif(task, ''), said);
      when 'mention' then
        title := who || case when said ~ '^(Details|Checklist): '
                             then ' mentioned you in a task'
                             else ' mentioned you in a comment' end;
        said := regexp_replace(said, '^(Details|Checklist): ', '');
        body := case when said = '' then task
                     when task = '' then said
                     else '“' || task || '”: ' || said end;
      when 'overdue' then
        title := case when said like 'Not sent%' then 'Your task is past its due time'
                      else 'A task you gave is past its due time' end;
        body := said;
      when 'reminder' then title := 'Daily report reminder'; body := said;
      when 'digest' then title := 'Your morning summary'; body := said;
      when 'follow_up' then title := 'Students to follow up'; body := said;
      when 'doc_expiry' then title := 'A client’s document expires soon'; body := said;
      when 'leave_request' then
        title := who || case when said like 'Cancelled: %' then ' cancelled their leave'
                             else ' asked for leave' end;
        body := regexp_replace(said, '^Cancelled: ', '');
      when 'leave_decision' then
        title := who || case when said like 'Declined: %' then ' declined your leave'
                             else ' approved your leave' end;
        body := regexp_replace(said, '^(Approved|Declined): ', '');
      when 'grid_comment' then title := who || ' commented on a record'; body := said;
      when 'grid_follow' then title := 'A record you follow was changed'; body := said;
      else
        title := 'New in S&A Hub';
        body := coalesce(nullif(task, ''), said);
    end case;
  end if;
  place := case
    when p_kind = 'message' then 'Inbox'
    when p_kind in ('follow_up', 'doc_expiry') then 'Students'
    when p_kind in ('leave_request', 'leave_decision') then 'Leave'
    when p_kind in ('grid_comment', 'grid_follow') then 'Tables'
    when p_kind in ('digest', 'new_device') then ''
    when p_kind in ('assigned', 'reassigned', 'submitted', 'approved', 'returned',
                    'comment', 'mention', 'blocked', 'due_today', 'overdue', 'reminder') then 'Tasks'
    when p_link like 'sahub://chat/%' then 'Inbox'
    when p_link like 'sahub://table/%' then 'Tables'
    else '' end;
  if place <> '' then title := place || ': ' || title; end if;
end $$;
revoke all on function private.notification_words(text, text, text, text, text, text) from public;

-- When a to-do's time is ("2027-01-31T15:00", office time); null for a day
-- alone or something that isn't a time.
create or replace function private.todo_due(p text) returns timestamptz
language plpgsql stable set search_path = '' as $$
begin
  if p !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' then return null; end if;
  return replace(p, 'T', ' ')::timestamp at time zone 'Africa/Nairobi';
exception when others then
  return null;
end $$;
revoke all on function private.todo_due(text) from public;

-- ---- The key ----------------------------------------------------------------

-- Gives this computer's program its key (the one before it, of the same
-- sign-in, stops working). Only for a person's own sign-in.
create or replace function public.agent_enroll(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_key text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  insert into private.notify_agents as a (token_hash, user_id, key_hash)
  values (encode(extensions.digest(p_token, 'sha256'), 'hex'), me,
          encode(extensions.digest(v_key, 'sha256'), 'hex'))
  on conflict (token_hash) do update
    set user_id = excluded.user_id, key_hash = excluded.key_hash,
        made_at = now(), seen_at = null;
  return jsonb_build_object('key', v_key);
end $$;

-- Switched off on this computer.
create or replace function public.agent_remove(p_token text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  delete from private.notify_agents
   where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex')
     and user_id = me;
end $$;

-- ---- What is new ------------------------------------------------------------

-- What to show since [p_after] (the newest notification it knows of; null:
-- only where things are now, so old ones don't all pop up) and, for to-dos
-- with a time, since [p_todos_after].
--   ok: false when the key isn't (or is no longer) good.
--   latest: what to send as p_after next time, whether shown or not.
--   show: [{tag, title, body, link}], at most three, or one that counts them.
--   next_todo: seconds until the next to-do is due, within a day.
create or replace function public.agent_news(
  p_key text, p_after bigint default null, p_todos_after timestamptz default null,
  p_version text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_agent private.notify_agents;
  me bigint;
  v_now timestamptz := now();
  v_latest bigint;
  v_all jsonb := '[]'::jsonb;
  v_show jsonb := '[]'::jsonb;
  v_n int;
  v_due jsonb := '[]'::jsonb;
  v_next int;
  v_from timestamptz;
begin
  select a.* into v_agent from private.notify_agents a
    join private.admin_tokens t on t.token_hash = a.token_hash and t.user_id = a.user_id
    join private.app_users u on u.id = a.user_id and u.active and not u.must_change
   where a.key_hash = encode(extensions.digest(coalesce(p_key, ''), 'sha256'), 'hex')
     and t.expires_at > v_now;
  if v_agent.user_id is null then
    return jsonb_build_object('ok', false);
  end if;
  me := v_agent.user_id;
  if v_agent.seen_at is null or v_agent.seen_at < v_now - interval '5 minutes' then
    update private.notify_agents
       set seen_at = v_now, version = left(coalesce(p_version, ''), 20)
     where token_hash = v_agent.token_hash;
  end if;
  -- Their messages have reached them, as when the app itself asks.
  perform private.chat_reached(me);

  select coalesce(max(n.id), 0) into v_latest
    from public.report_notifications n where n.user_id = me and n.remind_at is null;

  if p_after is not null and v_latest > p_after and not private.in_quiet_hours(me) then
    select coalesce(jsonb_agg(jsonb_build_object('tag', 'n' || x.id,
             'title', left(w.title, 150), 'body', left(w.body, 300),
             'link', 'sahub://notification/' || x.id) order by x.id), '[]'::jsonb)
      into v_all
      from (select n.* from public.report_notifications n
              join private.notification_kinds k on k.kind = n.kind and k.pops_up
              join private.app_users u on u.id = me and not (n.kind = any (u.notify_push_off))
             where n.user_id = me and n.id > p_after and n.id <= v_latest
               and n.read_at is null and n.remind_at is null
               -- A computer that was off for days isn't told old news.
               and n.created_at > v_now - interval '3 days'
               and private.notification_visible(me, n)
             order by n.id desc limit 50) x
      left join private.app_users a on a.id = x.actor_id
      left join public.activity_reports r on r.id = x.report_id
      cross join lateral private.notification_words(x.kind, x.title,
        private.inbox_told(x.kind, x.link, x.body), a.full_name, r.description, x.link) w;
  end if;
  v_n := jsonb_array_length(v_all);
  if v_n > 3 then
    v_show := jsonb_build_array(jsonb_build_object('tag', 'many',
      'title', v_n || ' new notifications',
      'body', (v_all->-1->>'title') || E'\n' || (v_all->-2->>'title') || E'\n' || (v_all->-3->>'title'),
      'link', 'sahub://notifications'));
  else
    v_show := v_all;
  end if;

  -- To-dos with a time (office time), for who has the To-do page. Quiet
  -- hours don't hold them: the person set the time.
  if exists (select 1 from private.app_users
              where id = me and (pages is null or 'todo' = any (pages))) then
    v_from := greatest(coalesce(p_todos_after, v_now), v_now - interval '6 hours');
    with timed as (
      select t.id, t.title, private.todo_due(t.extra->>'due') as due
        from public.todo_items t
       where t.user_id = me and not t.done and not t.deleted
         and not coalesce((t.extra->>'archived')::boolean, false)
         and t.extra->>'due' like '%T%')
    select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'title', d.title) order by d.due)
                      filter (where d.due > v_from and d.due <= v_now), '[]'::jsonb),
           ceil(extract(epoch from min(d.due) filter (where d.due > v_now
                                   and d.due < v_now + interval '1 day') - v_now))::int
      into v_due, v_next from timed d;
    if jsonb_array_length(v_due) > 0 then
      v_show := v_show || jsonb_build_array(jsonb_build_object(
        'tag', 't' || (v_due->0->>'id'),
        'title', 'To-do: it’s time',
        'body', left(v_due->0->>'title', 250)
          || case when jsonb_array_length(v_due) > 1
                  then ', and ' || (jsonb_array_length(v_due) - 1) || ' more' else '' end,
        'link', 'sahub://page/todo'));
    end if;
  end if;

  return jsonb_build_object('ok', true, 'latest', v_latest, 'todos_at', v_now,
                            'show', v_show, 'next_todo', v_next);
end $$;

revoke all on function public.agent_enroll(text) from public;
revoke all on function public.agent_remove(text) from public;
revoke all on function public.agent_news(text, bigint, timestamptz, text) from public;
grant execute on function public.agent_enroll(text) to anon, authenticated;
grant execute on function public.agent_remove(text) to anon, authenticated;
grant execute on function public.agent_news(text, bigint, timestamptz, text) to anon, authenticated;
