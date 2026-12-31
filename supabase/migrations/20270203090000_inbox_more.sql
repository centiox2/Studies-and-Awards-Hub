-- The Inbox, round two (docs/inbox.md):
--
-- * a message kept at the top of a chat, stars, polls, messages sent later;
-- * a group's picture and what it's about;
-- * office announcements: a chat everyone is in and only admins write in;
-- * when someone last had the app in front (they can hide it), and what
--   they're doing now ("With a client until 3 pm");
-- * how much room the files take, and clearing the old ones.
--
-- As before only the people in a chat read it, and what's written is stored
-- encrypted. Apps from before this go on working: they show a poll as its
-- question. Safe to run again.

-- ---- What's kept ----------------------------------------------------------

alter table private.inbox_chats
  add column if not exists office boolean not null default false,
  -- The message at the top, and who put it there.
  add column if not exists pin_id bigint,
  add column if not exists pin_by bigint references private.app_users (id) on delete set null,
  -- Encrypted: what a group is about, and its picture (a small square).
  add column if not exists about bytea,
  add column if not exists picture bytea,
  -- Goes up with each new picture: apps keep the one they have.
  add column if not exists picture_no int not null default 0;
create unique index if not exists inbox_chats_office on private.inbox_chats (office) where office;
create index if not exists inbox_chats_pin_by on private.inbox_chats (pin_by);

-- Encrypted json: {options: [...], many: bool}.
alter table private.inbox_messages
  add column if not exists poll bytea,
  add column if not exists poll_closed boolean not null default false;

create table if not exists private.inbox_votes (
  message_id bigint not null references private.inbox_messages (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  choice smallint not null,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id, choice));
create index if not exists inbox_votes_user on private.inbox_votes (user_id);

create table if not exists private.inbox_stars (
  user_id bigint not null references private.app_users (id) on delete cascade,
  message_id bigint not null references private.inbox_messages (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, message_id));
create index if not exists inbox_stars_message on private.inbox_stars (message_id);

create table if not exists private.inbox_later (
  id bigint generated always as identity primary key,
  chat_id bigint not null references private.inbox_chats (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  body bytea,
  card bytea,
  parent_id bigint,
  sent_key text,
  send_at timestamptz not null,
  -- Why it couldn't go (null: it waits).
  problem text,
  created_at timestamptz not null default now());
create index if not exists inbox_later_due on private.inbox_later (send_at) where problem is null;
create index if not exists inbox_later_chat on private.inbox_later (chat_id, user_id);
create index if not exists inbox_later_user on private.inbox_later (user_id);
create unique index if not exists inbox_later_once on private.inbox_later (user_id, sent_key)
  where sent_key is not null;

-- A file of a message that waits; and one whose data was cleared to make
-- room (its name and size stay in the message).
alter table private.inbox_files
  add column if not exists later_id bigint references private.inbox_later (id) on delete cascade;
alter table private.inbox_files alter column data drop not null;
create index if not exists inbox_files_later on private.inbox_files (later_id) where later_id is not null;

create table if not exists private.inbox_presence (
  user_id bigint primary key references private.app_users (id) on delete cascade,
  -- When they last had the app in front.
  seen_at timestamptz,
  hide_seen boolean not null default false,
  status text not null default '' check (length(status) <= 60),
  status_until timestamptz);

alter table private.inbox_votes enable row level security;
alter table private.inbox_stars enable row level security;
alter table private.inbox_later enable row level security;
alter table private.inbox_presence enable row level security;
revoke all on private.inbox_votes, private.inbox_stars, private.inbox_later, private.inbox_presence
  from public, anon, authenticated;

-- ---- Who and what ---------------------------------------------------------

-- As before; in the office's announcements the admins are the managers,
-- whoever they are today.
create or replace function private.inbox_me(p_token text, p_chat bigint)
returns private.inbox_members language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  m private.inbox_members;
begin
  select * into m from private.inbox_members where chat_id = p_chat and user_id = me;
  if m.chat_id is null then
    raise exception 'unknown_chat' using errcode = '22023';
  end if;
  if exists (select 1 from private.inbox_chats where id = p_chat and office) then
    m.manager := exists (select 1 from private.app_users where id = me and role = 'admin');
  end if;
  return m;
end $$;

-- Whether this person may write in a chat they're in.
create or replace function private.inbox_may_write(p_chat bigint, p_user bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from private.inbox_chats where id = p_chat and office)
      or exists (select 1 from private.app_users where id = p_user and role = 'admin' and active);
$$;

-- What someone is doing now, while it lasts (null: nothing said).
create or replace function private.inbox_status(p_user bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('text', status, 'until', status_until) from private.inbox_presence
   where user_id = p_user and status <> '' and (status_until is null or status_until > now());
$$;

create or replace function private.inbox_people(p_chat bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
           'username', u.username, 'upto', m.upto, 'got', greatest(m.upto, g.inbox),
           'manager', case when c.office then u.role = 'admin' else m.manager end,
           'active', u.active, 'status', private.inbox_status(u.id))
           order by m.joined_at, u.full_name, u.id), '[]'::jsonb)
    from private.inbox_members m join private.app_users u on u.id = m.user_id
    join private.inbox_chats c on c.id = m.chat_id
    left join private.chat_got g on g.user_id = m.user_id
   where m.chat_id = p_chat;
