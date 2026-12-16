-- Whole-app code review (2026-12-16), the server's part:
--
-- * Sign-in lockout per account AND address: five wrong passwords from one
--   address lock that account there only, so someone elsewhere on the
--   internet can't keep the office locked out of an account by guessing
--   on purpose. The account itself still locks after 20 wrong passwords
--   from anywhere within 15 minutes (many addresses guessing together).
--   A new password lifts its locks. Callers that come with no address
--   ("unknown") skip the per-address limit instead of sharing one.
-- * risky_file_name: spaces and invisible characters at the end of a name
--   no longer hide its ending ("x.exe "), and more endings that run
--   code are refused (Python, Access databases, .jnlp, .diagcab, …).
-- * A client's contact is no longer matched by a one-letter-off first
--   name when an account with that exact first name exists (switched off,
--   say): "Kevin" left the team; "Kelvin" doesn't get Kevin's clients.
-- * drive_visa_allowed: a visa task's folder is only looked in when the
--   person doing the task and the one who gave it may both see the
--   client whose folder it is in (the check ticks steps by file name).

-- Sign-in ------------------------------------------------------------------
create table if not exists private.login_account_tries (
  user_id bigint not null references private.app_users (id) on delete cascade,
  address text not null,
  failed integer not null default 0,
  window_start timestamptz not null default now(),
  locked_until timestamptz,
  primary key (user_id, address)
);
alter table private.login_account_tries enable row level security;
revoke all on private.login_account_tries from public, anon, authenticated;

-- A new password (reset by an admin, or changed) lifts its locks.
create or replace function private.login_tries_reset()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.hash is distinct from old.hash then
    delete from private.login_account_tries where user_id = new.id;
    new.failed_attempts := 0;
    new.locked_until := null;
  end if;
  return new;
end $$;
revoke all on function private.login_tries_reset() from public, anon, authenticated;
drop trigger if exists app_users_login_tries_reset on private.app_users;
create trigger app_users_login_tries_reset
  before update of hash on private.app_users
  for each row execute function private.login_tries_reset();

create or replace function public.user_login(
  p_username text, p_password text, p_remember boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
  update private.app_users
    set failed_attempts = 0, locked_until = null, last_sign_in = now()
    where id = u.id;
  delete from private.login_account_tries
   where user_id = u.id and address = v_addr;
  insert into private.sign_in_log (user_id, ok) values (u.id, true);
  return jsonb_build_object('token', private.new_user_token(u.id, p_remember),
                            'user', private.user_json(u.id));
end $$;
revoke all on function public.user_login(text, text, boolean) from public;
grant execute on function public.user_login(text, text, boolean) to anon, authenticated;

-- Files that run code -----------------------------------------------------
create or replace function private.risky_file_name(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(lower(substring(
      regexp_replace(coalesce(p_name, ''),
        E'[\\s.\u00a0\u1680\u180e\u2000-\u200f\u2028-\u202f\u205f-\u2064\u3000\ufeff]+$', '')
      from '\.([^.]+)$'))
    = any (array[
      'exe','com','scr','pif','cpl','msi','msp','mst','msc','dll','sys','drv',
      'bat','cmd','ps1','ps1xml','ps2','psc1','psm1','psd1','vb','vbs','vbe',
      'js','jse','ws','wsf','wsc','wsh','hta','lnk','url','scf','inf','reg',
      'jar','application','appref-ms','appx','appxbundle','msix','msixbundle',
      'gadget','chm','iso','img','vhd','vhdx','apk','sh','settingcontent-ms',
      'library-ms','search-ms','xll','xlam','ppam',
      'docm','dotm','xlsm','xltm','xlsb','pptm','potm','ppsm','sldm',
      'html','htm','xhtml','shtml','mht','mhtml','svg','svgz',
      'xla','xlm','msh','msh1','msh2','mshxml','appinstaller','wsb',
      'diagcab','jnlp','py','pyw','pyc','pyz','mdb','mde','accdb','accde',
      'accdr','ade','adp'
    ]), false);
$$;
revoke all on function private.risky_file_name(text) from public, anon, authenticated;

-- A client's contact ------------------------------------------------------
-- Matched by hand first; then the one active account whose first name is
-- the same; then the one that is one letter away ("Winnie" / "Winne"), for
-- names of four letters or more, and only when no account at all (a
-- switched-off one included) has exactly that first name.
create or replace function private.student_contact_user(p_name text)
returns bigint language plpgsql stable security definer set search_path = '' as $$
declare
  n text := lower(btrim(coalesce(p_name, '')));
  uid bigint;
  hits bigint[];
begin
  if n = '' then return null; end if;
  select c.user_id into uid from private.student_contacts c where lower(c.name) = n;
  if found then return uid; end if;
  select array_agg(u.id) into hits from private.app_users u
    where u.active and lower(split_part(btrim(u.full_name), ' ', 1)) = n;
  if array_length(hits, 1) = 1 then return hits[1]; end if;
  if hits is not null or length(n) < 4 then return null; end if;
  if exists (select 1 from private.app_users u
              where lower(split_part(btrim(u.full_name), ' ', 1)) = n) then
    return null;
  end if;
  select array_agg(u.id) into hits from private.app_users u
    where u.active
      and extensions.levenshtein(lower(split_part(btrim(u.full_name), ' ', 1)), n) = 1;
  if array_length(hits, 1) = 1 then return hits[1]; end if;
  return null;
end $$;

-- Visa folders ------------------------------------------------------------
-- p_folders: the task's folder and the folders above it (up to the clients
-- folder). True when each person on the task may see every client of all
-- (or the client whose linked folder is one of these).
create or replace function public.drive_visa_allowed(p_report bigint, p_folders text[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(bool_and(
      private.user_sees_all_students(w.uid)
      or exists (select 1 from private.drive_folders d
                  where d.folder_id = any (coalesce(p_folders, '{}'))
                    and private.may_see_student(w.uid, d.rec_id))), false)
    from public.activity_reports r
    cross join lateral (values (r.user_id), (r.assigned_by)) w(uid)
   where r.id = p_report and w.uid is not null;
$$;
revoke all on function public.drive_visa_allowed(bigint, text[]) from public, anon, authenticated;
grant execute on function public.drive_visa_allowed(bigint, text[]) to service_role;
