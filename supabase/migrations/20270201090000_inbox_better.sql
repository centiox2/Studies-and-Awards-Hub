-- The Inbox, so that it can take WhatsApp's place.
--
-- * Who is writing shows in the list for the conversations of tasks too.
-- * Any of the app's emoji can be a reaction, not only six.
-- * The list says in which groups someone was named with an @.
-- * Search inside one chat, and all of a chat's photos, files and links.
-- * How far a message has got: sent, reached their app, seen.
--
-- Apps from before this go on as they were: what they ask for is answered
-- in the same shape.

-- ---- Reactions ------------------------------------------------------------

-- The emoji of the app's own sheet (lib/widgets/emoji_sheet.dart).
create or replace function private.emoji_ok(p_emoji text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(p_emoji = any (array[
    '😀', '😄', '😂', '🙂', '😉', '😊', '😍', '😘',
    '😎', '🤔', '😅', '😇', '🙃', '😴', '😢', '😭',
    '😮', '😬', '😡', '🥳', '🤝', '👍', '👎', '👌',
    '👏', '🙌', '🙏', '💪', '👋', '✌️', '👀', '🫶',
    '❤️', '🔥', '⭐', '🎉', '✅', '❌', '⚠️', '❓',
    '📌', '📎', '📅', '⏰', '📞', '✈️', '🎓', '💰']), false);
$$;

do $$
declare t record;
begin
  for t in select conrelid::regclass as tab, conname from pg_constraint
            where contype = 'c' and conrelid in ('private.inbox_reactions'::regclass,
                    'private.report_comment_reactions'::regclass) loop
    execute format('alter table %s drop constraint %I', t.tab, t.conname);
  end loop;
end $$;
alter table private.inbox_reactions add constraint inbox_reactions_emoji_check
  check (private.emoji_ok(emoji));
alter table private.report_comment_reactions add constraint report_comment_reactions_emoji_check
  check (private.emoji_ok(emoji));

create or replace function public.inbox_react(p_token text, p_message bigint, p_emoji text, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages := private.inbox_message(p_token, p_message);
begin
  if not private.emoji_ok(p_emoji) then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.inbox_touch(c.chat_id);
  delete from private.inbox_reactions where message_id = c.id and user_id = me and emoji = p_emoji;
  if not found then
    insert into private.inbox_reactions (message_id, user_id, emoji) values (c.id, me, p_emoji);
  end if;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

create or replace function public.report_comment_react(
  p_token text, p_comment bigint, p_emoji text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments;
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  if not private.emoji_ok(p_emoji) then
    raise exception 'bad_emoji' using errcode = '22023';
  end if;
  select * into c from public.report_comments where id = p_comment;
  if c.id is null then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  select * into r from public.activity_reports where id = c.report_id;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if c.kind <> 'comment' then
    raise exception 'not_a_comment' using errcode = '22023';
  end if;
  -- One toggle at a time on a comment, so two at once can't both add.
  perform 1 from public.report_comments where id = c.id for update;
  delete from private.report_comment_reactions
   where comment_id = c.id and user_id = me and emoji = p_emoji;
  if not found then
    insert into private.report_comment_reactions (comment_id, user_id, emoji)
      values (c.id, me, p_emoji)
      on conflict do nothing;
  end if;
  return public.report_comments(p_token, r.id);
end $$;

-- ---- How far a message has got --------------------------------------------

-- The newest message and comment there was when this person's app last asked
-- for its numbers: it asks each minute while it runs and as the bell rings,
-- so what isn't newer has reached them. Never goes back.
create table if not exists private.chat_got (
  user_id bigint primary key references private.app_users (id) on delete cascade,
  inbox bigint not null default 0,
  tasks bigint not null default 0);
alter table private.chat_got enable row level security;
revoke all on private.chat_got from public, anon, authenticated;

create or replace function private.chat_reached(p_user bigint) returns void
language sql security definer set search_path = '' as $$
  insert into private.chat_got as g (user_id, inbox, tasks)
    select p_user, coalesce((select max(id) from private.inbox_messages), 0),
           coalesce((select max(id) from public.report_comments), 0)
    on conflict (user_id) do update
      set inbox = greatest(g.inbox, excluded.inbox), tasks = greatest(g.tasks, excluded.tasks)
    where g.inbox < excluded.inbox or g.tasks < excluded.tasks;
$$;

do $$
begin
  if position('private.chat_reached' in pg_get_functiondef('public.report_badge(text)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_badge(text)', array[array[
      '  return jsonb_build_object(', '  perform private.chat_reached(me);
  return jsonb_build_object(']]);
  end if;
end $$;

-- Who is in a chat, how far each has read, and what has reached them.
create or replace function private.inbox_people(p_chat bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
           'username', u.username, 'upto', m.upto, 'got', greatest(m.upto, g.inbox),
           'manager', m.manager, 'active', u.active)
           order by m.joined_at, u.full_name, u.id), '[]'::jsonb)
    from private.inbox_members m join private.app_users u on u.id = m.user_id
    left join private.chat_got g on g.user_id = m.user_id
   where m.chat_id = p_chat;
$$;

-- The same for a task's conversation.
create or replace function private.task_chat_people(r public.activity_reports) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.user_id, 'name', u.full_name,
           'upto', coalesce(t.upto, 0), 'got', greatest(t.upto, g.tasks, 0))
           order by p.place, p.user_id), '[]'::jsonb)
    from private.task_people(r) p
    join private.app_users u on u.id = p.user_id
    left join private.task_reads t on t.report_id = r.id and t.user_id = p.user_id
    left join private.chat_got g on g.user_id = p.user_id;
$$;

-- How far one's message has got with all the others: 0 sent, 1 it reached
-- them, 2 they've seen it. Those without an account any more don't count,
-- unless nobody else is there. (The app: ChatPerson.others.)
create or replace function private.chat_tick(p_people jsonb, p_me bigint, p_id bigint) returns int
language sql immutable set search_path = '' as $$
  with o as (select (p->>'upto')::bigint as upto, (p->>'got')::bigint as got,
                    coalesce((p->>'active')::boolean, true) as active
               from jsonb_array_elements(p_people) p where (p->>'id')::bigint <> p_me)
  select case when bool_and(upto >= p_id) then 2 when bool_and(got >= p_id) then 1 else 0 end
    from o where active or not exists (select 1 from o where active);
$$;

-- ---- Who is writing -------------------------------------------------------

-- As before, and says when someone starts or stops writing.
create or replace function public.task_chat(p_token text, p_report bigint,
  p_known text default null, p_seen bigint default null, p_typing boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports := private.chat_task(p_token, p_report);
  v_messages jsonb;
  v_stamp text;
  v_seen bigint;
  v_wrote boolean := coalesce((select typing_at > now() - interval '12 seconds'
                                 from private.task_reads where report_id = p_report and user_id = me), false);
begin
  if p_seen is not null then
    -- Not past what there is.
    select coalesce(max(id), 0) into v_seen from public.report_comments
     where report_id = p_report and id <= p_seen;
  end if;
  if v_seen > 0 or p_typing is not null then
    insert into private.task_reads as t (report_id, user_id, upto, typing_at)
      values (p_report, me, coalesce(v_seen, 0), case when p_typing then now() end)
      on conflict (report_id, user_id) do update
        set upto = greatest(t.upto, excluded.upto),
            typing_at = case when p_typing is null then t.typing_at else excluded.typing_at end
      where t.upto < excluded.upto
         or (p_typing is not null and (p_typing or t.typing_at is not null));
  end if;
  -- Started or stopped writing: said once, not with every read.
  if p_typing <> v_wrote then
    perform private.inbox_ring_typing();
  end if;
  v_messages := private.chat_messages(p_token, p_report);
  v_stamp := md5(v_messages::text);
  return jsonb_build_object(
    'stamp', v_stamp,
    'messages', case when v_stamp is distinct from p_known then v_messages end,
    'upto', coalesce((select upto from private.task_reads where report_id = p_report and user_id = me), 0),
    'people', private.task_chat_people(r),
    'typing', coalesce((select jsonb_agg(jsonb_build_object('id', t.user_id, 'name', u.full_name) order by t.typing_at)
                          from private.task_reads t join private.app_users u on u.id = t.user_id
                         where t.report_id = p_report and t.user_id <> me
                           and t.typing_at > now() - interval '12 seconds'), '[]'::jsonb));
end $$;

-- Who is writing now, in the chats this person is in: {chat, names}, and
-- with [p_tasks] in the conversations of their tasks: {task, names}.
drop function if exists public.inbox_typing(text);
create or replace function public.inbox_typing(p_token text, p_tasks boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  o jsonb;
begin
  o := coalesce((select jsonb_agg(jsonb_build_object('chat', z.chat_id, 'names', z.names))
    from (select t.chat_id, jsonb_agg(u.full_name order by t.typing_at) as names
            from private.inbox_members m
            join private.inbox_members t on t.chat_id = m.chat_id and t.user_id <> me
                 and t.typing_at > now() - interval '12 seconds'
            join private.app_users u on u.id = t.user_id
           where m.user_id = me
           group by t.chat_id) z), '[]'::jsonb);
  if p_tasks and exists (select 1 from private.app_users
                          where id = me and (pages is null or 'dailyReports' = any (pages))) then
    o := o || coalesce((select jsonb_agg(jsonb_build_object('task', z.report_id, 'names', z.names))
      from (select t.report_id, jsonb_agg(u.full_name order by t.typing_at) as names
              from private.task_reads t
              join public.activity_reports r on r.id = t.report_id
              join private.app_users u on u.id = t.user_id
             where t.typing_at > now() - interval '12 seconds' and t.user_id <> me
               and private.can_see_task(me, r)
               and exists (select 1 from private.task_people(r) p where p.user_id = me)
             group by t.report_id) z), '[]'::jsonb);
  end if;
  return o;
end $$;

-- ---- Named with an @ ------------------------------------------------------

-- The last message that names them (new to them while it's after [upto]).
alter table private.inbox_members add column if not exists named_id bigint;

create or replace function private.inbox_tell(c private.inbox_messages, p_words text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_name text := (select name from private.inbox_chats where id = c.chat_id);
  v_from text := (select full_name from private.app_users where id = c.user_id);
  m record;
begin
  -- Named with an @: the list says so until they've seen it.
  update private.inbox_members x set named_id = c.id
    from private.app_users u
   where x.chat_id = c.chat_id and u.id = x.user_id and v_name is not null
     and x.user_id is distinct from c.user_id
     and exists (select 1 from regexp_matches(p_words, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') g(a)
                  where lower(g.a[1]) = u.username);
  for m in
    select x.user_id, 'chat:' || c.chat_id || ':' || x.user_id as once
      from private.inbox_members x join private.app_users u on u.id = x.user_id and u.active
     where x.chat_id = c.chat_id and x.user_id is distinct from c.user_id
       and (not x.muted or (v_name is not null and exists (
             select 1 from regexp_matches(p_words, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') g(a)
              where lower(g.a[1]) = u.username)))
  loop
    delete from public.report_notifications where dedupe = m.once;
    perform private.notify_open(m.user_id, 'message', c.user_id,
      v_from || coalesce(' · ' || v_name, ''), '', 'sahub://chat/' || c.chat_id || '/' || c.id, m.once);
  end loop;
end $$;

create or replace function public.inbox_list(p_token text, p_known text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
  v_tasks boolean;
  o jsonb;
  v_stamp text;
begin
  select pages is null or 'dailyReports' = any (pages) into v_tasks
    from private.app_users where id = me;
  o := jsonb_build_object('chats', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name,
               'people', (select jsonb_agg(p - array['upto', 'got']) from jsonb_array_elements(w.people) p),
               'manager', m.manager, 'pinned', m.pinned, 'muted', m.muted, 'archived', m.archived,
               'marked', m.marked, 'named', coalesce(m.named_id > m.upto, false), 'unread', private.inbox_unread(m), 'closed', private.inbox_closed(c.id),
               'at', coalesce(l.created_at, c.created_at),
               'last', case when l.id is not null then jsonb_build_object('id', l.id, 'user_id', l.user_id,
                 'user_name', (select full_name from private.app_users where id = l.user_id),
                 'kind', l.kind, 'words', private.inbox_words(l.whole, k), 'at', l.created_at,
                 'got', w.tick >= 1, 'seen', w.tick = 2) end)
               order by coalesce(l.created_at, c.created_at) desc, c.id desc)
        from private.inbox_members m join private.inbox_chats c on c.id = m.chat_id
        left join lateral (select x.*, x as whole from private.inbox_messages x
               where x.chat_id = c.id and x.id > m.after_id order by x.id desc limit 1) l on true
        cross join lateral (select z.people, case when l.user_id = me
                      then private.chat_tick(z.people, me, l.id) end as tick
               from (select private.inbox_people(c.id) as people) z) w
       -- One between two people that nothing was written in is only there
       -- while it's open.
       where m.user_id = me and (c.name is not null or l.id is not null)), '[]'::jsonb),
    'tasks', case when v_tasks then coalesce((
      select jsonb_agg(z.j order by z.at desc, z.id desc) from (
        select r.id, l.created_at as at, jsonb_build_object('id', r.id, 'title', r.description,
                 'at', l.created_at, 'unread', (
                    -- (Not those from before the app kept who has seen what.)
                    select count(*) from public.report_comments x
                     where x.report_id = r.id and x.kind = 'comment' and x.deleted_at is null
                       and x.user_id is distinct from me and x.id > coalesce(s.upto, 0)
                       and x.created_at > now() - interval '30 days'),
                 'last', jsonb_build_object('id', l.id, 'user_id', l.user_id, 'kind', l.kind,
                    'user_name', (select full_name from private.app_users where id = l.user_id),
                    'words', case when l.deleted_at is not null then 'This message was deleted'
                                  else left(private.comment_words(l.whole), 300) end, 'at', l.created_at,
                    'got', w.tick >= 1, 'seen', w.tick = 2)) as j
          from public.activity_reports r
          join lateral (select x.*, x as whole from public.report_comments x
                 where x.report_id = r.id and x.kind = 'comment' order by x.id desc limit 1) l on true
          left join private.task_reads s on s.report_id = r.id and s.user_id = me
          -- (Only one's own messages have ticks.)
          left join lateral (select private.chat_tick(private.task_chat_people(r), me, l.id) as tick
                 where l.user_id = me and l.deleted_at is null) w on true
         where private.can_see_task(me, r)
           and exists (select 1 from private.task_people(r) p where p.user_id = me)
         order by l.created_at desc, r.id desc limit 100) z), '[]'::jsonb) else '[]'::jsonb end);
  v_stamp := md5(o::text);
  return case when v_stamp = p_known then '{}'::jsonb else o end || jsonb_build_object('stamp', v_stamp);
end $$;

-- ---- Inside one chat ------------------------------------------------------

-- As before; with [p_chat] only in that one.
drop function if exists public.inbox_search(text, text);
create or replace function public.inbox_search(p_token text, p_words text, p_chat bigint default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
  q text := lower(trim(left(coalesce(p_words, ''), 100)));
begin
  if length(q) < 2 then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('chat', z.chat_id, 'id', z.id, 'at', z.created_at,
             'user_id', z.user_id, 'user_name', (select full_name from private.app_users where id = z.user_id),
             'words', z.words) order by z.id desc)
      from (select y.* from (
              select c.id, c.chat_id, c.user_id, c.created_at, private.inbox_words(c, k) as words,
                     private.inbox_open(c.body, k) as body
                from private.inbox_messages c
                join private.inbox_members m on m.chat_id = c.chat_id and m.user_id = me and c.id > m.after_id
               where (p_chat is null or c.chat_id = p_chat) and c.kind = 'comment' and c.deleted_at is null
               order by c.id desc limit 5000) y
             where position(q in lower(y.body)) > 0 or position(q in lower(y.words)) > 0
             order by y.id desc limit case when p_chat is null then 40 else 100 end) z), '[]'::jsonb);
end $$;

-- A chat's photos and files (not its voice messages), and its links, the
-- newest first: 200 and 100 at most, links from its newest 3000 messages.
create or replace function public.inbox_things(p_token text, p_chat bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
begin
  return jsonb_build_object(
    'files', coalesce((select jsonb_agg(private.inbox_file_json(f, k)
                || jsonb_build_object('message', f.message_id, 'user_name', u.full_name) order by f.id desc)
        from (select x.* from private.inbox_files x
               where x.chat_id = p_chat and x.message_id > m.after_id and x.voice_ms is null
               order by x.id desc limit 200) f
        left join private.app_users u on u.id = f.user_id), '[]'::jsonb),
    'links', coalesce((select jsonb_agg(jsonb_build_object('message', z.id, 'at', z.created_at, 'url', z.url,
                'title', coalesce(z.page->>'title', ''), 'user_id', z.user_id, 'user_name', u.full_name) order by z.id desc)
        from (select y.* from (
                select c.id, c.created_at, c.user_id, private.first_link(private.inbox_open(c.body, k)) as url,
                       nullif(private.inbox_open(c.page, k), '')::jsonb as page
                  from (select x.* from private.inbox_messages x
                         where x.chat_id = p_chat and x.id > m.after_id and x.kind = 'comment'
                           and x.deleted_at is null order by x.id desc limit 3000) c) y
               where y.url is not null order by y.id desc limit 100) z
        left join private.app_users u on u.id = z.user_id), '[]'::jsonb));
end $$;

-- ---- Who may call what ----------------------------------------------------

revoke all on function private.chat_reached(bigint), private.inbox_people(bigint),
  private.task_chat_people(public.activity_reports), private.chat_tick(jsonb, bigint, bigint),
  private.emoji_ok(text), private.inbox_tell(private.inbox_messages, text),
  public.inbox_react(text, bigint, text, int), public.report_comment_react(text, bigint, text),
  public.task_chat(text, bigint, text, bigint, boolean), public.inbox_typing(text, boolean),
  public.inbox_list(text, text), public.inbox_search(text, text, bigint), public.inbox_things(text, bigint)
  from public, anon, authenticated;
grant execute on function public.inbox_react(text, bigint, text, int),
  public.report_comment_react(text, bigint, text),
  public.task_chat(text, bigint, text, bigint, boolean), public.inbox_typing(text, boolean),
  public.inbox_list(text, text), public.inbox_search(text, text, bigint), public.inbox_things(text, bigint)
  to anon, authenticated;
