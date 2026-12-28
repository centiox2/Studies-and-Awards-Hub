-- A task's conversation, as a chat:
--
-- * photos, files and voice messages in a message (report_files.comment_id;
--   the task's own Files list doesn't have them),
-- * an answer quotes any message (an answer to an answer too),
-- * a message is edited (marked), deleted (its place stays) and forwarded,
-- * who has read up to where, and who is typing,
-- * a link's page: its title, what it's about and its picture, read by the
--   link-preview function.
--
-- Versions of the app from before this one keep working: report_comments
-- gives them words for what they can't show. Safe to run again.

-- Nothing is "not null": a backup from before has none of these.
alter table public.report_comments add column if not exists edited_at timestamptz;
alter table public.report_comments add column if not exists deleted_at timestamptz;
alter table public.report_comments add column if not exists deleted_by bigint;
alter table public.report_comments add column if not exists forwarded boolean;
-- The sender's own name for it: sent twice, it's there once.
alter table public.report_comments add column if not exists sent_key text;
create unique index if not exists report_comments_sent_key
  on public.report_comments (user_id, sent_key) where sent_key is not null;
-- One with only a photo, or deleted, has no words. The functions check it.
alter table public.report_comments drop constraint if exists report_comments_body_check;
alter table public.report_comments add constraint report_comments_body_check
  check (length(body) <= 1000);

alter table public.report_files add column if not exists chat boolean not null default false;
alter table public.report_files add column if not exists comment_id bigint
  references public.report_comments(id) on delete cascade;
alter table public.report_files add column if not exists voice_ms int;
-- How loud it is along the way, 0 to 100.
alter table public.report_files add column if not exists wave smallint[];
create index if not exists report_files_comment
  on public.report_files (comment_id) where comment_id is not null;

create table if not exists private.task_reads (
  report_id bigint not null references public.activity_reports(id) on delete cascade,
  user_id bigint not null references private.app_users(id) on delete cascade,
  -- The last message they've seen.
  upto bigint not null default 0,
  typing_at timestamptz,
  primary key (report_id, user_id));
create index if not exists task_reads_user on private.task_reads (user_id);
alter table private.task_reads enable row level security;

create table if not exists private.link_previews (
  url text primary key,
  title text not null default '',
  about text not null default '',
  image bytea,
  image_mime text,
  -- Null while it's being read.
  read_at timestamptz,
  asked_at timestamptz not null default now());
alter table private.link_previews enable row level security;
revoke all on private.task_reads, private.link_previews from public, anon, authenticated;

-- ---- Words and parts ------------------------------------------------------

-- The first web address in a message.
create or replace function private.first_link(p_body text) returns text
language sql immutable set search_path = '' as $$
  select left(rtrim(substring(coalesce(p_body, '') from 'https?://[^\s<>"]+'), '.,;:!?)]}'''), 1000);
$$;

create or replace function private.clock_text(p_ms int) returns text
language sql immutable set search_path = '' as $$
  select (greatest(coalesce(p_ms, 0), 0) / 60000)::text || ':'
      || lpad(((greatest(coalesce(p_ms, 0), 0) / 1000) % 60)::text, 2, '0');
$$;

-- What a message says, in words: for notifications, and versions of the app
-- from before.
create or replace function private.comment_words(c public.report_comments) returns text
language sql stable security definer set search_path = '' as $$
  select left(concat_ws(' ', (
      select string_agg(case when f.voice_ms is not null
                               then '🎤 Voice message (' || private.clock_text(f.voice_ms) || ')'
                             when f.mime like 'image/%' then '📷 Photo'
                             else '📎 ' || f.name end, ', ' order by f.id)
        from public.report_files f where f.comment_id = c.id), nullif(c.body, '')), 1000);
$$;

