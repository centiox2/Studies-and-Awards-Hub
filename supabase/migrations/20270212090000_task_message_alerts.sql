-- Messages on a task reach people, as a chat of the Inbox does:
--
-- * They pop up on phones and computers (they only waited under the bell).
--   Each person can switch that off (Settings › Notifications).
-- * Someone on the task who is named with an @ is told they were named;
--   they only got the quiet "commented" one.
-- * Everyone on the task hears of it, its reviewers too.
-- * A conversation that was read is read under the bell as well, and so is
--   everything about a task once it's opened (public.report_task_opened).
-- * public.report_badge counts what is unread of each task ('tasks').
-- * A new notification rings the apps that are open (public.inbox_ping), so
--   Windows shows it at once, not up to two minutes later.
-- Changes no data but what it says. Safe to run again.

update private.notification_kinds
   set pops_up = true, label = 'Messages on your tasks',
       hint = 'From anyone on the task'
 where kind = 'comment';

-- ---- Who hears of a message -------------------------------------------------

create or replace function private.chat_tell(c public.report_comments, p_names boolean, p_was text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  r public.activity_reports;
  v_words text := private.comment_words(c);
  v_named bigint[] := '{}';
  m record;
begin
  select * into r from public.activity_reports where id = c.report_id;
  -- Named with an @ (edited: those not named before), unless they've
  -- switched that off: then it's a message like any other.
  if p_names then
    select coalesce(array_agg(distinct au.id), '{}') into v_named
      from regexp_matches(c.body, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
       and not ('mention' = any (au.notify_off))
     where not exists (select 1 from regexp_matches(coalesce(p_was, ''),
                         '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') o(g)
                        where lower(o.g[1]) = lower(x.g[1]));
  end if;
  for m in
    select distinct x.id from (
        select unnest(v_named) as id
        union all select p.user_id from private.task_people(r) p where p_was is null
        union all select r.reviewed_by where p_was is null
        union all select p.user_id from public.report_comments p
                   where p.id = c.parent_id and p_was is null) x
     where x.id is not null
  loop
    if private.can_see_task(m.id, r) then
      perform private.notify(m.id, case when m.id = any (v_named) then 'mention' else 'comment' end,
        r.id, c.user_id, v_words);
    end if;
  end loop;
end $$;

-- ---- Read here, read under the bell -----------------------------------------

do $$ begin
  if position('notify_talk_read' in pg_get_functiondef(
       'public.task_chat(text, bigint, text, bigint, boolean)'::regprocedure)) = 0 then
    perform private.patch_function('public.task_chat(text, bigint, text, bigint, boolean)'::regprocedure,
      array[array['v_messages := private.chat_messages(p_token, p_report);',
        'if v_seen > 0 then
    perform private.notify_talk_read(me, p_report, v_seen);
  end if;
  v_messages := private.chat_messages(p_token, p_report);']]);
  end if;
end $$;

-- What [p_user] was told of messages on a task, up to the one they've seen.
create or replace function private.notify_talk_read(p_user bigint, p_report bigint, p_upto bigint)
returns void language sql security definer set search_path = '' as $$
  update public.report_notifications n set read_at = now()
   where n.user_id = p_user and n.report_id = p_report and n.kind in ('comment', 'mention')
     and n.read_at is null and n.remind_at is null
     and n.created_at <= (select greatest(c.created_at, c.edited_at)
                            from public.report_comments c where c.id = p_upto);
$$;

-- The person opened a task: nothing about it is new any more (what they put
-- off until later still comes). Returns how many there were.
create or replace function public.report_task_opened(p_token text, p_report bigint)
returns int language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  n int;
begin
  update public.report_notifications set read_at = now()
   where user_id = me and report_id = p_report and read_at is null and remind_at is null;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.report_task_opened(text, bigint) from public;
grant execute on function public.report_task_opened(text, bigint) to anon, authenticated;

-- ---- The number on each task ------------------------------------------------

do $$ begin
  if position('''tasks''' in pg_get_functiondef('public.report_badge(text)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_badge(text)'::regprocedure,
      array[array['''inbox'', private.inbox_waiting(me),',
        '''inbox'', private.inbox_waiting(me),
    -- Of the unread ones, how many are about each task.
    ''tasks'', coalesce((select jsonb_object_agg(x.report_id, x.n) from (
        select n.report_id, count(*) as n from public.report_notifications n
         where n.user_id = me and n.report_id is not null
           and n.read_at is null and n.remind_at is null
           and private.notification_visible(me, n)
         group by n.report_id) x), ''{}''::jsonb),']]);
  end if;
end $$;
create index if not exists report_notifications_unread_idx
  on public.report_notifications (user_id, report_id) where read_at is null;

-- ---- At once on computers ---------------------------------------------------

-- Once for whatever is told in one go. (A message in the Inbox rings by
-- itself. The bell says only that something is new, not what or whose.)
create or replace function private.notify_ring()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if current_setting('sahub.rung', true) is distinct from pg_current_xact_id()::text
     and exists (select 1 from new_rows where kind <> 'message') then
    perform set_config('sahub.rung', pg_current_xact_id()::text, true);
    perform private.inbox_ring();
  end if;
  return null;
exception when others then
  -- Ringing is extra: never stop the notification being saved.
  return null;
end $$;
drop trigger if exists report_notifications_ring on public.report_notifications;
create trigger report_notifications_ring
  after insert on public.report_notifications
  referencing new table as new_rows
  for each statement execute function private.notify_ring();

revoke all on function private.notify_ring(), private.notify_talk_read(bigint, bigint, bigint),
  private.chat_tell(public.report_comments, boolean, text)
  from public, anon, authenticated;
