-- The Inbox, after its first days in use.
--
-- * One payment can be shared in a chat (sahub://payment/<number>), shown
--   only to those who see money, as a period of revenue is.
-- * Who is writing shows in the list of chats too: public.inbox_ping has a
--   second row that is touched when someone starts or stops, and
--   public.inbox_typing says where. The row says nothing itself. Apps from
--   before this read their list again when it's touched, as for a message.

do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.inbox_ping'::regclass and contype = 'c' loop
    execute format('alter table public.inbox_ping drop constraint %I', c);
  end loop;
end $$;
alter table public.inbox_ping add constraint inbox_ping_id_check check (id in (1, 2));
insert into public.inbox_ping (id) values (2) on conflict (id) do nothing;

create or replace function private.inbox_ring_typing() returns void
language sql security definer set search_path = '' as $$
  update public.inbox_ping set at = clock_timestamp() where id = 2;
$$;

create or replace function private.inbox_link_ok(p_link text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(length(p_link) <= 300 and p_link ~ ('^sahub://('
    || 'task/[1-9][0-9]{0,14}|table/[1-9][0-9]{0,14}(/rec[A-Za-z0-9]{14})?'
    || '|student/rec[A-Za-z0-9]{3,30}|client/[^/\s]{1,250}|news/[1-9][0-9]{0,14}'
    || '|payment/[1-9][0-9]{0,14}|revenue/[0-9]{4}-[0-9]{2}-[0-9]{2}/[0-9]{4}-[0-9]{2}-[0-9]{2}|page/[A-Za-z]{1,30})$'), false);
$$;

create or replace function private.inbox_card_word(p_link text) returns text
language sql immutable set search_path = '' as $$
  select case split_part(split_part(coalesce(p_link, ''), '://', 2), '/', 1)
    when 'task' then '📋 Task' when 'table' then '📇 Record from Tables'
    when 'student' then '🎓 Student' when 'client' then '🎓 Client'
    when 'news' then '📰 News' when 'revenue' then '💰 Revenue' when 'payment' then '💳 Payment'
    when 'page' then '📄 Page' else '' end;
$$;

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
  elsif v_kind = 'payment' then
    if private.token_sees_money(p_token) then
      select jsonb_build_object('title', e.note, 'about', coalesce(e.purpose, ''),
               'cents', e.amount_cents, 'date', e.date, 'at', e.created_at) into o
        from public.revenue_entries e where e.id = v_id::bigint;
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

-- As before, and says when someone starts or stops writing.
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

-- Who is writing now, in the chats this person is in: {chat, names}.
create or replace function public.inbox_typing(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('chat', z.chat_id, 'names', z.names))
    from (select t.chat_id, jsonb_agg(u.full_name order by t.typing_at) as names
            from private.inbox_members m
            join private.inbox_members t on t.chat_id = m.chat_id and t.user_id <> me
                 and t.typing_at > now() - interval '12 seconds'
            join private.app_users u on u.id = t.user_id
           where m.user_id = me
           group by t.chat_id) z), '[]'::jsonb);
end $$;

revoke all on function private.inbox_ring_typing(), private.inbox_link_ok(text),
  private.inbox_card_word(text), private.inbox_card(text, text),
  public.inbox_chat(text, bigint, text, bigint, boolean, int), public.inbox_typing(text)
  from public, anon, authenticated;
grant execute on function public.inbox_chat(text, bigint, text, bigint, boolean, int),
  public.inbox_typing(text) to anon, authenticated;
