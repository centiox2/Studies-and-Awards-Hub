-- 3.48: a message's ticks. One while whoever it's for is offline, two once
-- they're online, two in colour when they've opened it.
--
-- Someone's app says it's there each minute (every other while it's
-- minimised), so it counts as online for two and a half after. Read along
-- with a message, not waited for: the sender looks before the other app has
-- had time to answer, and saw one tick for someone who was there.

alter table private.chat_got add column if not exists at timestamptz;

create or replace function private.chat_online(p_at timestamptz) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(p_at > now() - interval '150 seconds', false);
$$;

-- What there is has reached this person's app. When they were offline and
-- something was waiting for them, the bell rings, for its sender's ticks.
create or replace function private.chat_reached(p_user bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare
  was private.chat_got;
  v_inbox bigint := coalesce((select max(id) from private.inbox_messages), 0);
  v_tasks bigint := coalesce((select max(id) from public.report_comments), 0);
begin
  select * into was from private.chat_got where user_id = p_user;
  if was.inbox >= v_inbox and was.tasks >= v_tasks and was.at > now() - interval '20 seconds' then return; end if;
  insert into private.chat_got as g (user_id, inbox, tasks, at) values (p_user, v_inbox, v_tasks, now())
    on conflict (user_id) do update
      set inbox = greatest(g.inbox, excluded.inbox), tasks = greatest(g.tasks, excluded.tasks), at = excluded.at;
  if not private.chat_online(was.at) and (
       exists (select 1 from private.inbox_messages c
                 join private.inbox_members m on m.chat_id = c.chat_id and m.user_id = p_user
                where c.id > coalesce(was.inbox, 0) and c.user_id <> p_user and c.id > m.upto)
       or exists (select 1 from public.report_comments c
                    join public.activity_reports r on r.id = c.report_id
                   where c.id > coalesce(was.tasks, 0) and c.user_id <> p_user
                     and exists (select 1 from private.task_people(r) p where p.user_id = p_user))) then
    perform private.inbox_ring();
  end if;
end $$;

-- ('got' is past every message there is while they're online.)
create or replace function private.inbox_people(p_chat bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
           'username', u.username, 'upto', m.upto,
           'got', case when private.chat_online(g.at)
                       then greatest(m.upto, g.inbox, (select max(id) from private.inbox_messages where chat_id = p_chat))
                       else greatest(m.upto, g.inbox) end,
           'manager', case when c.office then u.role = 'admin' else m.manager end,
           'active', u.active, 'status', private.inbox_status(u.id))
           order by m.joined_at, u.full_name, u.id), '[]'::jsonb)
    from private.inbox_members m join private.app_users u on u.id = m.user_id
    join private.inbox_chats c on c.id = m.chat_id
    left join private.chat_got g on g.user_id = m.user_id
   where m.chat_id = p_chat;
$$;

create or replace function private.task_chat_people(r public.activity_reports) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.user_id, 'name', u.full_name,
           'upto', coalesce(t.upto, 0),
           'got', case when private.chat_online(g.at)
                       then greatest(t.upto, g.tasks, (select max(id) from public.report_comments where report_id = r.id), 0)
                       else greatest(t.upto, g.tasks, 0) end)
           order by p.place, p.user_id), '[]'::jsonb)
    from private.task_people(r) p
    join private.app_users u on u.id = p.user_id
    left join private.task_reads t on t.report_id = r.id and t.user_id = p.user_id
    left join private.chat_got g on g.user_id = p.user_id;
$$;

revoke all on function private.chat_online(timestamptz) from public, anon, authenticated;
revoke all on function private.chat_reached(bigint) from public, anon, authenticated;
revoke all on function private.inbox_people(bigint) from public, anon, authenticated;
revoke all on function private.task_chat_people(public.activity_reports) from public, anon, authenticated;