create or replace function private.chat_messages(p_report bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'body', c.body, 'kind', c.kind, 'created_at', c.created_at,
      'user_id', c.user_id, 'user_name', u.full_name, 'parent_id', c.parent_id,
      'edited_at', c.edited_at, 'deleted', c.deleted_at is not null,
      'deleted_by', c.deleted_by, 'forwarded', coalesce(c.forwarded, false),
      'reactions', private.comment_reactions_json(c.id),
      'files', coalesce((select jsonb_agg(private.report_file_json(f)
                    || jsonb_build_object('voice_ms', f.voice_ms, 'wave', to_jsonb(f.wave)) order by f.id)
                  from public.report_files f where f.comment_id = c.id), '[]'::jsonb),
      'link', case when l.title <> '' then jsonb_build_object('url', l.url, 'title', l.title,
                  'about', l.about, 'image', l.image is not null) end) order by c.id), '[]'::jsonb)
    from public.report_comments c
    left join private.app_users u on u.id = c.user_id
    left join private.link_previews l on l.url = private.first_link(c.body)
   where c.report_id = p_report;
$$;

-- Whoever is on a task: who does it, gave it, reviews it and helps.
create or replace function private.task_people(r public.activity_reports)
returns table (user_id bigint, place int)
language sql stable security definer set search_path = '' as $$
  select x.id, min(x.n)::int from (
      select r.user_id as id, 1 as n
      union all select r.assigned_by, 2
      union all select r.reviewer_id, 3
      union all select unnest(r.more_reviewers), 4
      union all select k.user_id, 5 from public.activity_collaborators k where k.report_id = r.id) x
    join private.app_users u on u.id = x.id and u.active
   group by x.id;
$$;

-- The task of a request, when the person may see it.
create or replace function private.chat_task(p_token text, p_report bigint)
returns public.activity_reports
language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return r;
end $$;

-- A message, when the person may see its task and it's something someone
-- wrote that is still there.
create or replace function private.chat_message(p_token text, p_comment bigint)
returns public.report_comments
language plpgsql security definer set search_path = '' as $$
declare c public.report_comments;
begin
  select * into c from public.report_comments where id = p_comment;
  if c.id is null then
    perform private.token_user(p_token);
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  perform private.chat_task(p_token, c.report_id);
  if c.kind <> 'comment' or c.deleted_at is not null then
    raise exception 'not_a_comment' using errcode = '22023';
  end if;
  return c;
end $$;

-- Tells whoever a message is for: everyone on the task who heard of
-- comments before, who it answers, and anyone else named in it who may see
-- the task ([p_names]; edited, those not named before).
create or replace function private.chat_tell(c public.report_comments, p_names boolean, p_was text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  r public.activity_reports;
  v_words text := private.comment_words(c);
  v_told bigint[] := '{}';
  m record;
begin
  select * into r from public.activity_reports where id = c.report_id;
  if p_was is null then
    for m in
      select distinct x.id from (
          select r.user_id as id union all select r.assigned_by union all select r.reviewed_by
          union all select k.user_id from public.activity_collaborators k where k.report_id = r.id
          union all select p.user_id from public.report_comments p where p.id = c.parent_id) x
       where x.id is not null
    loop
      v_told := v_told || m.id;
      if private.can_see_task(m.id, r) then
        perform private.notify(m.id, 'comment', r.id, c.user_id, v_words);
      end if;
    end loop;
  end if;
  if not p_names then return; end if;
  for m in
    select distinct au.id
      from regexp_matches(c.body, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where not (au.id = any(v_told))
       and not exists (select 1 from regexp_matches(coalesce(p_was, ''),
                         '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') o(g)
                        where lower(o.g[1]) = lower(x.g[1]))
  loop
    if private.can_see_task(m.id, r) then
      perform private.notify(m.id, 'mention', r.id, c.user_id, v_words);
    end if;
  end loop;
end $$;

-- ---- The conversation -----------------------------------------------------

-- The conversation, who has read up to where and who is typing. [p_known]:
-- the stamp of the messages the app has; when it's still that, they aren't
-- sent again. [p_seen]: the last message the person has on their screen.
-- [p_typing]: they're typing (or have stopped).
create or replace function public.task_chat(p_token text, p_report bigint,
  p_known text default null, p_seen bigint default null, p_typing boolean default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports := private.chat_task(p_token, p_report);
  v_messages jsonb;
  v_stamp text;
  v_seen bigint;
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
  v_messages := private.chat_messages(p_report);
  v_stamp := md5(v_messages::text);
  return jsonb_build_object(
    'stamp', v_stamp,
    'messages', case when v_stamp is distinct from p_known then v_messages end,
    'upto', coalesce((select upto from private.task_reads where report_id = p_report and user_id = me), 0),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', p.user_id, 'name', u.full_name,
                            'upto', coalesce(t.upto, 0)) order by p.place, p.user_id)
                          from private.task_people(r) p
                          join private.app_users u on u.id = p.user_id
                          left join private.task_reads t on t.report_id = p_report and t.user_id = p.user_id),
                       '[]'::jsonb),
    'typing', coalesce((select jsonb_agg(jsonb_build_object('id', t.user_id, 'name', u.full_name) order by t.typing_at)
                          from private.task_reads t join private.app_users u on u.id = t.user_id
                         where t.report_id = p_report and t.user_id <> me
                           and t.typing_at > now() - interval '12 seconds'), '[]'::jsonb));
