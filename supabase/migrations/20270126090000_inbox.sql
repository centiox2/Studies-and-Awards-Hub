-- The Inbox: chats between two people and groups (docs/inbox.md).
--
-- * Only the people in a chat read it. There is no way round that for an
--   admin: every function here starts from private.inbox_me.
-- * What's written, the files, what's shared and the pages of links are
--   stored encrypted; the key is in the vault (inbox_key), not beside them.
-- * Something shared (a task, a record, a client, news, revenue…) is kept
--   as a link, and shown to each person as far as they may see it.
-- * public.inbox_ping says "there's something new" to open apps: a time,
--   nothing about who or what.
--
-- Safe to run again.

create table if not exists private.inbox_chats (
  id bigint generated always as identity primary key,
  -- Null: between two people.
  name text check (length(name) between 1 and 60),
  -- The two people of a chat without a name: there's one for each pair.
  one_id bigint references private.app_users (id) on delete cascade,
  two_id bigint references private.app_users (id) on delete cascade,
  created_by bigint references private.app_users (id) on delete set null,
  created_at timestamptz not null default now(),
  -- Goes up with every change to its messages.
  rev bigint not null default 0,
  last_at timestamptz not null default now(),
  check ((name is null) = (one_id is not null) and (one_id is null) = (two_id is null)
         and one_id < two_id));
create unique index if not exists inbox_chats_pair on private.inbox_chats (one_id, two_id);
create index if not exists inbox_chats_two on private.inbox_chats (two_id);
create index if not exists inbox_chats_by on private.inbox_chats (created_by);

