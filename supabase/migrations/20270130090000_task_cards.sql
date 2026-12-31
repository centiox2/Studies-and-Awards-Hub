-- What is shared, after the Inbox's first days.
--
-- * A payment's number is made on the device and has 16 digits: a link to
--   one took 15 at most, so no payment could be shared.
-- * A message in a task's conversation can carry a card too (a task, a
--   payment, a record, a student...), as one in the Inbox does: only the
--   link is kept, and each reader sees of it what is theirs to see.
--
-- Versions of the app from before this one keep working: they send no card.
-- Safe to run again.

create or replace function private.inbox_link_ok(p_link text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(length(p_link) <= 300 and p_link ~ ('^sahub://('
    || 'task/[1-9][0-9]{0,14}|table/[1-9][0-9]{0,14}(/rec[A-Za-z0-9]{14})?'
    || '|student/rec[A-Za-z0-9]{3,30}|client/[^/\s]{1,250}|news/[1-9][0-9]{0,14}'
    || '|payment/[1-9][0-9]{0,17}|revenue/[0-9]{4}-[0-9]{2}-[0-9]{2}/[0-9]{4}-[0-9]{2}-[0-9]{2}|page/[A-Za-z]{1,30})$'), false);
$$;

-- Nothing is "not null": a backup from before has none of these.
alter table public.report_comments add column if not exists card text;

create or replace function private.comment_words(c public.report_comments) returns text
language sql stable security definer set search_path = '' as $$
  select left(concat_ws(' ', (
      select string_agg(case when f.voice_ms is not null
                               then '🎤 Voice message (' || private.clock_text(f.voice_ms) || ')'
                             when f.mime like 'image/%' then '📷 Photo'
                             else '📎 ' || f.name end, ', ' order by f.id)
        from public.report_files f where f.comment_id = c.id),
      nullif(private.inbox_card_word(c.card), ''), nullif(c.body, '')), 1000);
$$;

drop function if exists private.chat_messages(bigint);
create or replace function private.chat_messages(p_token text, p_report bigint) returns jsonb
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
      'card', case when c.card is not null then private.inbox_card(p_token, c.card) end,
      'link', case when l.title <> '' then jsonb_build_object('url', l.url, 'title', l.title,
                  'about', l.about, 'image', l.image is not null) end) order by c.id), '[]'::jsonb)
    from public.report_comments c
    left join private.app_users u on u.id = c.user_id
    left join private.link_previews l on l.url = private.first_link(c.body)
   where c.report_id = p_report;
$$;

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
  v_messages := private.chat_messages(p_token, p_report);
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

-- One function, whose card may be left out: two would leave the online
-- database not knowing which one is asked for.
drop function if exists public.task_chat_send(text, bigint, text, bigint, bigint[], text);
create or replace function public.task_chat_send(p_token text, p_report bigint, p_body text,
  p_reply bigint default null, p_files bigint[] default null, p_key text default null,
  p_card text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_body text := trim(coalesce(p_body, ''));
  v_card text := nullif(trim(coalesce(p_card, '')), '');
  v_files bigint[] := coalesce((select array_agg(distinct x) from unnest(p_files) x where x is not null), '{}');
  c public.report_comments;
  v_n int;
begin
  perform private.chat_task(p_token, p_report);
  if length(v_body) > 1000 then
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
  if p_reply is not null and not exists (select 1 from public.report_comments
       where id = p_reply and report_id = p_report and kind = 'comment') then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  insert into public.report_comments (report_id, user_id, body, card, parent_id, sent_key)
    values (p_report, me, v_body, v_card, p_reply, nullif(left(p_key, 64), ''))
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
  if length(v_body) = 0 and c.card is null and not exists (select 1 from public.report_files where comment_id = c.id) then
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

create or replace function private.chat_remove(p_user bigint, p_comment bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.report_comments c
     set body = '', card = null, deleted_at = now(), deleted_by = p_user, edited_at = null, forwarded = null
   where c.id = p_comment and c.kind = 'comment' and c.deleted_at is null
     and (c.user_id = p_user or (select role from private.app_users where id = p_user) = 'admin');
  if not found then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.report_files where comment_id = p_comment;
  delete from private.report_comment_reactions where comment_id = p_comment;
end $$;

create or replace function public.task_chat_forward(p_token text, p_comment bigint, p_reports bigint[])
returns int language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments := private.chat_message(p_token, p_comment);
  v_to bigint[] := coalesce((select array_agg(distinct x order by x) from unnest(p_reports) x where x is not null), '{}');
  v_one bigint;
  n public.report_comments;
  v_card text := c.card;
begin
  -- Not theirs to see: the words go, the link doesn't.
  if v_card is not null and not (private.inbox_card(p_token, v_card)->>'ok')::boolean then
    v_card := null;
    if c.body = '' and not exists (select 1 from public.report_files where comment_id = c.id) then
      raise exception 'nothing_to_send' using errcode = '22023';
    end if;
  end if;
  if cardinality(v_to) not between 1 and 5 then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  foreach v_one in array v_to loop
    perform private.chat_task(p_token, v_one);
    insert into public.report_comments (report_id, user_id, body, card, forwarded)
      values (v_one, me, c.body, v_card, true) returning * into n;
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

-- (Both ways, a card goes along as a card.)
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
  elsif p_from = 'task' then
    t := private.chat_message(p_token, p_message);
    -- A file in Google Drive stays there: its name goes.
    v_body := concat_ws(E'\n', nullif(t.body, ''), (
      select string_agg('📎 ' || f.name, E'\n' order by f.id) from public.report_files f
       where f.comment_id = t.id and f.data is null));
    v_card := t.card;
  else
    raise exception 'bad_value' using errcode = '22023';
  end if;
  -- Not theirs to see: the words go, the link doesn't.
  if v_card is not null and not (private.inbox_card(p_token, v_card)->>'ok')::boolean then
    v_card := null;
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
    if length(v_body) > 1000 then
      raise exception 'comment_too_long' using errcode = '22023';
    end if;
    insert into public.report_comments (report_id, user_id, body, card, forwarded)
      values (v_one, me, v_body, v_card, true) returning * into s;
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

revoke all on function private.inbox_link_ok(text), private.comment_words(public.report_comments),
  private.chat_messages(text, bigint), private.chat_remove(bigint, bigint),
  public.task_chat(text, bigint, text, bigint, boolean),
  public.task_chat_send(text, bigint, text, bigint, bigint[], text, text),
  public.task_chat_edit(text, bigint, text), public.task_chat_forward(text, bigint, bigint[]),
  public.inbox_forward(text, text, bigint, bigint[], bigint[])
  from public, anon, authenticated;
grant execute on function
  public.task_chat(text, bigint, text, bigint, boolean),
  public.task_chat_send(text, bigint, text, bigint, bigint[], text, text),
  public.task_chat_edit(text, bigint, text), public.task_chat_forward(text, bigint, bigint[]),
  public.inbox_forward(text, text, bigint, bigint[], bigint[])
  to anon, authenticated;
