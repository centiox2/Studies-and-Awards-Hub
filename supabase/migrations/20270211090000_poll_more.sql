-- More that a poll can do, all of it chosen by whoever asks:
-- * it ends by itself at a time;
-- * who chose what is kept from everyone in the chat (the counts are not);
-- * others may add an answer.
-- It's kept with the poll's question and answers, encrypted, so no table
-- changes. Older apps go on working: for a poll whose votes are hidden they
-- get numbers that are nobody's, and "Someone".
-- Safe to run again; changes no data.

create or replace function private.inbox_poll_over(c private.inbox_messages, v jsonb)
returns boolean language sql stable set search_path = '' as $$
  select c.poll_closed or coalesce((v->>'ends')::timestamptz <= now(), false)
$$;

-- As p_me may see it: {options: [{text, user_ids, names}], many, closed,
-- ends, hidden, open}.
create or replace function private.inbox_poll_json(c private.inbox_messages, p_key text, p_me bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v jsonb;
  v_hidden boolean;
begin
  if c.poll is null or c.deleted_at is not null then return null; end if;
  v := private.inbox_open(c.poll, p_key)::jsonb;
  v_hidden := coalesce((v->>'hidden')::boolean, false);
  return jsonb_build_object('many', v->'many', 'closed', private.inbox_poll_over(c, v),
    'ends', v->'ends', 'hidden', v_hidden, 'open', coalesce((v->>'open')::boolean, false), 'options', (
    with who as (
      -- Nobody's numbers, in an order that says nothing.
      select x.user_id, -row_number() over (order by extensions.digest(x.user_id || ':' || c.id || ':' || p_key, 'sha256')) as nobody
        from (select distinct user_id from private.inbox_votes where message_id = c.id) x)
    select jsonb_agg(jsonb_build_object('text', o.t,
             'user_ids', coalesce(w.ids, '[]'::jsonb), 'names', coalesce(w.names, '[]'::jsonb)) order by o.n)
      from jsonb_array_elements_text(v->'options') with ordinality o(t, n)
      left join lateral (
        select jsonb_agg(y.id order by y.at, y.id) as ids, jsonb_agg(y.name order by y.at, y.id) as names
          from (select case when v_hidden and x.user_id <> p_me then who.nobody else x.user_id end as id,
                       case when v_hidden and x.user_id <> p_me then 'Someone' else u.full_name end as name,
                       case when not v_hidden then x.created_at end as at
                  from private.inbox_votes x
                  join private.app_users u on u.id = x.user_id
                  join who on who.user_id = x.user_id
                 where x.message_id = c.id and x.choice = o.n - 1) y) w on true));
end $$;

do $do$
begin
  if position('private.inbox_poll_json(c.whole, k, m.user_id)' in
       pg_get_functiondef('private.inbox_messages_json(text,private.inbox_members,int)'::regprocedure)) = 0 then
    perform private.patch_function('private.inbox_messages_json(text,private.inbox_members,int)'::regprocedure, array[
      array['private.inbox_poll_json(c.whole, k)', 'private.inbox_poll_json(c.whole, k, m.user_id)']]);
  end if;
end $do$;

create or replace function public.inbox_poll_ask(p_token text, p_chat bigint, p_question text, p_options text[],
  p_many boolean default false, p_key text default null, p_ends timestamptz default null,
  p_hidden boolean default false, p_open boolean default false, p_count int default 60)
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
  if p_ends is not null and (p_ends <= now() or p_ends > now() + interval '1 year') then
    raise exception 'bad_poll_end' using errcode = '22023';
  end if;
  c := private.inbox_post(p_chat, m.user_id, v_question, p_key => p_key,
         p_poll => jsonb_strip_nulls(jsonb_build_object('options', to_jsonb(v_options), 'many', coalesce(p_many, false),
           'ends', p_ends, 'hidden', nullif(coalesce(p_hidden, false), false), 'open', nullif(coalesce(p_open, false), false))));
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
  if c.poll is null then
    raise exception 'poll_closed' using errcode = '22023';
  end if;
  v := private.inbox_open(c.poll, private.inbox_key())::jsonb;
  if private.inbox_poll_over(c, v) then
    raise exception 'poll_closed' using errcode = '22023';
  end if;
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

-- One more answer, by anyone in the chat, where whoever asked lets them. It
-- goes last, so what was chosen stays chosen.
create or replace function public.inbox_poll_add(p_token text, p_message bigint, p_text text, p_count int default 60)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  c private.inbox_messages := private.inbox_message(p_token, p_message);
  v_text text := trim(coalesce(p_text, ''));
  v jsonb;
begin
  if c.poll is null then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  -- (Two at once wait for each other here.)
  perform private.inbox_touch(c.chat_id);
  select * into c from private.inbox_messages where id = c.id;
  if c.poll is null then
    raise exception 'poll_closed' using errcode = '22023';
  end if;
  v := private.inbox_open(c.poll, private.inbox_key())::jsonb;
  if private.inbox_poll_over(c, v) then
    raise exception 'poll_closed' using errcode = '22023';
  end if;
  if not coalesce((v->>'open')::boolean, false) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if exists (select 1 from jsonb_array_elements_text(v->'options') t where lower(t) = lower(v_text)) then
    raise exception 'poll_answer_there' using errcode = '22023';
  end if;
  if v_text = '' or length(v_text) > 100 or jsonb_array_length(v->'options') >= 10 then
    raise exception 'bad_poll' using errcode = '22023';
  end if;
  update private.inbox_messages
     set poll = private.inbox_seal(jsonb_set(v, '{options}', (v->'options') || to_jsonb(v_text))::text, private.inbox_key())
   where id = c.id;
  perform private.inbox_ring();
  return public.inbox_chat(p_token, c.chat_id, null, null, null, p_count);
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where (n.nspname = 'private' and p.proname in ('inbox_poll_over', 'inbox_poll_json'))
               or (n.nspname = 'public' and p.proname in ('inbox_poll_ask', 'inbox_poll_add', 'inbox_vote'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
end $$;