create table if not exists private.inbox_members (
  chat_id bigint not null references private.inbox_chats (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  manager boolean not null default false,
  joined_at timestamptz not null default now(),
  -- They see what came after this message (the ones from before they were
  -- added aren't theirs).
  after_id bigint not null default 0,
  -- The last message they've seen.
  upto bigint not null default 0,
  typing_at timestamptz,
  pinned boolean not null default false,
  muted boolean not null default false,
  archived boolean not null default false,
  -- Shown as new: marked so by themselves, or just added to it.
  marked boolean not null default false,
  primary key (chat_id, user_id));
create index if not exists inbox_members_user on private.inbox_members (user_id);

create table if not exists private.inbox_messages (
  id bigint generated always as identity primary key,
  chat_id bigint not null references private.inbox_chats (id) on delete cascade,
  user_id bigint references private.app_users (id) on delete set null,
  -- 'comment', or what happened to the group: 'group_…'.
  kind text not null default 'comment',
  -- Encrypted: the words, the link of what's shared, and the page of the
  -- first web address in it (json) with its picture.
  body bytea,
  card bytea,
  page bytea,
  page_image bytea,
  page_asked timestamptz,
  parent_id bigint,
  forwarded boolean not null default false,
  sent_key text,
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  deleted_at timestamptz,
  deleted_by bigint);
create index if not exists inbox_messages_chat on private.inbox_messages (chat_id, id);
create unique index if not exists inbox_messages_sent on private.inbox_messages (user_id, sent_key)
  where sent_key is not null;

create table if not exists private.inbox_files (
  id bigint generated always as identity primary key,
  chat_id bigint not null references private.inbox_chats (id) on delete cascade,
  user_id bigint references private.app_users (id) on delete set null,
  -- Null while it's on its way.
  message_id bigint references private.inbox_messages (id) on delete cascade,
  -- Encrypted too, with the name.
  name bytea not null,
  mime text not null,
  size int not null,
  data bytea not null,
  voice_ms int,
  wave smallint[],
  created_at timestamptz not null default now());
create index if not exists inbox_files_message on private.inbox_files (message_id);
create index if not exists inbox_files_chat on private.inbox_files (chat_id);
create index if not exists inbox_files_user on private.inbox_files (user_id);

create table if not exists private.inbox_reactions (
  message_id bigint not null references private.inbox_messages (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  emoji text not null check (emoji = any (array['👍', '✅', '👀', '🎉', '❤️', '🙏'])),
  created_at timestamptz not null default now(),
  primary key (message_id, user_id, emoji));
create index if not exists inbox_reactions_user on private.inbox_reactions (user_id);

create table if not exists public.inbox_ping (
  id integer primary key default 1 check (id = 1),
  at timestamptz not null default now());
insert into public.inbox_ping (id) values (1) on conflict (id) do nothing;

alter table private.inbox_chats enable row level security;
alter table private.inbox_members enable row level security;
alter table private.inbox_messages enable row level security;
alter table private.inbox_files enable row level security;
alter table private.inbox_reactions enable row level security;
alter table public.inbox_ping enable row level security;
revoke all on private.inbox_chats, private.inbox_members, private.inbox_messages,
  private.inbox_files, private.inbox_reactions from public, anon, authenticated;
revoke all on public.inbox_ping from public, anon, authenticated;
drop policy if exists "Anyone can read" on public.inbox_ping;
create policy "Anyone can read" on public.inbox_ping
  for select to anon, authenticated using (true);
grant select on public.inbox_ping to anon, authenticated;
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and tablename = 'inbox_ping') then
    alter publication supabase_realtime add table public.inbox_ping;
  end if;
end $$;

-- ---- The key --------------------------------------------------------------

do $$ begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'inbox_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'inbox_key',
      'Opens what is written in the Inbox. Without it every message is lost: never delete it.');
  end if;
end $$;

create or replace function private.inbox_key() returns text
language plpgsql stable security definer set search_path = '' as $$
declare k text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'inbox_key' limit 1;
  if k is null then
    raise exception 'inbox_closed' using errcode = '55000';
  end if;
  return k;
end $$;

-- (The key is random and long: one round over it is enough.)
create or replace function private.inbox_seal(p_text text, p_key text) returns bytea
language sql volatile set search_path = '' as $$
  select case when p_text <> '' then
    extensions.pgp_sym_encrypt(p_text, p_key, 'cipher-algo=aes256, s2k-mode=1, compress-algo=0') end;
$$;
create or replace function private.inbox_open(p_data bytea, p_key text) returns text
language sql immutable set search_path = '' as $$
  select coalesce(extensions.pgp_sym_decrypt(p_data, p_key), '');
$$;
create or replace function private.inbox_seal_bytes(p_data bytea, p_key text) returns bytea
language sql volatile set search_path = '' as $$
  select extensions.pgp_sym_encrypt_bytea(p_data, p_key, 'cipher-algo=aes256, s2k-mode=1, compress-algo=0');
$$;
create or replace function private.inbox_open_bytes(p_data bytea, p_key text) returns bytea
language sql immutable set search_path = '' as $$
  select extensions.pgp_sym_decrypt_bytea(p_data, p_key);
$$;

create or replace function private.inbox_ring() returns void
language sql security definer set search_path = '' as $$
  update public.inbox_ping set at = clock_timestamp() where id = 1;
$$;

-- ---- Who and what ---------------------------------------------------------

-- The person's place in a chat. Someone who isn't in it hears the same as
-- when there's no such chat.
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
  return m;
end $$;

-- A message the person may see, that someone wrote and that is still there.
create or replace function private.inbox_message(p_token text, p_message bigint)
returns private.inbox_messages language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages;
begin
  select x.* into c from private.inbox_messages x
    join private.inbox_members m on m.chat_id = x.chat_id and m.user_id = me and x.id > m.after_id
   where x.id = p_message;
  if c.id is null then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  if c.kind <> 'comment' or c.deleted_at is not null then
    raise exception 'not_a_comment' using errcode = '22023';
  end if;
  return c;
end $$;

-- Takes a chat for a change to its messages: one at a time, so a later
-- message always has the higher number.
create or replace function private.inbox_touch(p_chat bigint, p_new boolean default false)
returns void language sql security definer set search_path = '' as $$
  update private.inbox_chats
     set rev = rev + 1, last_at = case when p_new then clock_timestamp() else last_at end
   where id = p_chat;
$$;

-- A chat between two people is closed once one of them has no account.
create or replace function private.inbox_closed(p_chat bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.inbox_chats c
    join private.app_users u on u.id in (c.one_id, c.two_id)
   where c.id = p_chat and not u.active);
$$;

create or replace function private.inbox_link_ok(p_link text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(length(p_link) <= 300 and p_link ~ ('^sahub://('
    || 'task/[1-9][0-9]{0,14}|table/[1-9][0-9]{0,14}(/rec[A-Za-z0-9]{14})?'
    || '|student/rec[A-Za-z0-9]{3,30}|client/[^/\s]{1,250}|news/[1-9][0-9]{0,14}'
    || '|revenue/[0-9]{4}-[0-9]{2}-[0-9]{2}/[0-9]{4}-[0-9]{2}-[0-9]{2}|page/[A-Za-z]{1,30})$'), false);
$$;

-- What kind of thing is shared, without saying which: not everyone in the
-- chat may see it.
create or replace function private.inbox_card_word(p_link text) returns text
language sql immutable set search_path = '' as $$
  select case split_part(split_part(coalesce(p_link, ''), '://', 2), '/', 1)
    when 'task' then '📋 Task' when 'table' then '📇 Record from Tables'
    when 'student' then '🎓 Student' when 'client' then '🎓 Client'
    when 'news' then '📰 News' when 'revenue' then '💰 Revenue'
    when 'page' then '📄 Page' else '' end;
$$;

-- %20 and the like in a link, read.
create or replace function private.inbox_unescape(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  o bytea := '';
  i int := 1;
begin
  while i <= length(p) loop
    if substr(p, i, 3) ~ '^%[0-9A-Fa-f]{2}$' then
      o := o || decode(substr(p, i + 1, 2), 'hex');
      i := i + 3;
    else
      o := o || convert_to(substr(p, i, 1), 'UTF8');
      i := i + 1;
    end if;
  end loop;
  return convert_from(o, 'UTF8');
exception when others then
  return '';
end $$;

-- What's shared, as far as this person may see it. [ok] false: it's gone,
-- or it isn't theirs to see (they aren't told which).
create or replace function private.inbox_card(p_token text, p_link text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  pg text[] := private.token_pages(p_token);
  v_kind text := split_part(split_part(p_link, '://', 2), '/', 1);
  v_id text := split_part(p_link, '/', 4);
  v_more text := split_part(p_link, '/', 5);
  t public.activity_reports;
  v_level int;
  v_from date;
  v_to date;
  o jsonb;
begin
  if v_kind = 'task' then
    if pg is null or 'dailyReports' = any (pg) then
      select * into t from public.activity_reports where id = v_id::bigint;
      if t.id is not null and private.can_see_task(me, t) then
        o := jsonb_build_object('title', t.description, 'status', t.status, 'review', t.review,
          'due', t.due_date, 'who', (select full_name from private.app_users where id = t.user_id));
      end if;
    end if;
  elsif v_kind = 'table' then
    v_level := private.grid_told_level(me, v_id::bigint);
    if v_level > 0 and v_more = '' then
      select jsonb_build_object('title', g.name, 'about', coalesce(g.description, '')) into o
        from private.grid_tables g where g.id = v_id::bigint;
    elsif v_level > 0 then
      select jsonb_build_object('title', private.grid_rec_name(g.id, r.rec, v_level),
               'table', jsonb_build_object('id', g.id, 'name', g.name, 'source', g.source,
                 'level', v_level, 'fields', f.fields, 'rows', jsonb_build_array(
                   jsonb_set(private.grid_row_json(r, v_level), '{cells}', coalesce((
                     select jsonb_object_agg(c.k, c.v)
                       from jsonb_each(private.grid_visible(g.id, r.cells, v_level)) c(k, v)
                      where exists (select 1 from jsonb_array_elements(f.fields) x
                                     where x->>'id' = c.k)), '{}'::jsonb)))))
        into o
        from private.grid_tables g
        join private.grid_rows r on r.table_id = g.id and r.rec = v_more and r.deleted_at is null
        cross join lateral (select private.grid_main_fields(g.id, v_level) as fields) f
       where g.id = v_id::bigint;
    end if;
  elsif v_kind = 'student' then
    if (pg is null or 'students' = any (pg)) and private.may_see_student(me, v_id) then
      select jsonb_build_object('title', s.name, 'status', s.status, 'about', s.department,
               'who', s.contact) into o
        from private.students s where s.rec_id = v_id;
    end if;
  elsif v_kind = 'client' then
    if private.may_sync(pg, 'applications') then
      select jsonb_build_object('title', max(a.student), 'count', count(*),
               'applications', jsonb_agg(jsonb_build_object('rto', a.rto, 'country', a.country,
                 'status', a.status) order by a.position, a.id)) into o
        from (select * from public.applications x
               where lower(x.student) = lower(private.inbox_unescape(v_id))
               order by x.position, x.id limit 5) a
      having count(*) > 0;
    end if;
  elsif v_kind = 'news' then
    if pg is null or 'news' = any (pg) then
      select jsonb_build_object('title', a.title, 'about', left(coalesce(a.summary, ''), 240),
               'who', s.name, 'url', a.url, 'at', a.published_at, 'image', a.image_url) into o
        from private.news_articles a join private.news_sources s on s.id = a.source_id
       where a.id = v_id::bigint and not a.hidden;
    end if;
  elsif v_kind = 'revenue' then
    if private.token_sees_money(p_token) then
      v_from := v_id::date;
      v_to := v_more::date;
      if v_from <= v_to and v_to - v_from <= 400 then
        select jsonb_build_object('from', v_from, 'to', v_to,
                 'cents', coalesce(sum(e.amount_cents) filter (where e.date >= v_from::text), 0),
                 'count', count(*) filter (where e.date >= v_from::text),
                 'before_cents', coalesce(sum(e.amount_cents) filter (where e.date < v_from::text), 0))
          into o from public.revenue_entries e
         where e.date between (v_from - (v_to - v_from + 1))::text and v_to::text;
      end if;
    end if;
  elsif v_kind = 'page' then
    o := '{}'::jsonb;
  end if;
  return coalesce(o, '{}'::jsonb)
    || jsonb_build_object('link', p_link, 'kind', v_kind, 'ok', o is not null);
exception when invalid_text_representation or datetime_field_overflow
     or invalid_datetime_format or numeric_value_out_of_range then
  return jsonb_build_object('link', p_link, 'kind', v_kind, 'ok', false);
end $$;

-- What a message says, in a line: for the list and notifications.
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
      nullif(private.inbox_open(c.body, p_key), '')), 300) end;
$$;

create or replace function private.inbox_file_json(f private.inbox_files, p_key text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', f.id, 'report_id', f.chat_id, 'user_id', f.user_id,
    'name', private.inbox_open(f.name, p_key), 'mime', f.mime, 'size', f.size,
    'created_at', f.created_at, 'drive', false, 'linked', false,
    'voice_ms', f.voice_ms, 'wave', to_jsonb(f.wave));
$$;

-- The newest [p_count] messages this person may see, oldest first.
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
    from (select x.* from private.inbox_messages x
           where x.chat_id = m.chat_id and x.id > m.after_id
           order by x.id desc limit p_count) c
    left join private.app_users u on u.id = c.user_id), '[]'::jsonb);
