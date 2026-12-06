-- 2.9.6 Settings:
-- * Sign-in history per account (kept 90 days) and, for the admin, each
--   account's active devices with "sign out everywhere".
-- * Notification preferences: each person turns off the kinds they don't
--   want; private.notify (the only way notifications are made) skips them.
-- * Airtable sync health: Student tracker's sync next to Applications'.

-- ---- Sign-in history ------------------------------------------------------

create table if not exists private.sign_in_log (
  id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users(id) on delete cascade,
  at timestamptz not null default now(),
  ok boolean not null,
  device text
);
create index if not exists sign_in_log_user_at on private.sign_in_log (user_id, at desc);
alter table private.sign_in_log enable row level security;
revoke all on private.sign_in_log from public, anon, authenticated;

create or replace function public.user_login(p_username text, p_password text, p_remember boolean)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  u private.app_users;
  password_hash text;
  candidate text;
  tries integer;
  eligible boolean;
begin
  select * into u from private.app_users
  where username = lower(trim(left(coalesce(p_username, ''), 256)))
  for update;
  eligible := u.id is not null and u.active and
    (u.locked_until is null or u.locked_until <= now());
  password_hash := case when eligible then u.hash else extensions.gen_salt('bf', 10) end;
  candidate := extensions.crypt(left(coalesce(p_password, ''), 1024), password_hash);
  -- Old entries go; only real accounts are noted (never unknown names).
  delete from private.sign_in_log where at < now() - interval '90 days';
  if not eligible then
    if u.id is not null then
      insert into private.sign_in_log (user_id, ok) values (u.id, false);
    end if;
    return jsonb_build_object('error', 'wrong_password');
  end if;
  if candidate is distinct from u.hash then
    tries := u.failed_attempts + 1;
    update private.app_users
      set failed_attempts = case when tries >= 5 then 0 else tries end,
          locked_until = case when tries >= 5 then now() + interval '15 minutes' end
      where id = u.id;
    insert into private.sign_in_log (user_id, ok) values (u.id, false);
    return jsonb_build_object('error', 'wrong_password');
  end if;
  update private.app_users
    set failed_attempts = 0, locked_until = null, last_sign_in = now()
    where id = u.id;
  insert into private.sign_in_log (user_id, ok) values (u.id, true);
  return jsonb_build_object('token', private.new_user_token(u.id, p_remember),
                            'user', private.user_json(u.id));
end $function$;

-- The app says which device it is right after signing in: note it on the
-- sign-in too.
create or replace function public.user_session_touch(p_token text, p_device text)
returns void language plpgsql security definer set search_path = '' as $function$
declare
  uid bigint := private.token_user_any(p_token);
  d text := left(nullif(trim(coalesce(p_device, '')), ''), 80);
begin
  update private.admin_tokens
    set device = d, last_seen = now()
    where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  if uid is not null and d is not null then
    update private.sign_in_log set device = d
      where id = (select id from private.sign_in_log
                   where user_id = uid and ok and device is null
                     and at > now() - interval '10 minutes'
                   order by id desc limit 1);
  end if;
end $function$;

-- Admin: one account's devices and sign-ins.
create or replace function public.admin_user_sessions(p_token text, p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'sessions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'device', coalesce(t.device, 'Unknown device'),
        'signed_in', t.created_at,
        'last_seen', coalesce(t.last_seen, t.created_at),
        'remember', t.remember)
        order by coalesce(t.last_seen, t.created_at) desc)
      from private.admin_tokens t
      where t.user_id = p_user and t.expires_at > now()), '[]'::jsonb),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object('at', l.at, 'ok', l.ok, 'device', l.device)
                       order by l.at desc)
      from (select * from private.sign_in_log where user_id = p_user
            order by at desc limit 40) l), '[]'::jsonb));
end $function$;

