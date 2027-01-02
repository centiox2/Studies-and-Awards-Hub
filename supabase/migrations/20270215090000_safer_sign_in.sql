-- Safer sign-in (docs/safer-sign-in.md). Safe to run again. Everything that
-- could keep someone out starts switched off (private.sign_in_rules).
--
-- * A sign-in belongs to the device it was made on: the app sends the
--   device's own key with every question, and a sign-in copied to another
--   computer without it is refused.
-- * Admins can add a code from an authenticator app: on a new device, and
--   each week from Monday.
-- * The office can set the oldest version that may be used, let new devices
--   in only when an admin says so, and keep hours for staff.
-- * Actions that can't easily be undone ask for the password again.
--
-- Versions before this keep working until an admin sets the oldest version
-- allowed (or switches on something they don't know of): then they're told
-- to update.

-- ---- What is kept -----------------------------------------------------------

create table if not exists private.sign_in_rules (
  id smallint primary key default 1 check (id = 1),
  -- '' : any version.
  min_version text not null default '' check (min_version = '' or min_version ~ '^\d{1,3}\.\d{1,3}\.\d{1,3}$'),
  admins_need_code boolean not null default false,
  approve_devices boolean not null default false,
  -- Office time; null: any time. Days as Postgres counts them (1 Monday).
  hours_from time, hours_to time,
  hours_days int[] not null default '{1,2,3,4,5,6}',
  updated_at timestamptz not null default now(),
  check ((hours_from is null) = (hours_to is null))
);
insert into private.sign_in_rules (id) values (1) on conflict do nothing;

create table if not exists private.user_devices (
  id bigint generated always as identity primary key,
  user_id bigint not null references private.app_users (id) on delete cascade,
  device_hash text not null,
  name text not null default '',
  state text not null default 'waiting' check (state in ('approved', 'waiting', 'refused')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  decided_by bigint references private.app_users (id) on delete set null,
  decided_at timestamptz,
  -- When the authenticator's code was last given here.
  code_at timestamptz,
  unique (user_id, device_hash)
);
create index if not exists user_devices_waiting on private.user_devices (last_seen)
  where state = 'waiting';

create table if not exists private.user_codes (
  user_id bigint primary key references private.app_users (id) on delete cascade,
  -- Encrypted with a key kept in Vault; never read back out.
  secret bytea,
  -- A new one being set up, until its first code is given.
  pending bytea,
  on_at timestamptz,
  -- Each code works once.
  last_step bigint not null default 0,
  recovery text[] not null default '{}',
  failed int not null default 0,
  locked_until timestamptz
);

alter table private.sign_in_rules enable row level security;
alter table private.user_devices enable row level security;
alter table private.user_codes enable row level security;
revoke all on private.sign_in_rules, private.user_devices, private.user_codes
  from public, anon, authenticated;

alter table private.admin_tokens
  add column if not exists device_hash text,
  add column if not exists code_at timestamptz,
  add column if not exists confirmed_at timestamptz;

do $$ begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'sign_in_codes_key') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'),
                                'sign_in_codes_key');
  end if;
end $$;

insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('device_request', 'Someone signs in on a new device',
   'Admins, when new devices wait to be let in', true, null, 31),
  ('sign_in_change', 'Sign-in safety was changed',
   'Admins: the rules, or someone’s authenticator', true, null, 32)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

-- ---- Small parts ------------------------------------------------------------

create or replace function private.request_header(p_name text)
returns text language sql stable set search_path = '' as $$
  select nullif(btrim(nullif(current_setting('request.headers', true), '')::jsonb ->> p_name), '');
$$;

-- The fingerprint of the key the app sends for the device it is on; null
-- when it sent none (a version from before this).
create or replace function private.request_device()
returns text language sql stable set search_path = '' as $$
  select encode(extensions.digest(private.request_header('x-sahub-device'), 'sha256'), 'hex');
$$;

-- 3.9.1 is older than 3.10.0. Something that isn't a version is the oldest.
create or replace function private.version_number(p text)
returns bigint language sql immutable set search_path = '' as $$
  select case when p ~ '^\d{1,3}\.\d{1,3}\.\d{1,3}$'
    then split_part(p, '.', 1)::bigint * 1000000
       + split_part(p, '.', 2)::bigint * 1000 + split_part(p, '.', 3)::bigint
    else 0 end;
$$;

-- Monday 00:00 in the office.
create or replace function private.week_began()
returns timestamptz language sql stable set search_path = '' as $$
  select date_trunc('week', now() at time zone 'Africa/Nairobi') at time zone 'Africa/Nairobi';
$$;