end $$;

create or replace function private.inbox_unread(m private.inbox_members) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from private.inbox_messages c
   where c.chat_id = m.chat_id and c.id > greatest(m.upto, m.after_id)
     and c.kind = 'comment' and c.deleted_at is null and c.user_id is distinct from m.user_id;
$$;

create or replace function private.inbox_people(p_chat bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
           'username', u.username, 'upto', m.upto, 'manager', m.manager, 'active', u.active)
           order by m.joined_at, u.full_name, u.id), '[]'::jsonb)
    from private.inbox_members m join private.app_users u on u.id = m.user_id
   where m.chat_id = p_chat;
$$;

-- ---- Telling the others ---------------------------------------------------

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('message', 'Messages in the Inbox', 'From one person or a group. A muted chat stays quiet',
   true, null, 0)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- One notification for each chat: a new message takes the place of the one
-- before. It holds no words, only which message (inbox_told reads it).
create or replace function private.inbox_tell(c private.inbox_messages, p_words text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_name text := (select name from private.inbox_chats where id = c.chat_id);
  v_from text := (select full_name from private.app_users where id = c.user_id);
  m record;
begin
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

-- What a notification says: a message's words are read as it's shown.
create or replace function private.inbox_told(p_kind text, p_link text, p_body text) returns text
language sql stable security definer set search_path = '' as $$
  select case when p_kind <> 'message' then p_body else coalesce((
    select private.inbox_words(c, private.inbox_key()) from private.inbox_messages c
     where c.id = substring(p_link from '^sahub://chat/[0-9]+/([0-9]+)$')::bigint), '') end;
$$;

-- Chats with something new that aren't muted: the number on the Inbox.
create or replace function private.inbox_waiting(p_user bigint) returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from private.inbox_members m
   where m.user_id = p_user and not m.muted
     and (m.marked or exists (select 1 from private.inbox_messages c
           where c.chat_id = m.chat_id and c.id > greatest(m.upto, m.after_id)
             and c.kind = 'comment' and c.deleted_at is null and c.user_id is distinct from p_user));
$$;

do $$
declare v record;
begin
  for v in select * from (values
      ('private.notification_visible(bigint,public.report_notifications)',
       'else true end',
       'when n.link ~ ''^sahub://chat/[0-9]{1,15}/''
             then exists (select 1 from private.inbox_members m
                    where m.user_id = p_user
                      and m.chat_id = substring(n.link from ''^sahub://chat/([0-9]+)'')::bigint)
             else true end'),
      ('public.report_notifications(text)', '''report_id'', n.report_id, ''body'', n.body,',
       '''report_id'', n.report_id, ''body'', private.inbox_told(n.kind, n.link, n.body),'),
      ('public.push_claim(text)', 'returning n.id, n.user_id, n.kind, n.body,',
       'returning n.id, n.user_id, n.kind, private.inbox_told(n.kind, n.link, n.body) as body,'),
      ('public.report_badge(text)', '''latest'', coalesce(v_latest, 0),',
       '''latest'', coalesce(v_latest, 0),
    -- Of the unread ones, those about messages (the Inbox shows them).
    ''messages'', (select count(*) from public.report_notifications n
        where n.user_id = me and n.kind = ''message'' and n.read_at is null and n.remind_at is null
          and private.notification_visible(me, n)),
    ''inbox'', private.inbox_waiting(me),'),
      ('private.digest_line(bigint)', 'and n.kind <> ''digest''',
       'and n.kind not in (''digest'', ''message'')')
    ) x(f, was, now)
  loop
    if position(v.now in pg_get_functiondef(v.f::regprocedure)) = 0 then
      perform private.patch_function(v.f::regprocedure, array[array[v.was, v.now]]);
    end if;
  end loop;
end $$;

-- ---- A chat ---------------------------------------------------------------

-- As public.task_chat: [p_known] is the stamp of the messages the app has
-- (they aren't sent again), [p_seen] the last one on the person's screen,
-- [p_typing] whether they're writing. [p_count]: how many messages back.
create or replace function public.inbox_chat(p_token text, p_chat bigint, p_known text default null,
  p_seen bigint default null, p_typing boolean default null, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  c private.inbox_chats;
  n int := least(greatest(coalesce(p_count, 60), 20), 2000);
  k text;
  v_seen bigint;
  v_stamp text;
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
  if p_seen is not null then
    delete from public.report_notifications n
     where n.dedupe = 'chat:' || p_chat || ':' || m.user_id
       and substring(n.link from '([0-9]+)$')::bigint <= m.upto;
  end if;
  select * into c from private.inbox_chats where id = p_chat;
  k := private.inbox_key();
  -- What's shared may have changed though the messages haven't.
  v_stamp := md5(concat_ws('/', c.rev, n, m.after_id, (
    select string_agg(private.inbox_card(p_token, private.inbox_open(x.card, k))::text, '' order by x.id)
      from (select y.id, y.card from private.inbox_messages y
             where y.chat_id = p_chat and y.id > m.after_id order by y.id desc limit n) x
     where x.card is not null)));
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
    'chat', jsonb_build_object('id', c.id, 'name', c.name, 'manager', m.manager, 'muted', m.muted,
      'pinned', m.pinned, 'archived', m.archived, 'created_at', c.created_at,
      'closed', private.inbox_closed(p_chat)));
end $$;

-- Everything in the Inbox: the chats, and the conversations of the tasks
-- the person is on. [p_known]: as above.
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
               'people', (select jsonb_agg(p - 'upto') from jsonb_array_elements(private.inbox_people(c.id)) p),
               'manager', m.manager, 'pinned', m.pinned, 'muted', m.muted, 'archived', m.archived,
               'marked', m.marked, 'unread', private.inbox_unread(m), 'closed', private.inbox_closed(c.id),
               'at', coalesce(l.created_at, c.created_at),
               'last', case when l.id is not null then jsonb_build_object('id', l.id, 'user_id', l.user_id,
                 'user_name', (select full_name from private.app_users where id = l.user_id),
                 'kind', l.kind, 'words', private.inbox_words(l.whole, k), 'at', l.created_at,
                 'seen', not exists (select 1 from private.inbox_members o where o.chat_id = c.id
                                       and o.user_id <> me and o.upto < l.id)) end)
               order by coalesce(l.created_at, c.created_at) desc, c.id desc)
        from private.inbox_members m join private.inbox_chats c on c.id = m.chat_id
        left join lateral (select x.*, x as whole from private.inbox_messages x
               where x.chat_id = c.id and x.id > m.after_id order by x.id desc limit 1) l on true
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
                                  else left(private.comment_words(l.whole), 300) end, 'at', l.created_at)) as j
          from public.activity_reports r
          join lateral (select x.*, x as whole from public.report_comments x
                 where x.report_id = r.id and x.kind = 'comment' order by x.id desc limit 1) l on true
          left join private.task_reads s on s.report_id = r.id and s.user_id = me
         where private.can_see_task(me, r)
           and exists (select 1 from private.task_people(r) p where p.user_id = me)
         order by l.created_at desc, r.id desc limit 100) z), '[]'::jsonb) else '[]'::jsonb end);
  v_stamp := md5(o::text);
  return case when v_stamp = p_known then '{}'::jsonb else o end || jsonb_build_object('stamp', v_stamp);