-- Admin: signs an account out on every device (your own current session
-- stays when it's your account).
create or replace function public.admin_sign_out_user(p_token text, p_user bigint)
returns integer language plpgsql security definer set search_path = '' as $function$
declare
  mine text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  n integer;
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from private.admin_tokens where user_id = p_user and token_hash <> mine;
  get diagnostics n = row_count;
  return n;
end $function$;

revoke all on function public.admin_user_sessions(text, bigint) from public;
revoke all on function public.admin_sign_out_user(text, bigint) from public;
grant execute on function public.admin_user_sessions(text, bigint) to anon, authenticated;
grant execute on function public.admin_sign_out_user(text, bigint) to anon, authenticated;

-- ---- Notification preferences ---------------------------------------------

alter table private.app_users add column if not exists notify_off text[] not null default '{}';

create or replace function private.notify(p_user bigint, p_kind text, p_report bigint, p_actor bigint, p_body text default ''::text, p_dedupe text default null::text)
returns void language sql security definer set search_path = '' as $function$
  insert into public.report_notifications (user_id, kind, report_id, actor_id, body, dedupe)
  select p_user, p_kind, p_report, p_actor, left(coalesce(p_body, ''), 300), p_dedupe
  where p_user is not null and p_user is distinct from p_actor
    and exists (select 1 from private.app_users
                 where id = p_user and active and not (p_kind = any(notify_off)))
  on conflict (dedupe) do nothing;
$function$;

create or replace function public.user_notify_prefs(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  me bigint := private.token_user(p_token);
begin
  return jsonb_build_object('off',
    to_jsonb((select notify_off from private.app_users where id = me)));
end $function$;

create or replace function public.user_notify_prefs_set(p_token text, p_off text[])
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  me bigint := private.token_user(p_token);
  kinds constant text[] := array['assigned','reassigned','submitted','approved',
    'returned','comment','mention','blocked','due_today','overdue','reminder'];
  clean text[];
begin
  select coalesce(array_agg(distinct k order by k), '{}') into clean
    from unnest(coalesce(p_off, '{}')) as k where k = any(kinds);
  update private.app_users set notify_off = clean where id = me;
  return jsonb_build_object('off', to_jsonb(clean));
end $function$;

revoke all on function public.user_notify_prefs(text) from public;
revoke all on function public.user_notify_prefs_set(text, text[]) from public;
grant execute on function public.user_notify_prefs(text) to anon, authenticated;
grant execute on function public.user_notify_prefs_set(text, text[]) to anon, authenticated;

-- ---- Airtable sync health: Student tracker beside Applications ------------

create or replace function public.airtable_status(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare
  s private.airtable_state;
  st private.student_state;
  b jsonb := private.airtable_budget();
  r text := private.token_role(p_token);
begin
  select * into s from private.airtable_state where id = 1;
  select * into st from private.student_state where id = 1;
  return jsonb_build_object(
    'enabled', coalesce((select enabled from private.airtable_config where id = 1), false),
    'last_ok_at', s.last_ok_at,
    'last_full_at', s.last_full_at,
    'last_run_at', s.last_run_at,
    'last_result', (select jsonb_object_agg(k, s.last_result->k)
      from unnest(array['added','changed','removed','total','calls','pages']) as fields(k)
      where jsonb_typeof(s.last_result->k) = 'number'),
    'last_error', private.airtable_error_code(s.last_error),
    'last_error_at', s.last_error_at,
    'calls_this_month', private.airtable_calls_this_month(),
    'limit', (b->>'limit')::int,
    'slow_at', (b->>'slow')::int,
    'stop_at', (b->>'stop_changes')::int,
    'manual_stop_at', (b->>'stop_manual')::int,
    -- Student tracker's own sync (the admin's health view).
    'students', case when r = 'admin' and st.id is not null then jsonb_build_object(
      'last_ok_at', st.last_ok_at,
      'last_full_at', st.last_full_at,
      'last_error', private.airtable_error_code(st.last_error),
      'last_error_at', st.last_error_at,
      'count', (select count(*) from private.students)) end);
end $function$;