-- Whether staff may be in now. From 20:00 to 06:00 works too (the day is
-- the one it began on).
create or replace function private.in_sign_in_hours(r private.sign_in_rules)
returns boolean language sql stable set search_path = '' as $$
  select case
    when r.hours_from is null then true
    when r.hours_from <= r.hours_to then
      l.t >= r.hours_from and l.t < r.hours_to and extract(isodow from l.d)::int = any (r.hours_days)
    else
      (l.t >= r.hours_from and extract(isodow from l.d)::int = any (r.hours_days))
      or (l.t < r.hours_to and extract(isodow from l.d - 1)::int = any (r.hours_days))
    end
  from (select (now() at time zone 'Africa/Nairobi')::time t,
               (now() at time zone 'Africa/Nairobi')::date d) l;
$$;

create or replace function private.codes_key()
returns text language sql stable security definer set search_path = '' as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'sign_in_codes_key' limit 1;
$$;

-- The six digits an authenticator app shows at [p_step] (RFC 6238: SHA-1,
-- 30 seconds), which is what Google's and Microsoft's use.
create or replace function private.code_at_step(p_secret bytea, p_step bigint)
returns text language plpgsql immutable set search_path = '' as $$
declare
  h bytea := extensions.hmac(int8send(p_step), p_secret, 'sha1');
  o int := get_byte(h, 19) & 15;
begin
  return lpad((((get_byte(h, o) & 127)::bigint * 16777216 + get_byte(h, o + 1) * 65536
    + get_byte(h, o + 2) * 256 + get_byte(h, o + 3)) % 1000000)::text, 6, '0');
end $$;

-- The step [p_code] belongs to, if it is right now (or half a minute to
-- either side: clocks differ) and newer than [p_after]. Null: it isn't.
create or replace function private.code_step(p_secret bytea, p_code text, p_after bigint)
returns bigint language sql stable set search_path = '' as $$
  select s from generate_series(floor(extract(epoch from now()) / 30)::bigint - 1,
                                floor(extract(epoch from now()) / 30)::bigint + 1) s
   where s > p_after and private.code_at_step(p_secret, s) = p_code
   order by s limit 1;
$$;

create or replace function private.base32(p bytea)
returns text language plpgsql immutable set search_path = '' as $$
declare
  bits text := '';
  out text := '';
begin
  for i in 0..length(p) - 1 loop
    bits := bits || get_byte(p, i)::bit(8)::text;
  end loop;
  while length(bits) >= 5 loop
    out := out || substr('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567', substr(bits, 1, 5)::bit(5)::int + 1, 1);
    bits := substr(bits, 6);
  end loop;
  return out;
end $$;