end $$;

-- Who there is to write to.
create or replace function public.inbox_staff(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
            'username', u.username) order by lower(u.full_name), u.id)
          from private.app_users u where u.active and u.id <> me), '[]'::jsonb);
end $$;

-- The chat with one other person (made the first time).
create or replace function public.inbox_direct(p_token text, p_user bigint)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_id bigint;
begin
  select id into v_id from private.inbox_chats
   where one_id = least(me, p_user) and two_id = greatest(me, p_user);
  if v_id is not null then return v_id; end if;
  if p_user is null or p_user = me
     or not exists (select 1 from private.app_users where id = p_user and active) then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  insert into private.inbox_chats (one_id, two_id, created_by)
    values (least(me, p_user), greatest(me, p_user), me)
    on conflict (one_id, two_id) do nothing returning id into v_id;
  if v_id is null then
    select id into v_id from private.inbox_chats
     where one_id = least(me, p_user) and two_id = greatest(me, p_user);
  end if;
  insert into private.inbox_members (chat_id, user_id) values (v_id, me), (v_id, p_user)
    on conflict do nothing;
  return v_id;
end $$;

-- ---- Groups ---------------------------------------------------------------

create or replace function private.inbox_event(p_chat bigint, p_user bigint, p_kind text, p_body text default '')
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.inbox_touch(p_chat, true);
  insert into private.inbox_messages (chat_id, user_id, kind, body)
    values (p_chat, p_user, p_kind, private.inbox_seal(p_body, private.inbox_key()));
