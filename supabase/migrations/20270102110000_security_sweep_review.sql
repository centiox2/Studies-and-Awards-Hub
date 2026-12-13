-- Code review of the security sweep (2026-12-13):
--
-- * Two clients can share a name. A folder already linked to one client
--   is never offered to another by its name (drive_folders_taken).
-- * The office shares one internet address: 20 wrong passwords in 15
--   minutes from everyone together could lock the whole office out. The
--   limit is 50; each account still locks after 5 of its own. A locked
--   address answers "address_locked" (an admin resetting a password can't
--   lift it, so the app says to wait instead).
-- * Also refused: macro-enabled Office files (.docm, .xlsm, .pptm, …) and
--   web pages and drawings that can run scripts (.html, .svg, .mht, …).

create or replace function private.risky_file_name(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select lower(substring(rtrim(coalesce(p_name, ''), '. ') from '\.([^.]+)$'))
    = any (array[
      'exe','com','scr','pif','cpl','msi','msp','mst','msc','dll','sys','drv',
      'bat','cmd','ps1','ps1xml','ps2','psc1','psm1','psd1','vb','vbs','vbe',
      'js','jse','ws','wsf','wsc','wsh','hta','lnk','url','scf','inf','reg',
      'jar','application','appref-ms','appx','appxbundle','msix','msixbundle',
      'gadget','chm','iso','img','vhd','vhdx','apk','sh','settingcontent-ms',
      'library-ms','search-ms','xll','xlam','ppam',
      'docm','dotm','xlsm','xltm','xlsb','pptm','potm','ppsm','sldm',
      'html','htm','xhtml','shtml','mht','mhtml','svg','svgz'
    ]);
$$;

-- Of these folders, the ones linked to a client other than p_rec.
create or replace function public.drive_folders_taken(p_ids text[], p_rec text)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(d.folder_id), '{}')
    from private.drive_folders d
   where d.folder_id = any (coalesce(p_ids, '{}'))
     and d.rec_id is distinct from p_rec;
$$;
revoke all on function public.drive_folders_taken(text[], text) from public, anon, authenticated;
grant execute on function public.drive_folders_taken(text[], text) to service_role;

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
  v_lock timestamptz;
begin
  -- An address that kept guessing waits, before any password is checked.
  select locked_until into v_lock from private.login_addresses
   where address = v_addr;
  if v_lock > now() then
    return jsonb_build_object('error', 'address_locked');
  end if;
  select * into u from private.app_users
  where username = lower(trim(left(coalesce(p_username, ''), 256)))
  for update;
  eligible := u.id is not null and u.active and
    (u.locked_until is null or u.locked_until <= now());
  password_hash := case when eligible then u.hash else extensions.gen_salt('bf', 10) end;
  candidate := extensions.crypt(left(coalesce(p_password, ''), 1024), password_hash);
  -- Old entries go; only real accounts are noted (never unknown names).
  delete from private.sign_in_log where at < now() - interval '90 days';
  delete from private.login_addresses
   where window_start < now() - interval '1 day'
     and (locked_until is null or locked_until < now());
  if not eligible or candidate is distinct from u.hash then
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
end $$;
revoke all on function public.user_login(text, text, boolean) from public;
grant execute on function public.user_login(text, text, boolean) to anon, authenticated;