-- Ten codes for when the phone is lost. Only their fingerprints are kept;
-- they are random enough for a plain one.
create or replace function private.new_recovery_codes(p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  codes text[] := '{}';
  c text;
begin
  for i in 1..10 loop
    c := lower(private.base32(extensions.gen_random_bytes(10)));
    codes := codes || (substr(c, 1, 4) || '-' || substr(c, 5, 4) || '-' || substr(c, 9, 4) || '-' || substr(c, 13, 4));
  end loop;
  update private.user_codes
     set recovery = (select array_agg(encode(extensions.digest(replace(x, '-', ''), 'sha256'), 'hex'))
                       from unnest(codes) x)
   where user_id = p_user;
  return to_jsonb(codes);
end $$;

-- Takes an authenticator's or a recovery code: 'ok', 'wrong_code' or
-- 'code_locked' (five wrong ones: a quarter of an hour).
create or replace function private.take_code(p_user bigint, p_code text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  c private.user_codes;
  v text := lower(regexp_replace(coalesce(p_code, ''), '[^0-9A-Za-z]', '', 'g'));
  v_step bigint;
  v_hash text := encode(extensions.digest(v, 'sha256'), 'hex');
begin
  select * into c from private.user_codes where user_id = p_user for update;
  if c.on_at is null then return 'wrong_code'; end if;
  if c.locked_until > now() then return 'code_locked'; end if;
  if length(v) = 6 then
    v_step := private.code_step(
      extensions.pgp_sym_decrypt_bytea(c.secret, private.codes_key()), v, c.last_step);
  end if;
  if v_step is not null then
    update private.user_codes set last_step = v_step, failed = 0, locked_until = null
     where user_id = p_user;
    return 'ok';
  end if;
  if length(v) = 16 and v_hash = any (c.recovery) then
    update private.user_codes
       set recovery = array_remove(recovery, v_hash), failed = 0, locked_until = null
     where user_id = p_user;
    return 'ok';
  end if;
  update private.user_codes
     set failed = case when failed >= 4 then 0 else failed + 1 end,
         locked_until = case when failed >= 4 then now() + interval '15 minutes' end
   where user_id = p_user;
  return case when c.failed >= 4 then 'code_locked' else 'wrong_code' end;
end $$;

-- In the audit log, and to every other admin: what was changed about
-- signing in, and by whom.
create or replace function private.sign_in_changed(p_by bigint, p_title text, p_body text, p_new jsonb default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into private.audit_log (actor, actor_id, action, table_name, record_id, new_row)
  select coalesce(u.full_name, u.username), u.id, 'changed', 'sign_in_rules', p_title, p_new
    from private.app_users u where u.id = p_by;
  perform private.notify_open(a.id, 'sign_in_change', p_by, p_title, p_body, 'sahub://page/settings')
    from private.app_users a where a.active and a.role = 'admin' and a.id <> p_by;
end $$;

-- ---- The gate ---------------------------------------------------------------

-- What can't easily be undone, or gives someone more than they had: asks for
-- the password again, and for ten minutes after that no more.
create table if not exists private.confirm_actions (name text primary key);
alter table private.confirm_actions enable row level security;
revoke all on private.confirm_actions from public, anon, authenticated;
insert into private.confirm_actions (name) values
  ('admin_save_user'), ('admin_reset_password'), ('admin_delete_user'),
  ('admin_set_user_role'), ('admin_save_role'), ('admin_delete_role'),
  ('admin_set_user_actions'), ('admin_set_user_pages'), ('admin_set_user_transactions'),
  ('admin_restore_online'), ('admin_backup'), ('admin_code_reset'), ('admin_sign_in_rules_save'),
  ('code_setup_start'), ('code_new_recovery'), ('code_off')
on conflict do nothing;

-- Why a good sign-in may still not be used now; null when it may:
--   update_needed, code_needed, code_setup_needed, outside_hours.
-- Refuses (not_signed_in) one that isn't from the device it was made on.
create or replace function private.sign_in_gate(p_hash text)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  t private.admin_tokens;
  r private.sign_in_rules;
  v_role text;
  v_code boolean;
  v_device text := private.request_device();
  -- The server functions (Drive, files) ask for someone with a key of
  -- their own. They pass on what the app sent.
  v_server boolean := coalesce(current_setting('role', true), '') = 'service_role';
begin
  select * into t from private.admin_tokens where token_hash = p_hash;
  if t.user_id is null then return null; end if;
  if t.device_hash is not null and v_device is distinct from t.device_hash
     and not (v_server and v_device is null) then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  select * into r from private.sign_in_rules where id = 1;
  if r.min_version <> '' and not v_server
     and private.version_number(private.request_header('x-sahub-version'))
         < private.version_number(r.min_version) then
    return 'update_needed';
  end if;
  select u.role, c.on_at is not null into v_role, v_code
    from private.app_users u left join private.user_codes c on c.user_id = u.id
   where u.id = t.user_id;
  if v_role = 'admin' then
    if v_code and coalesce(t.code_at, '-infinity') < private.week_began() then
      return 'code_needed';
    end if;
    if r.admins_need_code and not v_code then return 'code_setup_needed'; end if;
  elsif not private.in_sign_in_hours(r) then
    return 'outside_hours';
  end if;
  return null;
end $$;

-- Raises why [p_hash] may not be used, and for the actions above when the
-- password wasn't given in the last ten minutes.
create or replace function private.pass_gate(p_hash text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_why text := private.sign_in_gate(p_hash);
  v_path text := coalesce(current_setting('request.path', true), '');
begin
  if v_why is not null then
    raise exception '%', v_why using errcode = '28000';
  end if;
  -- (The app never writes a function's name in another way, and one that
  -- does isn't asked what it means by it.)
  if v_path like '%\%%' then
    raise exception 'bad_request' using errcode = '22023';
  end if;
  if exists (select 1 from private.confirm_actions
              where name = (regexp_match(v_path, '([^/]+)/*$'))[1])
     and exists (select 1 from private.admin_tokens
                  where token_hash = p_hash and user_id is not null
                    -- (A version from before this can't ask.)
                    and device_hash is not null
                    and coalesce(confirmed_at, '-infinity') < now() - interval '10 minutes') then
    raise exception 'confirm_needed' using errcode = '28000';
  end if;
end $$;

-- As before (20261120090000_review_fixes.sql), and through the gate.
-- token_user_any stays open: it is for what a sign-in that waits at the
-- gate still has to do (give its code, choose a password, sign out).
create or replace function private.token_user(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  uid bigint;
  h text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
begin
  select t.user_id into uid
    from private.admin_tokens t
    join private.app_users u on u.id = t.user_id and u.active and not u.must_change
    where t.token_hash = h and t.expires_at > now();
  if uid is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  perform private.pass_gate(h);
  perform private.note_actor(h);
  return uid;
end $$;

create or replace function private.token_role(p_token text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  r text;
  h text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
begin
  -- Old shared-profile sign-ins have no account (user_id is null).
  select t.role into r
    from private.admin_tokens t
    left join private.app_users u on u.id = t.user_id
    where t.token_hash = h and t.expires_at > now()
      and (t.user_id is null or (u.active and not u.must_change));
  if r is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  perform private.pass_gate(h);
  perform private.note_actor(h);
  return r;
end $$;

-- Any live sign-in from its own device, also one waiting at the gate.
create or replace function private.token_user_any(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  uid bigint;
  h text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
begin
  select t.user_id into uid
    from private.admin_tokens t
    join private.app_users u on u.id = t.user_id and u.active
    where t.token_hash = h and t.expires_at > now();
  if uid is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  perform private.sign_in_gate(h); -- (only for the device)
  perform private.note_actor(h);
  return uid;
end $$;

-- ---- Signing in -------------------------------------------------------------

-- The password part of signing in, as it was in user_login
-- (20270104090000_review_server_fixes.sql): {"id"} when it's right, else
-- {"error": wrong_password | address_locked}.
create or replace function private.check_sign_in(p_username text, p_password text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  u private.app_users;
  password_hash text;
  candidate text;
  tries integer;
  eligible boolean;
  v_addr text := private.login_address();
  v_known boolean;
  v_lock timestamptz;
  v_here timestamptz;
begin
  v_known := v_addr <> 'unknown';
  -- An address that kept guessing waits, before any password is checked.
  if v_known then
    select locked_until into v_lock from private.login_addresses
     where address = v_addr;
    if v_lock > now() then
      return jsonb_build_object('error', 'address_locked');
    end if;
  end if;
  select * into u from private.app_users
  where username = lower(trim(left(coalesce(p_username, ''), 256)))
  for update;
  if u.id is not null then
    select t.locked_until into v_here from private.login_account_tries t
     where t.user_id = u.id and t.address = v_addr;
  end if;
  eligible := u.id is not null and u.active and
    (u.locked_until is null or u.locked_until <= now()) and
    (v_here is null or v_here <= now());
  password_hash := case when eligible then u.hash else extensions.gen_salt('bf', 10) end;
  candidate := extensions.crypt(left(coalesce(p_password, ''), 1024), password_hash);
  -- Old entries go; only real accounts are noted (never unknown names).
  delete from private.sign_in_log where at < now() - interval '90 days';
  delete from private.login_addresses
   where window_start < now() - interval '1 day'
     and (locked_until is null or locked_until < now());
  delete from private.login_account_tries
   where window_start < now() - interval '1 day'
     and (locked_until is null or locked_until < now());
  if v_known and (not eligible or candidate is distinct from u.hash) then
    insert into private.login_addresses as l (address, failed, window_start)
      values (v_addr, 1, now())
    on conflict (address) do update set
      failed = case when l.window_start < now() - interval '15 minutes'
                    then 1 else l.failed + 1 end,
      window_start = case when l.window_start < now() - interval '15 minutes'
                          then now() else l.window_start end,
      locked_until = null
    returning failed into tries;
    if tries >= 50 then
      update private.login_addresses
         set failed = 0, window_start = now(),
             locked_until = now() + interval '15 minutes'
       where address = v_addr;
    end if;
  end if;
  if not eligible then
    if u.id is not null then
      insert into private.sign_in_log (user_id, ok) values (u.id, false);
    end if;
    return jsonb_build_object('error', 'wrong_password');
  end if;
  if candidate is distinct from u.hash then
    -- This account from this address: five, then it waits here.
    insert into private.login_account_tries as t
        (user_id, address, failed, window_start)
      values (u.id, v_addr, 1, now())
    on conflict (user_id, address) do update set
      failed = case when t.window_start < now() - interval '15 minutes'
                    then 1 else t.failed + 1 end,
      window_start = case when t.window_start < now() - interval '15 minutes'
                          then now() else t.window_start end,
      locked_until = null
    returning failed into tries;
    if tries >= 5 then
      update private.login_account_tries
         set failed = 0, window_start = now(),
             locked_until = now() + interval '15 minutes'
       where user_id = u.id and address = v_addr;
    end if;
    -- This account from anywhere: twenty, then it waits everywhere.
    tries := u.failed_attempts + 1;
    update private.app_users
      set failed_attempts = case when tries >= 20 then 0 else tries end,
          locked_until = case when tries >= 20 then now() + interval '15 minutes' end
      where id = u.id;
    insert into private.sign_in_log (user_id, ok) values (u.id, false);
    return jsonb_build_object('error', 'wrong_password');
  end if;
  update private.app_users set failed_attempts = 0, locked_until = null where id = u.id;
  delete from private.login_account_tries
   where user_id = u.id and address = v_addr;
  return jsonb_build_object('id', u.id);
end $$;

create or replace function private.signed_in(p_user bigint, p_remember boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  update private.app_users set last_sign_in = now() where id = p_user;
  insert into private.sign_in_log (user_id, ok) values (p_user, true);
  return jsonb_build_object('token', private.new_user_token(p_user, p_remember),
                            'user', private.user_json(p_user));
end $$;

-- What versions before this sign in with. Once a rule is on that they don't
-- know of, they are told to update; never let in past it.
create or replace function public.user_login(p_username text, p_password text, p_remember boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v jsonb := private.check_sign_in(p_username, p_password);
  me bigint := (v->>'id')::bigint;
  r private.sign_in_rules;
begin
  if me is null then return v; end if;
  select * into r from private.sign_in_rules where id = 1;
  if r.min_version <> '' or r.approve_devices or r.hours_from is not null
     or exists (select 1 from private.app_users u
                 left join private.user_codes c on c.user_id = u.id
                 where u.id = me and u.role = 'admin'
                   and (r.admins_need_code or c.on_at is not null)) then
    return jsonb_build_object('error', 'update_required');
  end if;
  return private.signed_in(me, p_remember);
end $$;

-- Signs in on the device whose key comes with the request. Answers one of:
--   {"token", "user"}
--   {"error": wrong_password | address_locked | update_needed (+ "version")
--             | outside_hours | wrong_code | code_locked | device_refused}
--   {"need": "code"}      ask for it, then again with p_code
--   {"need": "approval"}  an admin has to let the device in; ask again later
create or replace function public.user_sign_in(
  p_username text, p_password text, p_remember boolean,
  p_device text default null, p_code text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v jsonb;
  me bigint;
  u private.app_users;
  r private.sign_in_rules;
  d private.user_devices;
  v_device text := private.request_device();
  v_name text := left(coalesce(nullif(btrim(p_device), ''), 'Unknown device'), 80);
  v_code boolean;
  v_taken text;
  v_state text;
  v_new boolean;
begin
  if v_device is null or length(private.request_header('x-sahub-device')) < 32 then
    raise exception 'bad_request' using errcode = '22023';
  end if;
  select * into r from private.sign_in_rules where id = 1;
  if private.version_number(private.request_header('x-sahub-version'))
     < private.version_number(r.min_version) then
    return jsonb_build_object('error', 'update_needed', 'version', r.min_version);
  end if;
  v := private.check_sign_in(p_username, p_password);
  me := (v->>'id')::bigint;
  if me is null then return v; end if;
  select * into u from private.app_users where id = me;
  if u.role <> 'admin' and not private.in_sign_in_hours(r) then
    return jsonb_build_object('error', 'outside_hours');
  end if;
  select * into d from private.user_devices where user_id = me and device_hash = v_device for update;
  select exists (select 1 from private.user_codes where user_id = me and on_at is not null)
    into v_code;
  v_code := v_code and u.role = 'admin';
  if d.state = 'refused' and not v_code then
    return jsonb_build_object('error', 'device_refused');
  end if;
  if v_code and (d.id is null or d.state <> 'approved'
                 or coalesce(d.code_at, '-infinity') < private.week_began()) then
    if coalesce(btrim(p_code), '') = '' then
      return jsonb_build_object('need', 'code');
    end if;
    v_taken := private.take_code(me, p_code);
    if v_taken <> 'ok' then
      insert into private.sign_in_log (user_id, ok, device) values (me, false, v_name);
      return jsonb_build_object('error', v_taken);
    end if;
    d.code_at := now();
  end if;
  -- An admin's own code is what lets their new device in.
  v_state := case when d.state = 'approved' or v_code or not r.approve_devices
                  then 'approved' else 'waiting' end;
  v_new := d.id is null or (v_state = 'waiting' and d.last_seen < now() - interval '1 day');
  insert into private.user_devices as x (user_id, device_hash, name, state, code_at)
    values (me, v_device, v_name, v_state, d.code_at)
  on conflict (user_id, device_hash) do update
    set name = excluded.name, state = excluded.state, last_seen = now(),
        code_at = excluded.code_at
  returning * into d;
  if v_state = 'waiting' then
    if v_new then
      perform private.notify_open(a.id, 'device_request', me,
        u.full_name || ' wants to use S&A Hub on a new device',
        v_name || '. Let it in only if you know it is them.',
        'sahub://page/settings', 'device:' || d.id || ':' || a.id || ':' || current_date)
        from private.app_users a where a.active and a.role = 'admin' and a.id <> me;
    end if;
    return jsonb_build_object('need', 'approval');
  end if;
  v := private.signed_in(me, p_remember);
  update private.admin_tokens
     set device_hash = v_device, code_at = d.code_at, confirmed_at = now()
   where token_hash = encode(extensions.digest(v->>'token', 'sha256'), 'hex');
  return v;
end $$;

-- The app says which device it is on (as in 20270127090000), and a sign-in
-- from before this becomes that device's own.
create or replace function private.tie_to_device(p_hash text, p_name text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_device text := private.request_device();
  v_user bigint;
begin
  if v_device is null or length(private.request_header('x-sahub-device')) < 32 then return; end if;
  update private.admin_tokens set device_hash = v_device
   where token_hash = p_hash and device_hash is null and user_id is not null
  returning user_id into v_user;
  if v_user is not null then
    insert into private.user_devices (user_id, device_hash, name, state)
      values (v_user, v_device, coalesce(p_name, ''), 'approved')
    on conflict (user_id, device_hash) do nothing;
  end if;
  update private.user_devices d set last_seen = now(), name = coalesce(nullif(p_name, ''), d.name)
    from private.admin_tokens t
   where t.token_hash = p_hash and d.user_id = t.user_id and d.device_hash = v_device;
end $$;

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
  perform private.tie_to_device(h, d);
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

-- As before (sliding, with a hard end), and what it waits for, if anything.
create or replace function public.user_session(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid bigint := private.token_user_any(p_token);
  h text := encode(extensions.digest(p_token, 'sha256'), 'hex');
begin
  update private.admin_tokens
    set expires_at = least(
          now() + case when remember then interval '30 days' else interval '1 day' end,
          created_at + case when remember then interval '90 days' else interval '14 days' end)
    where token_hash = h;
  return private.user_json(uid) || jsonb_build_object('gate', private.sign_in_gate(h));
end $$;

-- ---- The password again, and the week's code --------------------------------

-- {} when it's right, else {"error": wrong_password | address_locked}.
-- (Said, not raised: a raise would undo the counting of wrong ones.)
create or replace function public.user_confirm(p_token text, p_password text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user_any(p_token);
  v jsonb;
begin
  v := private.check_sign_in((select username from private.app_users where id = me), p_password);
  if v ? 'error' then return v; end if;
  update private.admin_tokens set confirmed_at = now()
   where token_hash = encode(extensions.digest(p_token, 'sha256'), 'hex');
  return '{}'::jsonb;
end $$;

-- {} or {"error": wrong_code | code_locked}.
create or replace function public.code_give(p_token text, p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user_any(p_token);
  h text := encode(extensions.digest(p_token, 'sha256'), 'hex');
  v text := private.take_code(me, p_code);
begin
  if v <> 'ok' then return jsonb_build_object('error', v); end if;
  update private.admin_tokens set code_at = now() where token_hash = h;
  update private.user_devices d set code_at = now()
    from private.admin_tokens t
   where t.token_hash = h and d.user_id = me and d.device_hash = t.device_hash;
  return '{}'::jsonb;
end $$;

-- ---- The authenticator ------------------------------------------------------

-- An admin's own sign-in, also one that waits to set up its authenticator;
-- never one that still owes its code.
create or replace function private.code_owner(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user_any(p_token);
  h text := encode(extensions.digest(p_token, 'sha256'), 'hex');
begin
  if not exists (select 1 from private.app_users
                  where id = me and role = 'admin' and not must_change) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if private.sign_in_gate(h) is distinct from 'code_setup_needed' then
    perform private.pass_gate(h);
  elsif not exists (select 1 from private.admin_tokens
                     where token_hash = h and confirmed_at > now() - interval '10 minutes') then
    raise exception 'confirm_needed' using errcode = '28000';
  end if;
  return me;
end $$;

create or replace function public.code_state(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return (select jsonb_build_object('on', c.on_at is not null, 'since', c.on_at,
            'recovery', coalesce(cardinality(c.recovery), 0),
            'needed', r.admins_need_code, 'admin', u.role = 'admin')
    from private.app_users u
    cross join private.sign_in_rules r
    left join private.user_codes c on c.user_id = u.id
   where u.id = me);
end $$;

-- A new secret, shown once; it counts once its first code is given.
create or replace function public.code_setup_start(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.code_owner(p_token);
  s bytea := extensions.gen_random_bytes(20);
begin
  insert into private.user_codes as c (user_id, pending)
    values (me, extensions.pgp_sym_encrypt_bytea(s, private.codes_key()))
  on conflict (user_id) do update set pending = excluded.pending;
  return jsonb_build_object('secret', private.base32(s),
    'name', (select username from private.app_users where id = me));
end $$;

-- {"recovery": [ten codes]} or {"error": wrong_code}.
create or replace function public.code_setup_finish(p_token text, p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.code_owner(p_token);
  h text := encode(extensions.digest(p_token, 'sha256'), 'hex');
  c private.user_codes;
  v_step bigint;
  v_codes jsonb;
begin
  select * into c from private.user_codes where user_id = me for update;
  if c.pending is null then raise exception 'bad_request' using errcode = '22023'; end if;
  v_step := private.code_step(extensions.pgp_sym_decrypt_bytea(c.pending, private.codes_key()),
                              regexp_replace(coalesce(p_code, ''), '\D', '', 'g'), 0);
  if v_step is null then return jsonb_build_object('error', 'wrong_code'); end if;
  update private.user_codes
     set secret = pending, pending = null, on_at = now(), last_step = v_step,
         failed = 0, locked_until = null
   where user_id = me;
  v_codes := private.new_recovery_codes(me);
  -- The other places they are signed in give a code of the new one.
  update private.admin_tokens set code_at = case when token_hash = h then now() end
   where user_id = me;
  update private.user_devices d
     set code_at = case when d.device_hash = t.device_hash then now() end
    from private.admin_tokens t where t.token_hash = h and d.user_id = me;
  perform private.sign_in_changed(me, 'An authenticator was set up',
    (select full_name from private.app_users where id = me) || ' now signs in with a code.');
  return jsonb_build_object('recovery', v_codes);
end $$;

create or replace function public.code_new_recovery(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.code_owner(p_token);
begin
  if not exists (select 1 from private.user_codes where user_id = me and on_at is not null) then
    raise exception 'bad_request' using errcode = '22023';
  end if;
  return jsonb_build_object('recovery', private.new_recovery_codes(me));
end $$;

-- Not while the office needs one of every admin, nor while an admin's code
-- is what lets new devices in.
create or replace function public.code_off(p_token text)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.code_owner(p_token);
begin
  if exists (select 1 from private.sign_in_rules where admins_need_code or approve_devices) then
    raise exception 'code_in_use' using errcode = '22023';
  end if;
  delete from private.user_codes where user_id = me;
  perform private.sign_in_changed(me, 'An authenticator was switched off',
    (select full_name from private.app_users where id = me) || ' signs in with only a password again.');
end $$;

-- Another admin lost their phone and their recovery codes: they sign in
-- again and set up a new one.
create or replace function public.admin_code_reset(p_token text, p_user bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare me bigint := private.code_owner(p_token);
begin
  if p_user = me then raise exception 'own_account' using errcode = '22023'; end if;
  delete from private.user_codes where user_id = p_user and on_at is not null;
  if not found then raise exception 'unknown_user' using errcode = '22023'; end if;
  delete from private.admin_tokens where user_id = p_user;
  update private.user_devices set code_at = null where user_id = p_user;
  perform private.sign_in_changed(me, 'An authenticator was reset',
    (select full_name from private.app_users where id = p_user) || ' can set up a new one.');
end $$;

-- ---- The office's rules, and its devices ------------------------------------

create or replace function private.need_admin(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if not exists (select 1 from private.app_users where id = me and role = 'admin') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return me;
end $$;

create or replace function public.admin_sign_in_rules(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.need_admin(p_token);
begin
  return (select jsonb_build_object('min_version', r.min_version,
      'admins_need_code', r.admins_need_code, 'approve_devices', r.approve_devices,
      'hours_from', to_char(r.hours_from, 'HH24:MI'), 'hours_to', to_char(r.hours_to, 'HH24:MI'),
      'hours_days', to_jsonb(r.hours_days),
      'own_code', exists (select 1 from private.user_codes where user_id = me and on_at is not null),
      'admins', coalesce((select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name,
                   'code', c.on_at is not null) order by u.full_name)
                 from private.app_users u left join private.user_codes c on c.user_id = u.id
                where u.active and u.role = 'admin'), '[]'::jsonb),
      'devices', coalesce((select jsonb_agg(x order by x->>'state' desc, x->>'last_seen' desc)
                 from (select jsonb_build_object('id', d.id, 'user_id', u.id, 'name', u.full_name,
                         'device', d.name, 'state', d.state, 'first_seen', d.first_seen,
                         'last_seen', d.last_seen) x
                        from private.user_devices d
                        join private.app_users u on u.id = d.user_id and u.active
                       where d.state <> 'approved' or d.last_seen > now() - interval '90 days'
                       order by d.state desc, d.last_seen desc limit 200) y), '[]'::jsonb))
    from private.sign_in_rules r where r.id = 1);
end $$;

-- Saves the rules. Never one that would keep out the admin who saves it:
--   need_own_code: they have no authenticator themself.
--   version_too_new: newer than the one they are using.
create or replace function public.admin_sign_in_rules_save(p_token text, p_rules jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.need_admin(p_token);
  o private.sign_in_rules;
  n private.sign_in_rules;
begin
  select * into o from private.sign_in_rules where id = 1 for update;
  n := o;
  if p_rules ? 'min_version' then n.min_version := coalesce(btrim(p_rules->>'min_version'), ''); end if;
  if p_rules ? 'admins_need_code' then n.admins_need_code := (p_rules->>'admins_need_code')::boolean; end if;
  if p_rules ? 'approve_devices' then n.approve_devices := (p_rules->>'approve_devices')::boolean; end if;
  if p_rules ? 'hours_from' then
    n.hours_from := nullif(p_rules->>'hours_from', '')::time;
    n.hours_to := nullif(p_rules->>'hours_to', '')::time;
  end if;
  if p_rules ? 'hours_days' then
    select coalesce(array_agg(distinct d::int order by d::int), '{}') into n.hours_days
      from jsonb_array_elements_text(p_rules->'hours_days') d where d ~ '^[1-7]$';
  end if;
  if n.min_version <> '' and n.min_version !~ '^\d{1,3}\.\d{1,3}\.\d{1,3}$'
     or (n.hours_from is null) <> (n.hours_to is null)
     or n.hours_from = n.hours_to
     or n.hours_from is not null and cardinality(n.hours_days) = 0
     or n.admins_need_code is null or n.approve_devices is null then
    raise exception 'bad_request' using errcode = '22023';
  end if;
  if private.version_number(n.min_version)
     > private.version_number(private.request_header('x-sahub-version')) then
    raise exception 'version_too_new' using errcode = '22023';
  end if;
  if (n.admins_need_code and not o.admins_need_code or n.approve_devices and not o.approve_devices)
     and not exists (select 1 from private.user_codes where user_id = me and on_at is not null) then
    raise exception 'need_own_code' using errcode = '22023';
  end if;
  if n.approve_devices and not o.approve_devices then
    -- Whoever is waiting from an earlier time waits no more; refused stays.
    update private.user_devices set state = 'approved' where state = 'waiting';
  end if;
  update private.sign_in_rules
     set min_version = n.min_version, admins_need_code = n.admins_need_code,
         approve_devices = n.approve_devices, hours_from = n.hours_from,
         hours_to = n.hours_to, hours_days = n.hours_days, updated_at = now()
   where id = 1;
  if to_jsonb(o) - 'updated_at' <> to_jsonb(n) - 'updated_at' then
    perform private.sign_in_changed(me, 'The rules for signing in were changed',
      'See Settings, Security.', to_jsonb(n) - 'id' - 'updated_at');
  end if;
  return public.admin_sign_in_rules(p_token);
end $$;

-- Lets a device in, or keeps it out (and ends its sign-ins).
create or replace function public.admin_device_decide(p_token text, p_id bigint, p_in boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.need_admin(p_token);
  d private.user_devices;
begin
  select * into d from private.user_devices where id = p_id for update;
  if d.id is null or p_in is null then raise exception 'not_found' using errcode = '22023'; end if;
  if not p_in and d.device_hash = private.request_device() then
    raise exception 'own_account' using errcode = '22023';
  end if;
  update private.user_devices
     set state = case when p_in then 'approved' else 'refused' end,
         decided_by = me, decided_at = now(), code_at = case when p_in then code_at end
   where id = p_id;
  if not p_in then
    delete from private.admin_tokens where user_id = d.user_id and device_hash = d.device_hash;
  end if;
  insert into private.audit_log (actor, actor_id, action, table_name, record_id, new_row)
  select coalesce(a.full_name, a.username), a.id, 'changed', 'user_devices', d.id::text,
         jsonb_build_object('device', d.name, 'of', (select full_name from private.app_users where id = d.user_id),
                            'state', case when p_in then 'approved' else 'refused' end)
    from private.app_users a where a.id = me;
end $$;

-- A new password means a code again wherever it is used.
create or replace function private.login_tries_reset()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.hash is distinct from old.hash then
    delete from private.login_account_tries where user_id = new.id;
    update private.user_devices set code_at = null where user_id = new.id;
    new.failed_attempts := 0;
    new.locked_until := null;
  end if;
  return new;
end $$;

-- ---- Who may call what ------------------------------------------------------

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname = any (array['request_header', 'request_device',
              'version_number', 'week_began', 'in_sign_in_hours', 'codes_key', 'code_at_step', 'code_step',
              'base32', 'new_recovery_codes', 'take_code', 'sign_in_changed', 'sign_in_gate', 'pass_gate',
              'token_user', 'token_role', 'token_user_any', 'check_sign_in', 'signed_in', 'tie_to_device',
              'code_owner', 'need_admin', 'login_tries_reset']) loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname = any (array['user_login', 'user_sign_in',
              'user_session', 'user_session_touch', 'user_confirm', 'code_give', 'code_state',
              'code_setup_start', 'code_setup_finish', 'code_new_recovery', 'code_off', 'admin_code_reset',
              'admin_sign_in_rules', 'admin_sign_in_rules_save', 'admin_device_decide']) loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $$;