end $$;

create or replace function private.inbox_add(p_chat bigint, p_by bigint, p_users bigint[])
returns void language plpgsql security definer set search_path = '' as $$
declare v_names text;
begin
  with new as (
    insert into private.inbox_members (chat_id, user_id, after_id, upto, marked)
      select p_chat, u.id, x.last, x.last, true from private.app_users u,
             (select coalesce(max(id), 0) as last from private.inbox_messages where chat_id = p_chat) x
       where u.id = any (p_users) and u.active
      on conflict do nothing returning user_id)
  select string_agg(u.full_name, ', ' order by u.full_name) into v_names
    from new join private.app_users u on u.id = new.user_id;
  if (select count(*) from private.inbox_members where chat_id = p_chat) > 200 then
    raise exception 'group_full' using errcode = '22023';
  end if;
  if v_names is not null then
    perform private.inbox_event(p_chat, p_by, 'group_added', v_names);
  end if;
end $$;

create or replace function private.inbox_group_name(p_name text) returns text
language plpgsql immutable set search_path = '' as $$
declare v text := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
begin
  if length(v) not between 1 and 60 then
    raise exception 'group_name' using errcode = '22023';
  end if;
  return v;
end $$;

-- A new group: whoever makes it manages it.
create or replace function public.inbox_group(p_token text, p_name text, p_users bigint[])
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.inbox_group_name(p_name);
  v_id bigint;
begin
  if not exists (select 1 from private.app_users where id = any (p_users) and id <> me and active) then
    raise exception 'group_empty' using errcode = '22023';
  end if;
  -- Pressed again because the answer got lost on the way: the group they
  -- made a moment ago, not a second one.
  perform pg_advisory_xact_lock(hashtextextended('inbox_group', me));
  select g.id into v_id from private.inbox_chats g
   where g.created_by = me and g.name = v_name
     and g.created_at > now() - interval '2 minutes'
     and (select array_agg(x.user_id order by x.user_id)
            from private.inbox_members x where x.chat_id = g.id)
       = (select array_agg(u.id order by u.id) from private.app_users u
           where u.id = me or (u.id = any (p_users) and u.active))
   limit 1;
  if v_id is not null then return v_id; end if;
  insert into private.inbox_chats (name, created_by) values (v_name, me) returning id into v_id;
  insert into private.inbox_members (chat_id, user_id, manager) values (v_id, me, true);
  -- Everyone sees how it began, also those added with it.
  insert into private.inbox_members (chat_id, user_id, marked)
    select v_id, u.id, true from private.app_users u
     where u.id = any (p_users) and u.id <> me and u.active limit 199;
  perform private.inbox_event(v_id, me, 'group_made', v_name);
  perform private.inbox_ring();
  return v_id;
end $$;

