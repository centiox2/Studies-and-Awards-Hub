-- Security (5.0 plan, batch L):
-- * Someone signing in on a device they haven't used before is told so on
--   the devices they are signed in on already ("new_device").
-- * Admins get one look at the accounts: wrong passwords, accounts held
--   back, new devices, temporary passwords and accounts nobody uses
--   (admin_security).

alter table private.sign_in_log
  add column if not exists new_device boolean not null default false;

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('new_device', 'Your account is used on a new device',
   'So you can act when it wasn’t you', true, null, 30)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- The app says which device it is on, straight after signing in and now
-- and then after. (As before; and a device that is new for them is noted
-- and told.)
create or replace function public.user_session_touch(p_token text, p_device text)
returns void language plpgsql security definer set search_path = '' as $function$
declare
  uid bigint := private.token_user_any(p_token);
  h text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  d text := left(nullif(trim(coalesce(p_device, '')), ''), 80);
  v_first boolean;
  v_log bigint;
begin
  if uid is null then return; end if;
  select device is null into v_first from private.admin_tokens
   where token_hash = h for update;
  update private.admin_tokens set device = d, last_seen = now()
   where token_hash = h;
  if d is null then return; end if;
  update private.sign_in_log set device = d
    where id = (select id from private.sign_in_log
                 where user_id = uid and ok and device is null
                   and at > now() - interval '10 minutes'
                 order by id desc limit 1)
    returning id into v_log;
  -- New: signed in just now, on a device that is in none of their sign-ins
  -- and none of the places they are signed in, while others are known.
  if not coalesce(v_first, false) or v_log is null then return; end if;
  if exists (select 1 from private.sign_in_log
              where user_id = uid and ok and device = d and id <> v_log)
     or exists (select 1 from private.admin_tokens
                 where user_id = uid and device = d and token_hash <> h)
     or not exists (select 1 from private.sign_in_log
                     where user_id = uid and ok and device is not null
                       and id <> v_log
                    union all
                    select 1 from private.admin_tokens
                     where user_id = uid and device is not null
                       and token_hash <> h) then
    return;
  end if;
  update private.sign_in_log set new_device = true where id = v_log;
  perform private.notify_open(uid, 'new_device', null,
    'Your account was signed in on a new device',
    d || '. If this wasn’t you, change your password in Settings.',
    'sahub://page/settings', 'new_device:' || v_log);
end $function$;
revoke all on function public.user_session_touch(text, text) from public;
grant execute on function public.user_session_touch(text, text) to anon, authenticated;

-- Admins: how safe the accounts are, over the last 30 days. Names and
-- times only; never a password, a token or an address.
create or replace function public.admin_security(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    -- Wrong passwords in the last 7 days, most first.
    'failed', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', x.id, 'name', x.full_name,
                                          'times', x.n, 'at', x.at)
                       order by x.n desc, x.at desc)
        from (select u.id, u.full_name, count(*) n, max(l.at) at
                from private.sign_in_log l
                join private.app_users u on u.id = l.user_id
               where not l.ok and l.at > now() - interval '7 days'
               group by u.id, u.full_name
               order by count(*) desc, max(l.at) desc limit 20) x), '[]'::jsonb),
    'locked', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', u.id, 'name', u.full_name,
                                          'at', u.locked_until) order by u.full_name)
        from private.app_users u
       where u.active and u.locked_until > now()), '[]'::jsonb),
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', x.id, 'name', x.full_name,
                                          'device', x.device, 'at', x.at)
                       order by x.at desc)
        from (select u.id, u.full_name, l.device, l.at
                from private.sign_in_log l
                join private.app_users u on u.id = l.user_id
               where l.new_device and l.at > now() - interval '30 days'
               order by l.at desc limit 20) x), '[]'::jsonb),
    -- Still on the password an admin gave them.
    'temporary', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', u.id, 'name', u.full_name)
                       order by u.full_name)
        from private.app_users u where u.active and u.must_change), '[]'::jsonb),
    -- Can sign in, but nobody has in 60 days and it's signed in nowhere.
    'unused', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', u.id, 'name', u.full_name,
                                          'at', u.last_sign_in)
                       order by u.last_sign_in nulls first, u.full_name)
        from private.app_users u
       where u.active and not u.must_change
         and coalesce(u.last_sign_in, '-infinity') < now() - interval '60 days'
         and not exists (select 1 from private.admin_tokens t
                          where t.user_id = u.id and t.expires_at > now())),
      '[]'::jsonb),
    'admins', (select count(*) from private.app_users where active and role = 'admin'),
    'signed_in', (select count(*) from private.admin_tokens t
                    join private.app_users u on u.id = t.user_id and u.active
                   where t.expires_at > now()));
end $function$;
revoke all on function public.admin_security(text) from public;
grant execute on function public.admin_security(text) to anon, authenticated;