$$;

create or replace function public.inbox_staff(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
            'username', u.username, 'status', private.inbox_status(u.id)) order by lower(u.full_name), u.id)
          from private.app_users u where u.active and u.id <> me), '[]'::jsonb);
end $$;

-- ---- What a message says --------------------------------------------------

create or replace function private.inbox_words(c private.inbox_messages, p_key text)
returns text language sql stable security definer set search_path = '' as $$
  select case when c.deleted_at is not null then 'This message was deleted' else
    left(concat_ws(' ', (
      select string_agg(case when f.voice_ms is not null
                               then '🎤 Voice message (' || private.clock_text(f.voice_ms) || ')'
                             when f.mime like 'image/%' then '📷 Photo'
                             else '📎 ' || private.inbox_open(f.name, p_key) end, ', ' order by f.id)
        from private.inbox_files f where f.message_id = c.id),
      nullif(private.inbox_card_word(private.inbox_open(c.card, p_key)), ''),
      case when c.poll is not null then '📊 Poll:' end,
      nullif(private.inbox_open(c.body, p_key), '')), 300) end;
$$;

-- (The data was cleared to make room: 'gone'.)
create or replace function private.inbox_file_json(f private.inbox_files, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', f.id, 'report_id', f.chat_id, 'user_id', f.user_id,
    'name', private.inbox_open(f.name, p_key), 'mime', f.mime, 'size', f.size,
    'created_at', f.created_at, 'drive', false, 'linked', false,
    'voice_ms', f.voice_ms, 'wave', to_jsonb(f.wave), 'gone', f.data is null);
$$;

-- A poll with who chose what: {options: [{text, user_ids, names}], many, closed}.
create or replace function private.inbox_poll_json(c private.inbox_messages, p_key text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if c.poll is null or c.deleted_at is not null then return null; end if;
  v := private.inbox_open(c.poll, p_key)::jsonb;
  return jsonb_build_object('many', v->'many', 'closed', c.poll_closed, 'options', (
    select jsonb_agg(jsonb_build_object('text', o.t,
             'user_ids', coalesce(w.ids, '[]'::jsonb), 'names', coalesce(w.names, '[]'::jsonb)) order by o.n)
      from jsonb_array_elements_text(v->'options') with ordinality o(t, n)
      left join lateral (select jsonb_agg(x.user_id order by x.created_at, x.user_id) as ids,
                                jsonb_agg(u.full_name order by x.created_at, x.user_id) as names
                           from private.inbox_votes x join private.app_users u on u.id = x.user_id
                          where x.message_id = c.id and x.choice = o.n - 1) w on true));
end $$;

create or replace function private.inbox_messages_json(p_token text, m private.inbox_members, p_count int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  k text := private.inbox_key();
begin
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', c.id, 'body', private.inbox_open(c.body, k), 'kind', c.kind,
      'created_at', c.created_at, 'user_id', c.user_id,
      'user_name', coalesce(u.full_name, 'Someone who left'), 'parent_id', c.parent_id,
      'edited_at', c.edited_at, 'deleted', c.deleted_at is not null, 'deleted_by', c.deleted_by,
      'forwarded', c.forwarded,
      'starred', exists (select 1 from private.inbox_stars s where s.user_id = m.user_id and s.message_id = c.id),
      'poll', private.inbox_poll_json(c.whole, k),
      'card', case when c.card is not null then private.inbox_card(p_token, private.inbox_open(c.card, k)) end,
      'reactions', coalesce((
        select jsonb_agg(jsonb_build_object('emoji', x.emoji, 'user_ids', x.ids, 'names', x.names)
                 order by array_position(array['👍', '✅', '👀', '🎉', '❤️', '🙏'], x.emoji))
          from (select r.emoji, jsonb_agg(r.user_id order by r.created_at, r.user_id) ids,
                       jsonb_agg(coalesce(w.full_name, '') order by r.created_at, r.user_id) names
                  from private.inbox_reactions r left join private.app_users w on w.id = r.user_id
                 where r.message_id = c.id group by r.emoji) x), '[]'::jsonb),
      'files', coalesce((select jsonb_agg(private.inbox_file_json(f, k) order by f.id)
                           from private.inbox_files f where f.message_id = c.id), '[]'::jsonb),
      'link', case when c.page is not null then
                nullif(private.inbox_open(c.page, k)::jsonb, '{}'::jsonb)
                || jsonb_build_object('image', c.page_image is not null) end)
      order by c.id)
    from (select x.*, x as whole from private.inbox_messages x
           where x.chat_id = m.chat_id and x.id > m.after_id
           order by x.id desc limit p_count) c
    left join private.app_users u on u.id = c.user_id), '[]'::jsonb);
end $$;

-- ---- A chat ---------------------------------------------------------------