-- Changes a group: 'rename', 'add', 'remove', 'manager', 'member' (no
-- longer a manager) by its managers; 'leave' by anyone in it.
create or replace function public.inbox_group_change(p_token text, p_chat bigint, p_what text,
  p_users bigint[] default null, p_name text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  g private.inbox_chats;
  v_name text;
  v_one bigint := p_users[1];
begin
  -- One change at a time, so a group is never without a manager.
  select * into g from private.inbox_chats where id = p_chat for update;
  if g.name is null then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into m from private.inbox_members where chat_id = p_chat and user_id = m.user_id;
  if m.chat_id is null or (p_what <> 'leave' and not m.manager) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_what = 'rename' then
    v_name := private.inbox_group_name(p_name);
    if v_name <> g.name then
      update private.inbox_chats set name = v_name where id = p_chat;
      perform private.inbox_event(p_chat, m.user_id, 'group_renamed', v_name);
    end if;
  elsif p_what = 'add' then
    perform private.inbox_add(p_chat, m.user_id, p_users);
  elsif p_what in ('remove', 'manager', 'member') then
    select full_name into v_name from private.app_users u
      join private.inbox_members x on x.user_id = u.id and x.chat_id = p_chat
     where u.id = v_one;
    if v_name is null or (p_what = 'remove' and v_one = m.user_id) then
      raise exception 'unknown_user' using errcode = '22023';
    end if;
    if p_what = 'remove' then
      delete from private.inbox_members where chat_id = p_chat and user_id = v_one;
      perform private.inbox_event(p_chat, m.user_id, 'group_removed', v_name);
    else
      if p_what = 'member' and not exists (select 1 from private.inbox_members
           where chat_id = p_chat and manager and user_id <> v_one) then
        raise exception 'last_manager' using errcode = '22023';
      end if;
      update private.inbox_members set manager = p_what = 'manager'
       where chat_id = p_chat and user_id = v_one and manager <> (p_what = 'manager');
      if found then
        perform private.inbox_event(p_chat, m.user_id, 'group_' || p_what, v_name);
      end if;
    end if;
  elsif p_what = 'leave' then
    delete from private.inbox_members where chat_id = p_chat and user_id = m.user_id;
    if not exists (select 1 from private.inbox_members where chat_id = p_chat) then
      delete from private.inbox_chats where id = p_chat;
      return;
    end if;
    -- Never without a manager: then whoever has been in it longest.
    if not exists (select 1 from private.inbox_members where chat_id = p_chat and manager) then
      update private.inbox_members set manager = true
       where chat_id = p_chat and user_id = (
         select x.user_id from private.inbox_members x join private.app_users u on u.id = x.user_id
          where x.chat_id = p_chat order by u.active desc, x.joined_at, x.user_id limit 1);
    end if;
    perform private.inbox_event(p_chat, m.user_id, 'group_left');
  else
    raise exception 'bad_value' using errcode = '22023';
  end if;
  perform private.inbox_ring();
end $$;

-- The person's own settings for a chat (null: as it was).
create or replace function public.inbox_mine(p_token text, p_chat bigint, p_pinned boolean default null,
  p_muted boolean default null, p_archived boolean default null, p_marked boolean default null)
returns void language plpgsql security definer set search_path = '' as $$
declare m private.inbox_members := private.inbox_me(p_token, p_chat);
begin
  if p_marked = false then
    -- Read, without opening it.
    update private.inbox_members set upto = greatest(upto, coalesce(
        (select max(id) from private.inbox_messages where chat_id = p_chat), 0))
     where chat_id = p_chat and user_id = m.user_id;
    delete from public.report_notifications where dedupe = 'chat:' || p_chat || ':' || m.user_id;
  end if;
  update private.inbox_members set pinned = coalesce(p_pinned, pinned),
         muted = coalesce(p_muted, muted), archived = coalesce(p_archived, archived),
         marked = coalesce(p_marked, marked)
   where chat_id = p_chat and user_id = m.user_id;
end $$;

-- ---- Writing --------------------------------------------------------------

create or replace function public.inbox_file(p_token text, p_chat bigint, p_name text, p_mime text,
  p_data text, p_voice_ms int default null, p_wave int[] default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
  v_data bytea;
  v_name text := left(trim(coalesce(p_name, '')), 200);
  f private.inbox_files;
begin
  if length(v_name) = 0 then
    raise exception 'file_name_required' using errcode = '22023';
  end if;
  if private.risky_file_name(v_name) then
    raise exception 'blocked_file_type' using errcode = '22023';
  end if;
  begin
    v_data := decode(coalesce(p_data, ''), 'base64');
  exception when others then
    raise exception 'bad_file' using errcode = '22023';
  end;
  if length(v_data) = 0 or p_voice_ms < 0 or p_voice_ms > 900000
     or coalesce(array_length(p_wave, 1), 0) > 100 then
    raise exception 'bad_file' using errcode = '22023';
  end if;
  if length(v_data) > 10 * 1024 * 1024 then
    raise exception 'file_too_big' using errcode = '22023';
  end if;
  -- Left behind by a message that never went.
  delete from private.inbox_files where message_id is null and created_at < now() - interval '1 day';
  -- The online database is small; the rest of the app needs room too.
  if (select coalesce(sum(size), 0) from private.inbox_files) + length(v_data) > 250 * 1024 * 1024 then
    raise exception 'inbox_full' using errcode = '22023';
  end if;
  insert into private.inbox_files (chat_id, user_id, name, mime, size, data, voice_ms, wave)
    values (p_chat, m.user_id, private.inbox_seal(v_name, k),
            coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''), 'application/octet-stream'),
            length(v_data), private.inbox_seal_bytes(v_data, k), p_voice_ms,
            (select array_agg(least(greatest(coalesce(w, 0), 0), 100)::smallint order by n)
               from unnest(p_wave) with ordinality x(w, n)))
    returning * into f;
  return private.inbox_file_json(f, k);
end $$;