end $$;

-- A photo, file or voice message on its way: it belongs to a message once
-- that's sent (left behind, it goes after a day).
create or replace function public.task_chat_file(p_token text, p_report bigint, p_name text,
  p_mime text, p_data text, p_voice_ms int default null, p_wave int[] default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_data bytea;
  v_name text := left(trim(coalesce(p_name, '')), 200);
  f public.report_files;
begin
  perform private.chat_task(p_token, p_report);
  perform 1 from public.activity_reports where id = p_report for update;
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
  delete from public.report_files
   where chat and comment_id is null and created_at < now() - interval '1 day';
  if (select count(*) from public.report_files where report_id = p_report and chat) >= 200 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  insert into public.report_files (report_id, user_id, name, mime, size, data, chat, voice_ms, wave)
    values (p_report, me, v_name,
            coalesce(nullif(left(trim(coalesce(p_mime, '')), 120), ''), 'application/octet-stream'),
            length(v_data), v_data, true, p_voice_ms,
            (select array_agg(least(greatest(coalesce(w, 0), 0), 100)::smallint order by n)
               from unnest(p_wave) with ordinality x(w, n)))
    returning * into f;
  return private.report_file_json(f) || jsonb_build_object('voice_ms', f.voice_ms, 'wave', to_jsonb(f.wave));
end $$;

create or replace function public.task_chat_send(p_token text, p_report bigint, p_body text,
  p_reply bigint default null, p_files bigint[] default null, p_key text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_body text := trim(coalesce(p_body, ''));
  v_files bigint[] := coalesce((select array_agg(distinct x) from unnest(p_files) x where x is not null), '{}');
  c public.report_comments;
  v_n int;
begin
  perform private.chat_task(p_token, p_report);
  if length(v_body) > 1000 then
    raise exception 'comment_too_long' using errcode = '22023';
  end if;
  if length(v_body) = 0 and cardinality(v_files) = 0 then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if cardinality(v_files) > 10 then
    raise exception 'too_many_files' using errcode = '22023';
  end if;
  if p_reply is not null and not exists (select 1 from public.report_comments
       where id = p_reply and report_id = p_report and kind = 'comment') then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  insert into public.report_comments (report_id, user_id, body, parent_id, sent_key)
    values (p_report, me, v_body, p_reply, nullif(left(p_key, 64), ''))
    on conflict (user_id, sent_key) where sent_key is not null do nothing
    returning * into c;
  if c.id is not null then
    update public.report_files set comment_id = c.id
     where id = any(v_files) and report_id = p_report and user_id = me
       and chat and comment_id is null;
    get diagnostics v_n = row_count;
    if v_n <> cardinality(v_files) then
      raise exception 'unknown_file' using errcode = '22023';
    end if;
    perform private.chat_tell(c, true);
  end if;
  return public.task_chat(p_token, p_report, null, c.id, false);
end $$;

create or replace function public.task_chat_edit(p_token text, p_comment bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments := private.chat_message(p_token, p_comment);
  v_was text;
  v_body text := trim(coalesce(p_body, ''));
begin
  if c.user_id is distinct from me or coalesce(c.forwarded, false) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if length(v_body) > 1000 then
    raise exception 'comment_too_long' using errcode = '22023';
  end if;
  if length(v_body) = 0 and not exists (select 1 from public.report_files where comment_id = c.id) then
    raise exception 'description_required' using errcode = '22023';
  end if;
  if v_body <> c.body then
    v_was := c.body;
    update public.report_comments set body = v_body, edited_at = now()
     where id = c.id and deleted_at is null returning * into c;
    if c.id is not null then
      perform private.chat_tell(c, true, v_was);
    end if;
  end if;
  return public.task_chat(p_token, (select report_id from public.report_comments where id = p_comment));
end $$;

-- Its words, files and reactions go; that there was one stays, so answers
-- to it still make sense.
create or replace function private.chat_remove(p_user bigint, p_comment bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.report_comments c
     set body = '', deleted_at = now(), deleted_by = p_user, edited_at = null, forwarded = null
   where c.id = p_comment and c.kind = 'comment' and c.deleted_at is null
     and (c.user_id = p_user or (select role from private.app_users where id = p_user) = 'admin');
  if not found then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.report_files where comment_id = p_comment;
  delete from private.report_comment_reactions where comment_id = p_comment;
end $$;

create or replace function public.task_chat_delete(p_token text, p_comment bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments := private.chat_message(p_token, p_comment);
begin
  perform private.chat_remove(me, c.id);
  return public.task_chat(p_token, c.report_id);
end $$;

create or replace function public.task_chat_react(p_token text, p_comment bigint, p_emoji text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.report_comments := private.chat_message(p_token, p_comment);
begin
  perform public.report_comment_react(p_token, c.id, p_emoji);
  return public.task_chat(p_token, c.report_id);
end $$;

-- Sends a message on to other tasks (its words and files), as the person's
-- own. Those named in it aren't told again.
create or replace function public.task_chat_forward(p_token text, p_comment bigint, p_reports bigint[])
returns int language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments := private.chat_message(p_token, p_comment);
  v_to bigint[] := coalesce((select array_agg(distinct x order by x) from unnest(p_reports) x where x is not null), '{}');
  v_one bigint;
  n public.report_comments;
begin
  if cardinality(v_to) not between 1 and 5 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  foreach v_one in array v_to loop
    perform private.chat_task(p_token, v_one);
    insert into public.report_comments (report_id, user_id, body, forwarded)
      values (v_one, me, c.body, true) returning * into n;
    insert into public.report_files (report_id, user_id, name, mime, size, data, drive_id, linked,
                                     chat, comment_id, voice_ms, wave)
      select v_one, me, f.name, f.mime, f.size, f.data, f.drive_id, f.linked, true, n.id, f.voice_ms, f.wave
        from public.report_files f where f.comment_id = c.id order by f.id;
    if (select count(*) from public.report_files where report_id = v_one and chat) > 200 then
      raise exception 'too_many_files' using errcode = '22023';
    end if;
    perform private.chat_tell(n, false);
  end loop;
  return cardinality(v_to);
end $$;

-- ---- A link's page --------------------------------------------------------

-- The link of a message that is still to be read (null: nothing to do). For
-- the link-preview function: only a link someone really sent, to somebody
-- who may see it.
create or replace function public.link_preview_ask(p_token text, p_comment bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare
  c public.report_comments := private.chat_message(p_token, p_comment);
  v_url text := private.first_link(c.body);
begin
  if v_url is null then return null; end if;
  insert into private.link_previews as l (url) values (v_url)
    on conflict (url) do update set asked_at = now()
      -- Read a week ago, or given up on.
      where l.asked_at < now() - case when l.title <> '' then interval '7 days' else interval '1 hour' end
    returning l.url into v_url;
  return v_url;
end $$;

create or replace function public.link_preview_save(p_url text, p_title text, p_about text,
  p_image text default null, p_mime text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update private.link_previews
     set title = left(trim(coalesce(p_title, '')), 200),
         about = left(trim(coalesce(p_about, '')), 300),
         image = case when length(p_image) <= 400000 then decode(p_image, 'base64') end,
         image_mime = left(p_mime, 40), read_at = now()
   where url = p_url;
end $$;

create or replace function public.task_chat_picture(p_token text, p_comment bigint)
returns text language plpgsql security definer set search_path = '' as $$
declare c public.report_comments := private.chat_message(p_token, p_comment);
begin
  return (select encode(image, 'base64') from private.link_previews
           where url = private.first_link(c.body));
end $$;

-- ---- Versions of the app from before --------------------------------------

-- As in 20270107090000_task_templates_comments.sql: without the deleted
-- ones, words for a photo, and answers one level deep.
create or replace function public.report_comments(p_token text, p_report bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null or not private.can_see_task(me, r) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    with recursive up as (
        select c.id, c.parent_id as root from public.report_comments c
         where c.report_id = p_report and c.parent_id is not null
        union all
        select u.id, p.parent_id from up u join public.report_comments p on p.id = u.root
         where p.parent_id is not null),
      roots as (select id, min(root) as root from up group by id)
    select jsonb_agg(jsonb_build_object(
      'id', c.id, 'body', case when c.kind = 'comment' then private.comment_words(c) else c.body end,
      'kind', c.kind, 'created_at', c.created_at,
      'user_id', c.user_id, 'parent_id', x.root, 'reactions', private.comment_reactions_json(c.id),
      'user_name', (select full_name from private.app_users where id = c.user_id))
      order by c.id)
    from public.report_comments c left join roots x on x.id = c.id
    where c.report_id = p_report and c.deleted_at is null), '[]'::jsonb);
end $$;

create or replace function public.report_comment_delete(p_token text, p_comment bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  if exists (select 1 from public.report_comments
              where id = p_comment and kind = 'comment' and deleted_at is null) then
    perform private.chat_remove(me, p_comment);
  end if;
end $$;

-- A message's file goes with its message.
create or replace function public.report_file_delete(p_token text, p_file bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  f public.report_files;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into f from public.report_files where id = p_file for update;
  if f.id is null then return; end if;
  if f.comment_id is not null or not (f.user_id = me
          or (select role from private.app_users where id = me) = 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.report_files where id = p_file;
end $$;

-- The task's own files and counts leave the conversation's out, and Team
-- today says what a photo or a voice message is.
do $$
declare
  v record;
begin
  for v in select * from (values
      ('public.report_files(text,bigint)', 'where f.report_id = p_report)', 'where f.report_id = p_report and not f.chat)'),
      ('public.report_file_add(text,bigint,text,text,text)', 'where report_id = p_report) >= 20', 'where report_id = p_report and not chat) >= 20'),
      ('public.drive_task_file_add(text,bigint,text,text,integer,text)', 'where report_id = p_report) >= 20', 'where report_id = p_report and not chat) >= 20'),
      ('public.drive_task_file_link(text,bigint,text,text,bigint,text)', 'where report_id = p_report) >= 20', 'where report_id = p_report and not chat) >= 20'),
      ('private.report_json(public.activity_reports)', 'where f.report_id = r.id)', 'where f.report_id = r.id and not f.chat)'),
      ('private.report_json(public.activity_reports)', 'where c.report_id = r.id and c.kind = ''comment'')', 'where c.report_id = r.id and c.kind = ''comment'' and c.deleted_at is null)'),
      ('public.team_activity(text,date)', 'left(c.body, 140)', 'left(case when c.kind = ''comment'' then private.comment_words(c) else c.body end, 140)'),
      ('public.team_activity(text,date)', 'where c.created_at >= t0 and c.created_at < t1', 'where c.deleted_at is null and c.created_at >= t0 and c.created_at < t1')
    ) x(f, was, now)
  loop
    if to_regprocedure(v.f) is not null and position(v.now in pg_get_functiondef(v.f::regprocedure)) = 0 then
      perform private.patch_function(v.f::regprocedure, array[array[v.was, v.now]]);
    end if;
  end loop;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname, p.proname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('first_link', 'clock_text', 'comment_words',
                    'chat_messages', 'task_people', 'chat_task', 'chat_message', 'chat_tell', 'chat_remove')
               or n.nspname = 'public' and p.proname in ('task_chat', 'task_chat_file', 'task_chat_send',
                    'task_chat_edit', 'task_chat_delete', 'task_chat_react', 'task_chat_forward',
                    'task_chat_picture', 'link_preview_ask', 'link_preview_save')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'link_preview%' then
      execute format('grant execute on function %s to service_role', f.sig);
    elsif f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