create or replace function public.inbox_chat(p_token text, p_chat bigint, p_known text default null,
  p_seen bigint default null, p_typing boolean default null, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  v_manager boolean := m.manager;
  c private.inbox_chats;
  n int := least(greatest(coalesce(p_count, 60), 20), 2000);
  k text;
  v_seen bigint;
  v_stamp text;
  v_wrote boolean := coalesce(m.typing_at > now() - interval '12 seconds', false);
begin
  if p_seen is not null then
    select max(id) into v_seen from private.inbox_messages where chat_id = p_chat and id <= p_seen;
  end if;
  if v_seen > m.upto or (p_seen is not null and m.marked)
     or p_typing or (not p_typing and m.typing_at is not null) then
    update private.inbox_members
       set upto = greatest(upto, coalesce(v_seen, 0)), marked = marked and p_seen is null,
           typing_at = case when p_typing is null then typing_at when p_typing then now() end
     where chat_id = p_chat and user_id = m.user_id returning * into m;
  end if;
  -- Started or stopped writing: said once, not with every read.
  if p_typing is distinct from null and p_typing <> v_wrote then
    perform private.inbox_ring_typing();
  end if;
  if p_seen is not null then
    delete from public.report_notifications n
     where n.dedupe = 'chat:' || p_chat || ':' || m.user_id
       and substring(n.link from '([0-9]+)$')::bigint <= m.upto;
  end if;
  select * into c from private.inbox_chats where id = p_chat;
  k := private.inbox_key();
  -- What's shared may have changed though the messages haven't, and the
  -- stars are each person's own.
  v_stamp := md5(concat_ws('/', c.rev, n, m.after_id, (
    select string_agg(private.inbox_card(p_token, private.inbox_open(x.card, k))::text, '' order by x.id)
      from (select y.id, y.card from private.inbox_messages y
             where y.chat_id = p_chat and y.id > m.after_id order by y.id desc limit n) x
     where x.card is not null), (
    select 's' || string_agg(s.message_id::text, ',' order by s.message_id)
      from private.inbox_stars s join private.inbox_messages x on x.id = s.message_id
     where s.user_id = m.user_id and x.chat_id = p_chat)));
  return jsonb_build_object(
    'stamp', v_stamp,
    'messages', case when v_stamp is distinct from p_known
                     then private.inbox_messages_json(p_token, m, n) end,
    'more', (select count(*) from (select 1 from private.inbox_messages x
               where x.chat_id = p_chat and x.id > m.after_id limit n + 1) z) > n,
    'upto', m.upto,
    'people', private.inbox_people(p_chat),
    'typing', coalesce((select jsonb_agg(jsonb_build_object('id', t.user_id, 'name', u.full_name) order by t.typing_at)
                          from private.inbox_members t join private.app_users u on u.id = t.user_id
                         where t.chat_id = p_chat and t.user_id <> m.user_id
                           and t.typing_at > now() - interval '12 seconds'), '[]'::jsonb),
    'chat', jsonb_build_object('id', c.id, 'name', c.name, 'manager', v_manager, 'muted', m.muted,
      'pinned', m.pinned, 'archived', m.archived, 'created_at', c.created_at,
      'closed', private.inbox_closed(p_chat),
      'office', c.office, 'write', private.inbox_may_write(p_chat, m.user_id),
      'about', private.inbox_open(c.about, k),
      'picture', case when c.picture is not null then c.picture_no end,
      'later', (select count(*) from private.inbox_later l where l.chat_id = p_chat and l.user_id = m.user_id),
      -- (One from before they were added isn't theirs.)
      'pin', (select jsonb_build_object('id', x.id, 'user_id', x.user_id,
                 'user_name', coalesce(u.full_name, 'Someone who left'), 'words', private.inbox_words(x, k))
                from private.inbox_messages x left join private.app_users u on u.id = x.user_id
               where x.id = c.pin_id and x.id > m.after_id and x.deleted_at is null),
      -- Between two people: when the other was last here. Whoever hides
      -- theirs doesn't see it of others either.
      'seen_at', (select p.seen_at from private.inbox_presence p
                   where p.user_id = case when c.one_id = m.user_id then c.two_id else c.one_id end
                     and not p.hide_seen
                     and not exists (select 1 from private.inbox_presence o
                                      where o.user_id = m.user_id and o.hide_seen))));
end $$;

create or replace function public.inbox_list(p_token text, p_known text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
  v_admin boolean;
  v_tasks boolean;
  o jsonb;
  v_stamp text;
begin
  select pages is null or 'dailyReports' = any (pages), role = 'admin' into v_tasks, v_admin
    from private.app_users where id = me;
  o := jsonb_build_object('chats', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name,
               'people', (select jsonb_agg(p - array['upto', 'got']) from jsonb_array_elements(w.people) p),
               'manager', case when c.office then v_admin else m.manager end,
               'pinned', m.pinned, 'muted', m.muted, 'archived', m.archived,
               'marked', m.marked, 'named', coalesce(m.named_id > m.upto, false),
               'unread', private.inbox_unread(m), 'closed', private.inbox_closed(c.id),
               'office', c.office, 'picture', case when c.picture is not null then c.picture_no end,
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

-- ---- Writing --------------------------------------------------------------

-- Puts a message in a chat, for someone who may write there: the words, a
-- card, files already online, a poll. Nothing comes back for one that is
-- there already (sent again because the answer got lost).
create or replace function private.inbox_post(p_chat bigint, p_user bigint, p_body text,
  p_card text default null, p_parent bigint default null, p_files bigint[] default '{}',
  p_key text default null, p_poll jsonb default null)
returns private.inbox_messages language plpgsql security definer set search_path = '' as $$
declare
  k text := private.inbox_key();
  c private.inbox_messages;
  v_n int;
begin
  perform private.inbox_touch(p_chat, true);
  insert into private.inbox_messages (chat_id, user_id, body, card, parent_id, sent_key, poll)
    values (p_chat, p_user, private.inbox_seal(p_body, k), private.inbox_seal(p_card, k), p_parent,
            nullif(left(p_key, 64), ''), private.inbox_seal(p_poll::text, k))
    on conflict (user_id, sent_key) where sent_key is not null do nothing
    returning * into c;
  if c.id is null then return c; end if;
  update private.inbox_files set message_id = c.id, later_id = null
   where id = any (p_files) and chat_id = p_chat and user_id = p_user and message_id is null;
  get diagnostics v_n = row_count;
  if v_n <> cardinality(p_files) then
    raise exception 'unknown_file' using errcode = '22023';
  end if;
  -- Back from the archive with something new, unless it's muted.
  update private.inbox_members set archived = false
   where chat_id = p_chat and archived and (not muted or user_id = p_user);
  perform private.inbox_tell(c, p_body);
  perform private.inbox_ring();
  return c;
end $$;

-- Refuses a message that can't go; the files of it, each once.
create or replace function private.inbox_check(p_token text, m private.inbox_members, p_body text,
  p_card text, p_reply bigint, p_files bigint[])
returns bigint[] language plpgsql security definer set search_path = '' as $$
declare
  v_files bigint[] := coalesce((select array_agg(distinct x) from unnest(p_files) x where x is not null), '{}');
begin
  if private.inbox_closed(m.chat_id) then
    raise exception 'person_left' using errcode = '22023';
  end if;
  if not private.inbox_may_write(m.chat_id, m.user_id) then
    raise exception 'admins_write' using errcode = '42501';
  end if;
  if length(p_body) > 4000 then
    raise exception 'comment_too_long' using errcode = '22023';
  end if;
  if length(p_body) = 0 and cardinality(v_files) = 0 and p_card is null then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if cardinality(v_files) > 10 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  -- Only what one may see oneself.
  if p_card is not null and (not private.inbox_link_ok(p_card)
       or not (private.inbox_card(p_token, p_card)->>'ok')::boolean) then
    raise exception 'bad_card' using errcode = '22023';
  end if;
  if p_reply is not null and not exists (select 1 from private.inbox_messages
       where id = p_reply and chat_id = m.chat_id and id > m.after_id and kind = 'comment') then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  return v_files;
end $$;

create or replace function public.inbox_send(p_token text, p_chat bigint, p_body text,
  p_reply bigint default null, p_files bigint[] default null, p_key text default null,
  p_card text default null, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  v_body text := trim(coalesce(p_body, ''));
  v_card text := nullif(trim(coalesce(p_card, '')), '');
  c private.inbox_messages;
begin
  c := private.inbox_post(p_chat, m.user_id, v_body, v_card, p_reply,
         private.inbox_check(p_token, m, v_body, v_card, p_reply, p_files), p_key);
  return public.inbox_chat(p_token, p_chat, null, c.id, false, p_count);
end $$;

-- ---- Sent later -----------------------------------------------------------

-- What this person has waiting in a chat, the first to go first.
create or replace function public.inbox_later(p_token text, p_chat bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.send_at, 'problem', l.problem,
      'body', private.inbox_open(l.body, k), 'reply', l.parent_id,
      'card', case when l.card is not null then private.inbox_card(p_token, private.inbox_open(l.card, k)) end,
      'files', coalesce((select jsonb_agg(private.inbox_file_json(f, k) order by f.id)
                           from private.inbox_files f where f.later_id = l.id), '[]'::jsonb))
      order by l.send_at, l.id)
    from private.inbox_later l where l.chat_id = p_chat and l.user_id = m.user_id), '[]'::jsonb);
end $$;

create or replace function public.inbox_later_add(p_token text, p_chat bigint, p_body text, p_at timestamptz,
  p_reply bigint default null, p_files bigint[] default null, p_key text default null, p_card text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
  v_body text := trim(coalesce(p_body, ''));
  v_card text := nullif(trim(coalesce(p_card, '')), '');
  v_files bigint[];
  v_id bigint;
  v_n int;
begin
  v_files := private.inbox_check(p_token, m, v_body, v_card, p_reply, p_files);
  if p_at is null or p_at < now() - interval '2 minutes' or p_at > now() + interval '1 year' then
    raise exception 'bad_time' using errcode = '22023';
  end if;
  -- It went already, and only the answer got lost.
  if exists (select 1 from private.inbox_messages where user_id = m.user_id and sent_key = left(p_key, 64)) then
    return public.inbox_later(p_token, p_chat);
  end if;
  if (select count(*) from private.inbox_later
       where user_id = m.user_id and sent_key is distinct from left(p_key, 64)) >= 50 then
    raise exception 'too_many_later' using errcode = '22023';
  end if;
  insert into private.inbox_later (chat_id, user_id, body, card, parent_id, sent_key, send_at)
    values (p_chat, m.user_id, private.inbox_seal(v_body, k), private.inbox_seal(v_card, k), p_reply,
            nullif(left(p_key, 64), ''), p_at)
    -- Asked again because the answer got lost, perhaps after a change.
    on conflict (user_id, sent_key) where sent_key is not null
      do update set body = excluded.body, card = excluded.card, parent_id = excluded.parent_id,
                    send_at = excluded.send_at
    returning id into v_id;
  delete from private.inbox_files where later_id = v_id and id <> all (v_files);
  update private.inbox_files set later_id = v_id
   where id = any (v_files) and chat_id = p_chat and user_id = m.user_id
     and message_id is null and (later_id is null or later_id = v_id);
  get diagnostics v_n = row_count;
  if v_n <> cardinality(v_files) then
    raise exception 'unknown_file' using errcode = '22023';
  end if;
  return public.inbox_later(p_token, p_chat);
end $$;

-- Changes one that waits: 'now' (it goes at once), 'at' (another time),
-- 'drop' (it never goes; its files are deleted).
create or replace function public.inbox_later_change(p_token text, p_later bigint, p_what text,
  p_at timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  l private.inbox_later;
begin
  select * into l from private.inbox_later where id = p_later and user_id = me for update;
  if l.id is null then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  if p_what = 'drop' then
    delete from private.inbox_later where id = l.id;
  elsif p_what = 'now' then
    perform private.inbox_me(p_token, l.chat_id);
    if private.inbox_closed(l.chat_id) then
      raise exception 'person_left' using errcode = '22023';
    end if;
    if not private.inbox_may_write(l.chat_id, me) then
      raise exception 'admins_write' using errcode = '42501';
    end if;
    perform private.inbox_later_post(l);
  elsif p_what = 'at' then
    if p_at is null or p_at < now() - interval '2 minutes' or p_at > now() + interval '1 year' then
      raise exception 'bad_time' using errcode = '22023';
    end if;
    update private.inbox_later set send_at = p_at, problem = null where id = l.id;
  else
    raise exception 'bad_value' using errcode = '22023';
  end if;
  return public.inbox_later(p_token, l.chat_id);
end $$;

create or replace function private.inbox_later_post(l private.inbox_later) returns void
language plpgsql security definer set search_path = '' as $$
declare k text := private.inbox_key();
begin
  perform private.inbox_post(l.chat_id, l.user_id, private.inbox_open(l.body, k),
    nullif(private.inbox_open(l.card, k), ''), l.parent_id,
    coalesce((select array_agg(f.id) from private.inbox_files f where f.later_id = l.id), '{}'), l.sent_key);
  delete from private.inbox_later where id = l.id;
end $$;

-- Each minute: those whose time has come. One that can't go stays with its
-- writer, and says why.
create or replace function private.inbox_later_run() returns int
language plpgsql security definer set search_path = '' as $$
declare
  l private.inbox_later;
  v_problem text;
  n int := 0;
begin
  for l in select * from private.inbox_later where problem is null and send_at <= now()
            order by send_at, id limit 100 for update skip locked
  loop
    -- No longer in the chat: they couldn't open it to see why.
    if not exists (select 1 from private.inbox_members where chat_id = l.chat_id and user_id = l.user_id) then
      delete from private.inbox_later where id = l.id;
      continue;
    end if;
    v_problem := case
      when not exists (select 1 from private.app_users where id = l.user_id and active) then 'unknown_user'
      when private.inbox_closed(l.chat_id) then 'person_left'
      when not private.inbox_may_write(l.chat_id, l.user_id) then 'admins_write' end;
    if v_problem is null then
      begin
        perform private.inbox_later_post(l);
        n := n + 1;
      exception when others then
        v_problem := left(sqlerrm, 60);
      end;
    end if;
    if v_problem is not null then
      update private.inbox_later set problem = v_problem where id = l.id;
    end if;
  end loop;
  return n;
end $$;

do $$ begin
  if to_regnamespace('cron') is not null then
    perform cron.unschedule(jobid) from cron.job where jobname = 'inbox-later';
    perform cron.schedule('inbox-later', '* * * * *', 'select private.inbox_later_run()');
  end if;
end $$;

-- ---- Polls ----------------------------------------------------------------

create or replace function public.inbox_poll(p_token text, p_chat bigint, p_question text, p_options text[],
  p_many boolean default false, p_key text default null, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  v_question text := trim(coalesce(p_question, ''));
  v_options text[];
  c private.inbox_messages;
begin
  perform private.inbox_check(p_token, m, v_question, null, null, null);
  -- (Blank ones and the same twice left out; the order stays.)
  select coalesce(array_agg(x.t order by x.n), '{}') into v_options
    from (select distinct on (lower(trim(o.t))) trim(o.t) as t, o.n
            from unnest(p_options) with ordinality o(t, n)
           where trim(o.t) <> '' order by lower(trim(o.t)), o.n) x;
  if length(v_question) > 300 or cardinality(v_options) not between 2 and 10
     or exists (select 1 from unnest(v_options) t where length(t) > 100) then
    raise exception 'bad_poll' using errcode = '22023';
  end if;
  c := private.inbox_post(p_chat, m.user_id, v_question, p_key => p_key,
         p_poll => jsonb_build_object('options', to_jsonb(v_options), 'many', coalesce(p_many, false)));
  return public.inbox_chat(p_token, p_chat, null, c.id, false, p_count);
end $$;

-- What they choose now, all of it ({}: nothing after all).
create or replace function public.inbox_vote(p_token text, p_message bigint, p_choices int[], p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  v_choices int[] := coalesce((select array_agg(distinct x) from unnest(p_choices) x), '{}');
  v jsonb;
begin
  if c.poll is null then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.inbox_touch(c.chat_id);
  -- (Read again: it may have been closed while this waited its turn.)
  select * into c from private.inbox_messages where id = c.id;
  if c.poll_closed or c.poll is null then
    raise exception 'poll_closed' using errcode = '22023';
  end if;
  v := private.inbox_open(c.poll, private.inbox_key())::jsonb;
  if (not (v->>'many')::boolean and cardinality(v_choices) > 1)
     or exists (select 1 from unnest(v_choices) x
                 where x is null or x < 0 or x >= jsonb_array_length(v->'options')) then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  delete from private.inbox_votes where message_id = c.id and user_id = me and choice <> all (v_choices);
  insert into private.inbox_votes (message_id, user_id, choice)
    select c.id, me, x from unnest(v_choices) x on conflict do nothing;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

-- By whoever asked, or a manager: nobody votes any more.
create or replace function public.inbox_poll_close(p_token text, p_message bigint, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  m private.inbox_members := private.inbox_me(p_token, c.chat_id);
begin
  if c.poll is null or (c.user_id is distinct from m.user_id and not m.manager) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  perform private.inbox_touch(c.chat_id);
  update private.inbox_messages set poll_closed = true where id = c.id;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

-- ---- Kept at the top, starred ---------------------------------------------

-- One message at the top of a chat, by anyone who may write in it.
create or replace function public.inbox_pin(p_token text, p_message bigint, p_on boolean, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  me bigint := private.token_user(p_token);
begin
  if not private.inbox_may_write(c.chat_id, me) then
    raise exception 'admins_write' using errcode = '42501';
  end if;
  update private.inbox_chats
     set pin_id = case when p_on then c.id end, pin_by = case when p_on then me end, rev = rev + 1
   where id = c.chat_id and (p_on or pin_id = c.id);
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

-- Their own: nobody else sees what someone stars. All of one chat.
create or replace function public.inbox_star(p_token text, p_messages bigint[], p_on boolean, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages;
  v_one bigint;
begin
  if coalesce(cardinality(p_messages), 0) not between 1 and 100 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  foreach v_one in array p_messages loop
    c := private.inbox_message(p_token, v_one);
    if p_on then
      insert into private.inbox_stars (user_id, message_id) values (me, c.id) on conflict do nothing;
    else
      delete from private.inbox_stars where user_id = me and message_id = c.id;
    end if;
  end loop;
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

-- As public.inbox_search answers, the last starred first.
create or replace function public.inbox_starred(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
begin
  return coalesce((select jsonb_agg(jsonb_build_object('chat', z.chat_id, 'id', z.id, 'at', z.created_at,
             'user_id', z.user_id, 'user_name', (select full_name from private.app_users where id = z.user_id),
             'words', private.inbox_words(z.whole, k)) order by z.starred desc, z.id desc)
      from (select c.*, c as whole, s.created_at as starred
              from private.inbox_stars s join private.inbox_messages c on c.id = s.message_id
              join private.inbox_members m on m.chat_id = c.chat_id and m.user_id = me and c.id > m.after_id
             where s.user_id = me and c.deleted_at is null
             order by s.created_at desc, c.id desc limit 200) z), '[]'::jsonb);
end $$;

-- ---- Several at once ------------------------------------------------------

-- What was sent on lately: asked again because the answer got lost, it
-- isn't there twice.
create table if not exists private.inbox_forwards (
  user_id bigint not null references private.app_users (id) on delete cascade,
  key text not null,
  at timestamptz not null default now(),
  primary key (user_id, key)
);
alter table private.inbox_forwards enable row level security;
revoke all on private.inbox_forwards from public, anon, authenticated;

create or replace function public.inbox_forward_many(p_token text, p_from text, p_messages bigint[],
  p_chats bigint[] default null, p_tasks bigint[] default null, p_key text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_one bigint;
  n int := 0;
begin
  if coalesce(cardinality(p_messages), 0) not between 1 and 30 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  if p_key <> '' then
    delete from private.inbox_forwards where user_id = me and at < now() - interval '2 days';
    insert into private.inbox_forwards (user_id, key) values (me, left(p_key, 64)) on conflict do nothing;
    if not found then return 0; end if;
  end if;
  -- In the order they were said.
  for v_one in select distinct x from unnest(p_messages) x order by x loop
    n := n + public.inbox_forward(p_token, p_from, v_one, p_chats, p_tasks);
  end loop;
  return n;
end $$;

create or replace function private.inbox_remove(c private.inbox_messages, p_user bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update private.inbox_messages
     set body = null, card = null, page = null, page_image = null, edited_at = null, poll = null,
         forwarded = false, deleted_at = now(), deleted_by = p_user
   where id = c.id;
  delete from private.inbox_files where message_id = c.id;
  delete from private.inbox_reactions where message_id = c.id;
  delete from private.inbox_votes where message_id = c.id;
  delete from private.inbox_stars where message_id = c.id;
  update private.inbox_chats set pin_id = null, pin_by = null where id = c.chat_id and pin_id = c.id;
end $$;

create or replace function public.inbox_delete_many(p_token text, p_messages bigint[], p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages;
  m private.inbox_members;
  v_one bigint;
begin
  if coalesce(cardinality(p_messages), 0) not between 1 and 100 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  for v_one in select distinct x from unnest(p_messages) x order by x loop
    c := private.inbox_message(p_token, v_one);
    m := private.inbox_me(p_token, c.chat_id);
    if c.user_id is distinct from m.user_id and not m.manager then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    perform private.inbox_touch(c.chat_id);
    perform private.inbox_remove(c, m.user_id);
  end loop;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

create or replace function public.inbox_delete(p_token text, p_message bigint, p_count int default 60)
returns jsonb language sql security definer set search_path = '' as $$
  select public.inbox_delete_many(p_token, array[p_message], p_count);
$$;

-- ---- A group's look -------------------------------------------------------

-- What it's about (null: as it was) and its picture (null: as it was; '':
-- none any more), by its managers.
create or replace function public.inbox_group_look(p_token text, p_chat bigint, p_about text default null,
  p_picture text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
  v_about text := trim(p_about);
  v_data bytea;
begin
  if not m.manager or not exists (select 1 from private.inbox_chats where id = p_chat and name is not null) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_about) > 300 then
    raise exception 'group_about' using errcode = '22023';
  end if;
  if p_picture <> '' then
    begin
      v_data := decode(p_picture, 'base64');
    exception when others then
      raise exception 'bad_file' using errcode = '22023';
    end;
    -- A small JPEG or PNG: the app makes it so.
    if length(v_data) not between 100 and 200 * 1024
       or not (substring(v_data for 3) = '\xffd8ff'::bytea or substring(v_data for 4) = '\x89504e47'::bytea) then
      raise exception 'bad_file' using errcode = '22023';
    end if;
  end if;
  update private.inbox_chats
     set about = case when p_about is null then about else private.inbox_seal(v_about, k) end,
         picture = case when p_picture is null then picture when p_picture = '' then null
                        else private.inbox_seal_bytes(v_data, k) end,
         picture_no = picture_no + case when p_picture is null then 0 else 1 end
   where id = p_chat;
  perform private.inbox_ring();
end $$;

create or replace function public.inbox_group_picture(p_token text, p_chat bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare m private.inbox_members := private.inbox_me(p_token, p_chat);
begin
  return (select translate(encode(private.inbox_open_bytes(picture, private.inbox_key()), 'base64'), E'\n', '')
            from private.inbox_chats where id = m.chat_id and picture is not null);
end $$;

-- ---- Office announcements -------------------------------------------------

-- Everyone with an account is in it. Someone who comes later sees the
-- earlier ones too, as seen.
create or replace function private.inbox_office_people() returns void
language sql security definer set search_path = '' as $$
  insert into private.inbox_members (chat_id, user_id, upto)
    select c.id, u.id, coalesce((select max(id) from private.inbox_messages where chat_id = c.id), 0)
      from private.inbox_chats c cross join private.app_users u where c.office and u.active
    on conflict do nothing;
$$;

create or replace function private.inbox_new_person() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.active then perform private.inbox_office_people(); end if;
  return null;
end $$;
drop trigger if exists inbox_new_person on private.app_users;
create trigger inbox_new_person after insert or update of active on private.app_users
  for each row execute function private.inbox_new_person();

-- The announcements' chat, for an admin: made the first time.
create or replace function public.inbox_office(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_id bigint;
begin
  if not exists (select 1 from private.app_users where id = me and role = 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  insert into private.inbox_chats (name, office, created_by) values ('Announcements', true, me)
    on conflict (office) where office do nothing;
  select id into v_id from private.inbox_chats where office;
  perform private.inbox_office_people();
  perform private.inbox_ring();
  return v_id;
end $$;

-- (Nobody leaves it, and it keeps its people and its name.)
do $$ begin
  if position('g.office' in pg_get_functiondef(
       'public.inbox_group_change(text,bigint,text,bigint[],text)'::regprocedure)) = 0 then
    perform private.patch_function('public.inbox_group_change(text,bigint,text,bigint[],text)',
      array[array['if g.name is null then', 'if g.name is null or g.office then']]);
  end if;
end $$;

-- ---- Here, and what they're doing -----------------------------------------

-- The app is in front (said each minute while it is).
create or replace function public.inbox_here(p_token text) returns void
language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  insert into private.inbox_presence as p (user_id, seen_at) values (me, now())
    on conflict (user_id) do update set seen_at = now()
    where p.seen_at is null or p.seen_at < now() - interval '30 seconds';
end $$;

create or replace function public.inbox_presence(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return jsonb_build_object('status', private.inbox_status(me),
    'hide_seen', coalesce((select hide_seen from private.inbox_presence where user_id = me), false));
end $$;

-- Null: as it was. A status goes with an empty text.
create or replace function public.inbox_presence_set(p_token text, p_status text default null,
  p_until timestamptz default null, p_hide_seen boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_status text := trim(regexp_replace(p_status, '\s+', ' ', 'g'));
begin
  if length(v_status) > 60 then
    raise exception 'status_too_long' using errcode = '22023';
  end if;
  if v_status <> '' and p_until <= now() then
    raise exception 'bad_time' using errcode = '22023';
  end if;
  insert into private.inbox_presence as p (user_id, status, status_until, hide_seen)
    values (me, coalesce(v_status, ''), case when v_status <> '' then p_until end, coalesce(p_hide_seen, false))
    on conflict (user_id) do update
      set status = coalesce(v_status, p.status),
          status_until = case when v_status is null then p.status_until when v_status <> '' then p_until end,
          hide_seen = coalesce(p_hide_seen, p.hide_seen);
  if v_status is not null then perform private.inbox_ring(); end if;
  return public.inbox_presence(p_token);
end $$;

-- ---- Room for files -------------------------------------------------------

-- For admins: how much is used, and how much of it is old. Only sizes: not
-- whose, or in which chat.
create or replace function public.inbox_storage(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return (select jsonb_build_object('limit', 250 * 1024 * 1024,
      'used', coalesce(sum(size), 0), 'files', count(*),
      'photos', coalesce(sum(size) filter (where voice_ms is null and mime like 'image/%'), 0),
      'voice', coalesce(sum(size) filter (where voice_ms is not null), 0),
      'old', (select jsonb_agg(jsonb_build_object('months', a.months, 'size', a.size, 'files', a.files) order by a.months)
                from (select x.months, coalesce(sum(o.size), 0) as size, count(o.id) as files
                        from (values (3), (6), (12)) x(months)
                        left join private.inbox_files o on o.data is not null and o.message_id is not null
                             and o.created_at < now() - make_interval(months => x.months)
                       group by x.months) a))
    from private.inbox_files where data is not null);
end $$;

-- Takes the data of files older than [p_months] out of the database, for
-- good. The messages stay, and say what was there.
create or replace function public.inbox_storage_clear(p_token text, p_months int)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_months is null or p_months not in (3, 6, 12) then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  with gone as (
    update private.inbox_files set data = null, wave = null
     where data is not null and message_id is not null
       and created_at < now() - make_interval(months => p_months)
    returning chat_id)
  update private.inbox_chats set rev = rev + 1 where id in (select chat_id from gone);
  perform private.inbox_ring();
  return public.inbox_storage(p_token);
end $$;

-- What was cleared takes no room, can't be opened and isn't sent on; what
-- waits to be sent later isn't something left behind.
do $$
declare v record;
begin
  for v in select * from (values
      ('public.inbox_file(text,bigint,text,text,text,int,int[])',
       'from private.inbox_files) + length(v_data)', 'from private.inbox_files where data is not null) + length(v_data)'),
      ('public.inbox_file(text,bigint,text,text,text,int,int[])',
       'where message_id is null and created_at', 'where message_id is null and later_id is null and created_at'),
      ('public.inbox_file_get(text,bigint)',
       'if f.id is null then', 'if f.id is null or f.data is null then'),
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'from private.inbox_files) > 250', 'from private.inbox_files where data is not null) > 250'),
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'from private.inbox_files f where f.message_id = c.id order', 'from private.inbox_files f where f.message_id = c.id and f.data is not null order'),
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'select 1 from private.inbox_files where message_id = c.id', 'select 1 from private.inbox_files where data is not null and message_id = c.id'),
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'if private.inbox_closed(v_one) then', 'if not private.inbox_may_write(v_one, me) then
      raise exception ''admins_write'' using errcode = ''42501'';
    end if;
    if private.inbox_closed(v_one) then'),
      -- A poll goes on as words: its question and what could be chosen.
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'v_body := private.inbox_open(c.body, k);',
       'v_body := private.inbox_open(c.body, k) || coalesce(E''\n'' || (select string_agg(''• '' || o.t, E''\n'' order by o.n)
        from jsonb_array_elements_text(nullif(private.inbox_open(c.poll, k), '''')::jsonb->''options'') with ordinality o(t, n)), '''');'),
      ('public.inbox_edit(text,bigint,text,int)',
       'or c.forwarded then', 'or c.forwarded or c.poll is not null then')
    ) x(f, was, now)
  loop
    if position(v.now in pg_get_functiondef(v.f::regprocedure)) = 0 then
      perform private.patch_function(v.f::regprocedure, array[array[v.was, v.now]]);
    end if;
  end loop;
end $$;

-- Hides when they were last here.
create or replace function private.inbox_hides(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.inbox_presence where user_id = p_user and hide_seen);
$$;

-- On the profile too, then (they and the admins still see it).
do $do$
begin
  if position('inbox_hides' in pg_get_functiondef('private.staff_profile_json(bigint,bigint)'::regprocedure)) = 0 then
    perform private.patch_function('private.staff_profile_json(bigint,bigint)'::regprocedure, array[
      array[$a$'last_active', greatest($a$,
            $a$'last_active_hidden', private.inbox_hides(u.id), 'last_active', case when p_viewer = u.id or v_admin or not private.inbox_hides(u.id) then greatest($a$],
      array[$a$where t.user_id = u.id)),$a$, $a$where t.user_id = u.id)) end,$a$]]);
  end if;
end $do$;

-- ---- Who may call what ----------------------------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('private', 'public') and p.proname like 'inbox\_%'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname in ('inbox_page_ask', 'inbox_page_save') then
      execute format('grant execute on function %s to service_role', f.sig);
    elsif f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