create or replace function public.inbox_file_get(p_token text, p_file bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
  f private.inbox_files;
begin
  select x.* into f from private.inbox_files x
    join private.inbox_members m on m.chat_id = x.chat_id and m.user_id = me
   where x.id = p_file and (x.message_id > m.after_id or (x.message_id is null and x.user_id = me));
  if f.id is null then
    raise exception 'unknown_file' using errcode = '22023';
  end if;
  return private.inbox_file_json(f, k) || jsonb_build_object('data',
    translate(encode(private.inbox_open_bytes(f.data, k), 'base64'), E'\n', ''));
end $$;

create or replace function public.inbox_send(p_token text, p_chat bigint, p_body text,
  p_reply bigint default null, p_files bigint[] default null, p_key text default null,
  p_card text default null, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  m private.inbox_members := private.inbox_me(p_token, p_chat);
  k text := private.inbox_key();
  v_body text := trim(coalesce(p_body, ''));
  v_card text := nullif(trim(coalesce(p_card, '')), '');
  v_files bigint[] := coalesce((select array_agg(distinct x) from unnest(p_files) x where x is not null), '{}');
  c private.inbox_messages;
  v_n int;
begin
  if private.inbox_closed(p_chat) then
    raise exception 'person_left' using errcode = '22023';
  end if;
  if length(v_body) > 4000 then
    raise exception 'comment_too_long' using errcode = '22023';
  end if;
  if length(v_body) = 0 and cardinality(v_files) = 0 and v_card is null then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if cardinality(v_files) > 10 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  -- Only what one may see oneself.
  if v_card is not null and (not private.inbox_link_ok(v_card)
       or not (private.inbox_card(p_token, v_card)->>'ok')::boolean) then
    raise exception 'bad_card' using errcode = '22023';
  end if;
  if p_reply is not null and not exists (select 1 from private.inbox_messages
       where id = p_reply and chat_id = p_chat and id > m.after_id and kind = 'comment') then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  perform private.inbox_touch(p_chat, true);
  insert into private.inbox_messages (chat_id, user_id, body, card, parent_id, sent_key)
    values (p_chat, m.user_id, private.inbox_seal(v_body, k), private.inbox_seal(v_card, k), p_reply,
            nullif(left(p_key, 64), ''))
    on conflict (user_id, sent_key) where sent_key is not null do nothing
    returning * into c;
  if c.id is not null then
    update private.inbox_files set message_id = c.id
     where id = any (v_files) and chat_id = p_chat and user_id = m.user_id and message_id is null;
    get diagnostics v_n = row_count;
    if v_n <> cardinality(v_files) then
      raise exception 'unknown_file' using errcode = '22023';
    end if;
    -- Back from the archive with something new, unless it's muted.
    update private.inbox_members set archived = false
     where chat_id = p_chat and archived and (not muted or user_id = m.user_id);
    perform private.inbox_tell(c, v_body);
    perform private.inbox_ring();
  end if;
  return public.inbox_chat(p_token, p_chat, null, c.id, false, p_count);
end $$;

create or replace function public.inbox_edit(p_token text, p_message bigint, p_body text, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  k text := private.inbox_key();
  v_body text := trim(coalesce(p_body, ''));
begin
  if c.user_id is distinct from me or c.forwarded then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_body) > 4000 then
    raise exception 'comment_too_long' using errcode = '22023';
  end if;
  if length(v_body) = 0 and c.card is null
     and not exists (select 1 from private.inbox_files where message_id = c.id) then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if v_body <> private.inbox_open(c.body, k) then
    perform private.inbox_touch(c.chat_id);
    update private.inbox_messages
       set body = private.inbox_seal(v_body, k), edited_at = now(),
           page = null, page_image = null, page_asked = null
     where id = c.id and deleted_at is null;
    perform private.inbox_ring();
  end if;
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

-- By whoever wrote it, or a manager of the group. Its place stays.
create or replace function public.inbox_delete(p_token text, p_message bigint, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  m private.inbox_members := private.inbox_me(p_token, c.chat_id);
begin
  if c.user_id is distinct from m.user_id and not m.manager then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  perform private.inbox_touch(c.chat_id);
  update private.inbox_messages
     set body = null, card = null, page = null, page_image = null, edited_at = null,
         forwarded = false, deleted_at = now(), deleted_by = m.user_id
   where id = c.id;
  delete from private.inbox_files where message_id = c.id;
  delete from private.inbox_reactions where message_id = c.id;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

create or replace function public.inbox_react(p_token text, p_message bigint, p_emoji text, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.inbox_messages := private.inbox_message(p_token, p_message);
begin
  if not coalesce(p_emoji = any (array['👍', '✅', '👀', '🎉', '❤️', '🙏']), false) then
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

-- Sends a message on, from a chat or a task's conversation ([p_from]:
-- 'chat' or 'task') to other chats and tasks, 5 in all.
create or replace function public.inbox_forward(p_token text, p_from text, p_message bigint,
  p_chats bigint[] default null, p_tasks bigint[] default null)
returns int language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  k text := private.inbox_key();
  v_chats bigint[] := coalesce((select array_agg(distinct x order by x) from unnest(p_chats) x where x is not null), '{}');
  v_tasks bigint[] := coalesce((select array_agg(distinct x order by x) from unnest(p_tasks) x where x is not null), '{}');
  c private.inbox_messages;
  t public.report_comments;
  n private.inbox_messages;
  s public.report_comments;
  v_body text;
  v_card text;
  v_one bigint;
begin
  if cardinality(v_chats) + cardinality(v_tasks) not between 1 and 5 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  if p_from = 'chat' then
    c := private.inbox_message(p_token, p_message);
    v_body := private.inbox_open(c.body, k);
    v_card := nullif(private.inbox_open(c.card, k), '');
    -- Not theirs to see: the words go, the link doesn't.
    if v_card is not null and not (private.inbox_card(p_token, v_card)->>'ok')::boolean then
      v_card := null;
    end if;
  elsif p_from = 'task' then
    t := private.chat_message(p_token, p_message);
    -- A file in Google Drive stays there: its name goes.
    v_body := concat_ws(E'\n', nullif(t.body, ''), (
      select string_agg('📎 ' || f.name, E'\n' order by f.id) from public.report_files f
       where f.comment_id = t.id and f.data is null));
  else
    raise exception 'bad_value' using errcode = '22023';
  end if;
  if v_body = '' and v_card is null and not exists (
       select 1 from private.inbox_files where message_id = c.id
       union all select 1 from public.report_files where comment_id = t.id and data is not null) then
    raise exception 'nothing_to_send' using errcode = '22023';
  end if;
  foreach v_one in array v_chats loop
    perform private.inbox_me(p_token, v_one);
    if private.inbox_closed(v_one) then
      raise exception 'person_left' using errcode = '22023';
    end if;
    perform private.inbox_touch(v_one, true);
    insert into private.inbox_messages (chat_id, user_id, body, card, forwarded)
      values (v_one, me, private.inbox_seal(v_body, k), private.inbox_seal(v_card, k), true) returning * into n;
    insert into private.inbox_files (chat_id, user_id, message_id, name, mime, size, data, voice_ms, wave)
      select v_one, me, n.id, f.name, f.mime, f.size, f.data, f.voice_ms, f.wave
        from private.inbox_files f where f.message_id = c.id order by f.id;
    insert into private.inbox_files (chat_id, user_id, message_id, name, mime, size, data, voice_ms, wave)
      select v_one, me, n.id, private.inbox_seal(f.name, k), f.mime, f.size,
             private.inbox_seal_bytes(f.data, k), f.voice_ms, f.wave
        from public.report_files f where f.comment_id = t.id and f.data is not null order by f.id;
    update private.inbox_members set archived = false
     where chat_id = v_one and archived and (not muted or user_id = me);
    -- (Those named in it aren't told again.)
    perform private.inbox_tell(n, '');
  end loop;
  if (select coalesce(sum(size), 0) from private.inbox_files) > 250 * 1024 * 1024 then
    raise exception 'inbox_full' using errcode = '22023';
  end if;
  foreach v_one in array v_tasks loop
    perform private.chat_task(p_token, v_one);
    -- A task's conversation has no cards: the link goes along.
    v_body := concat_ws(E'\n', nullif(v_body, ''), v_card);
    v_card := null;
    if length(v_body) > 1000 then
      raise exception 'comment_too_long' using errcode = '22023';
    end if;
    insert into public.report_comments (report_id, user_id, body, forwarded)
      values (v_one, me, v_body, true) returning * into s;
    insert into public.report_files (report_id, user_id, name, mime, size, data, chat, comment_id, voice_ms, wave)
      select v_one, me, private.inbox_open(f.name, k), f.mime, f.size, private.inbox_open_bytes(f.data, k),
             true, s.id, f.voice_ms, f.wave
        from private.inbox_files f where f.message_id = c.id order by f.id;
    insert into public.report_files (report_id, user_id, name, mime, size, data, chat, comment_id, voice_ms, wave)
      select v_one, me, f.name, f.mime, f.size, f.data, true, s.id, f.voice_ms, f.wave
        from public.report_files f where f.comment_id = t.id and f.data is not null order by f.id;
    if (select count(*) from public.report_files where report_id = v_one and chat) > 200 then
      raise exception 'too_many_files' using errcode = '22023';
    end if;
    perform private.chat_tell(s, false);
  end loop;
  perform private.inbox_ring();
  return cardinality(v_chats) + cardinality(v_tasks);
end $$;

-- Messages with [p_words] in them, the newest first (among the newest 5000
-- in the person's chats).
create or replace function public.inbox_search(p_token text, p_words text)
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
               where c.kind = 'comment' and c.deleted_at is null
               order by c.id desc limit 5000) y
             where position(q in lower(y.body)) > 0 or position(q in lower(y.words)) > 0
             order by y.id desc limit 40) z), '[]'::jsonb);
end $$;

-- ---- A link's page --------------------------------------------------------

-- For the link-preview function, as public.link_preview_ask; what it finds
-- is kept with the message, encrypted.
create or replace function public.inbox_page_ask(p_token text, p_message bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  v_url text := private.first_link(private.inbox_open(c.body, private.inbox_key()));
begin
  if v_url is null then return null; end if;
  update private.inbox_messages set page_asked = now()
   where id = c.id and page is null and (page_asked is null or page_asked < now() - interval '1 hour');
  return case when found then v_url end;
end $$;

create or replace function public.inbox_page_save(p_message bigint, p_url text, p_title text, p_about text,
  p_image text default null, p_mime text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  k text := private.inbox_key();
  c private.inbox_messages;
begin
  select * into c from private.inbox_messages where id = p_message and deleted_at is null;
  -- Changed or deleted meanwhile; or nothing found.
  if c.id is null or private.first_link(private.inbox_open(c.body, k)) is distinct from p_url
     or trim(coalesce(p_title, '')) = '' then
    return;
  end if;
  perform private.inbox_touch(c.chat_id);
  update private.inbox_messages
     set page = private.inbox_seal(jsonb_build_object('url', p_url, 'title', left(trim(p_title), 200),
                  'about', left(trim(coalesce(p_about, '')), 300))::text, k),
         page_image = case when length(p_image) between 1 and 400000
                           then private.inbox_seal_bytes(decode(p_image, 'base64'), k) end
   where id = c.id;
end $$;

create or replace function public.inbox_page_picture(p_token text, p_message bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare c private.inbox_messages := private.inbox_message(p_token, p_message);
begin
  return translate(encode(private.inbox_open_bytes(c.page_image, private.inbox_key()), 'base64'), E'\n', '');
end $$;

-- ---- Who may call ---------------------------------------------------------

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
