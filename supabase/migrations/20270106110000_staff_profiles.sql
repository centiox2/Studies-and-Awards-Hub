-- Staff profiles and the welcome checklist for new people.
--
-- * private.staff_profiles: each account's work basics: job title, work
--   phone, work email and start date (name and department come from the
--   account). Work basics only, no private HR details. Everyone signed in
--   reads everyone's; the person changes their own (not the start date);
--   an admin changes anyone's, the start date too.
-- * private.staff_photos: a small square JPEG (64 KB at most, the app
--   sends 256 × 256), with a version so devices keep it until it changes.
-- * public.staff_profile: also the person's open tasks and latest few,
--   only those the viewer may see (private.can_see_task), and nothing of
--   tasks without Daily reports among the viewer's pages; and when they
--   were last active.
-- * private.staff_onboarding: a new person's welcome checklist, started
--   when they choose their own password in place of the admin's temporary
--   one. Steps: a photo and phone (worked out from the profile),
--   notifications, the tour, and who's who. It follows them to every
--   device; "Finish later" puts it away. Admins see everyone's progress.

create table if not exists private.staff_profiles (
  user_id bigint primary key
    references private.app_users (id) on delete cascade,
  job_title text not null default '' check (length(job_title) <= 80),
  phone text not null default '' check (length(phone) <= 30),
  work_email text not null default '' check (length(work_email) <= 120),
  start_date date
    check (start_date between date '1980-01-01' and date '2100-12-31'),
  updated_by bigint references private.app_users (id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table private.staff_profiles enable row level security;
revoke all on private.staff_profiles from public, anon, authenticated;

create table if not exists private.staff_photos (
  user_id bigint primary key
    references private.app_users (id) on delete cascade,
  photo bytea not null check (octet_length(photo) between 100 and 65536),
  version int not null default 1,
  updated_by bigint references private.app_users (id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table private.staff_photos enable row level security;
revoke all on private.staff_photos from public, anon, authenticated;

create table if not exists private.staff_onboarding (
  user_id bigint primary key
    references private.app_users (id) on delete cascade,
  started_at timestamptz not null default now(),
  notifications_at timestamptz,
  tour_at timestamptz,
  whos_who_at timestamptz,
  dismissed_at timestamptz
);
alter table private.staff_onboarding enable row level security;
revoke all on private.staff_onboarding from public, anon, authenticated;

-- Whether [p_user] is an active admin.
create or replace function private.staff_is_admin(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select role = 'admin' and active
                     from private.app_users where id = p_user), false);
$$;

-- Whether [p_user] may see Daily reports tasks (no page list, or one with
-- Daily reports in it).
create or replace function private.staff_sees_tasks(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from private.app_users
                      where id = p_user and pages is not null
                        and not ('dailyReports' = any (pages)));
$$;

-- The person signed in, and whether they may change [p_user]'s profile
-- (their own, or anyone's as an admin).
create or replace function private.staff_editor(p_token text, p_user bigint)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if p_user is null
     or not exists (select 1 from private.app_users where id = p_user) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if p_user <> me and not private.staff_is_admin(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return me;
end $$;

-- Someone's profile as [p_viewer] sees it.
create or replace function private.staff_profile_json(p_viewer bigint, p_user bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  u record;
  p private.staff_profiles;
  v_admin boolean := private.staff_is_admin(p_viewer);
  v_tasks boolean := private.staff_sees_tasks(p_viewer);
begin
  select id, full_name, active, department_id, report_access, last_sign_in
    into u from private.app_users where id = p_user;
  if u.id is null then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  select * into p from private.staff_profiles where user_id = p_user;
  return jsonb_build_object(
    'id', u.id,
    'full_name', u.full_name,
    'active', u.active,
    'department_id', u.department_id,
    'department', (select name from public.departments where id = u.department_id),
    'head', u.report_access = 'head',
    'job_title', coalesce(p.job_title, ''),
    -- A switched-off account's contact details: admins only.
    'phone', case when u.active or v_admin then coalesce(p.phone, '') else '' end,
    'work_email', case when u.active or v_admin
                       then coalesce(p.work_email, '') else '' end,
    'start_date', p.start_date,
    'photo_version', (select version from private.staff_photos where user_id = u.id),
    -- greatest() leaves out nulls: the last sign-in or the last time a
    -- device of theirs checked in, whichever is later.
    'last_active', greatest(u.last_sign_in,
                            (select max(t.last_seen) from private.admin_tokens t
                              where t.user_id = u.id)),
    'can_edit', p_viewer = u.id or v_admin,
    'can_edit_start', v_admin,
    'open_tasks', case when v_tasks then (
      select count(*) from public.activity_reports r
       where r.user_id = u.id and r.status <> 'done'
         and private.can_see_task(p_viewer, r)) end,
    'recent_tasks', case when v_tasks then coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', t.id, 'description', left(t.description, 200),
          'status', t.status, 'due_date', t.due_date,
          'updated_at', t.updated_at)
          order by t.updated_at desc, t.id desc)
        from (select r.* from public.activity_reports r
               where r.user_id = u.id and private.can_see_task(p_viewer, r)
               order by r.updated_at desc, r.id desc
               limit 5) t), '[]'::jsonb) end);
end $$;

-- Everyone active, by name: for avatars, names and "Who's who".
create or replace function public.staff_directory(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.token_user(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', u.id, 'full_name', u.full_name,
        'department_id', u.department_id, 'department', d.name,
        'head', u.report_access = 'head',
        'job_title', coalesce(p.job_title, ''),
        'photo_version', ph.version)
        order by lower(u.full_name), u.id)
      from private.app_users u
      left join public.departments d on d.id = u.department_id
      left join private.staff_profiles p on p.user_id = u.id
      left join private.staff_photos ph on ph.user_id = u.id
     where u.active), '[]'::jsonb);
end $$;

-- One person's profile, for anyone signed in.
create or replace function public.staff_profile(p_token text, p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  return private.staff_profile_json(private.token_user(p_token), p_user);
end $$;

-- Changes a profile's work basics (their own, or anyone's as an admin;
-- only an admin changes the start date). Returns the profile.
create or replace function public.staff_profile_save(
  p_token text, p_user bigint, p_job_title text, p_phone text,
  p_work_email text, p_start_date date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.staff_editor(p_token, p_user);
  v_title text := btrim(regexp_replace(coalesce(p_job_title, ''), '\s+', ' ', 'g'));
  v_phone text := btrim(regexp_replace(coalesce(p_phone, ''), '\s+', ' ', 'g'));
  v_email text := lower(btrim(coalesce(p_work_email, '')));
  v_start date;
begin
  if length(v_title) > 80 then
    raise exception 'title_too_long' using errcode = '22023';
  end if;
  -- A phone number: digits, spaces, brackets, dashes, dots, an optional
  -- leading +; 7 to 15 digits.
  if v_phone <> '' and (
       length(v_phone) > 30
       or v_phone !~ '^\+?[0-9() .-]+$'
       or length(regexp_replace(v_phone, '[^0-9]', '', 'g')) not between 7 and 15) then
    raise exception 'bad_phone' using errcode = '22023';
  end if;
  if v_email <> '' and (
       length(v_email) > 120
       or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s.]{2,}$') then
    raise exception 'bad_email' using errcode = '22023';
  end if;
  if p_start_date is not null and (
       p_start_date < date '1980-01-01'
       or p_start_date > (now() at time zone 'Africa/Nairobi')::date + 366) then
    raise exception 'bad_start_date' using errcode = '22023';
  end if;
  select start_date into v_start from private.staff_profiles where user_id = p_user;
  if p_start_date is distinct from v_start and not private.staff_is_admin(me) then
    raise exception 'start_date_admin_only' using errcode = '42501';
  end if;
  insert into private.staff_profiles
    (user_id, job_title, phone, work_email, start_date, updated_by, updated_at)
  values (p_user, v_title, v_phone, v_email, p_start_date, me, now())
  on conflict (user_id) do update
    set job_title = excluded.job_title, phone = excluded.phone,
        work_email = excluded.work_email, start_date = excluded.start_date,
        updated_by = excluded.updated_by, updated_at = now();
  return private.staff_profile_json(me, p_user);
end $$;

-- A person's photo (base64 JPEG) and its version; null without one.
create or replace function public.staff_photo(p_token text, p_user bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.token_user(p_token);
  return (select jsonb_build_object(
      'user_id', ph.user_id, 'version', ph.version,
      'photo', translate(encode(ph.photo, 'base64'), E'\n', ''))
    from private.staff_photos ph where ph.user_id = p_user);
end $$;

-- Sets a photo (base64 JPEG, 64 KB at most) or removes it (null or '').
-- Their own, or anyone's as an admin. Returns {"version"}: null once
-- removed.
create or replace function public.staff_photo_set(p_token text, p_user bigint, p_photo text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.staff_editor(p_token, p_user);
  v_bytes bytea;
  v_len int;
  v_version int;
begin
  if p_photo is null or btrim(p_photo) = '' then
    delete from private.staff_photos where user_id = p_user;
    return jsonb_build_object('version', null);
  end if;
  -- 64 KB is about 87,400 base64 characters: refuse more before decoding.
  if length(p_photo) > 90000 then
    raise exception 'photo_too_big' using errcode = '22023';
  end if;
  begin
    v_bytes := decode(p_photo, 'base64');
  exception when others then
    raise exception 'bad_photo' using errcode = '22023';
  end;
  v_len := octet_length(v_bytes);
  if v_len > 65536 then
    raise exception 'photo_too_big' using errcode = '22023';
  end if;
  -- A whole JPEG: starts FF D8 FF, ends FF D9.
  if v_len < 100
     or substring(v_bytes from 1 for 3) <> '\xffd8ff'::bytea
     or substring(v_bytes from v_len - 1 for 2) <> '\xffd9'::bytea then
    raise exception 'bad_photo' using errcode = '22023';
  end if;
  insert into private.staff_photos (user_id, photo, version, updated_by, updated_at)
  values (p_user, v_bytes, 1, me, now())
  on conflict (user_id) do update
    set photo = excluded.photo, version = private.staff_photos.version + 1,
        updated_by = excluded.updated_by, updated_at = now()
  returning version into v_version;
  return jsonb_build_object('version', v_version);
end $$;

-- ---------------------------------------------------------------------------
-- The welcome checklist
-- ---------------------------------------------------------------------------

-- Where [p_user] is with it. "profile" is a photo and a phone number.
create or replace function private.staff_onboarding_json(p_user bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  o private.staff_onboarding;
  v_profile boolean;
  v_done int;
begin
  select * into o from private.staff_onboarding where user_id = p_user;
  v_profile := exists (select 1 from private.staff_photos where user_id = p_user)
           and exists (select 1 from private.staff_profiles
                        where user_id = p_user and phone <> '');
  v_done := v_profile::int + (o.notifications_at is not null)::int
          + (o.tour_at is not null)::int + (o.whos_who_at is not null)::int;
  return jsonb_build_object(
    'user_id', p_user,
    'started', o.user_id is not null,
    'started_at', o.started_at,
    'dismissed', o.dismissed_at is not null,
    'profile', v_profile,
    'notifications', o.notifications_at is not null,
    'tour', o.tour_at is not null,
    'whos_who', o.whos_who_at is not null,
    'done', v_done,
    'total', 4);
end $$;

-- Choosing their own password in place of the temporary one starts it,
-- for new accounts only (made in the last 60 days): someone long here whose
-- password an admin reset doesn't get a welcome.
create or replace function private.staff_onboarding_begin()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.must_change and not new.must_change
     and new.created_at > now() - interval '60 days' then
    insert into private.staff_onboarding (user_id) values (new.id)
    on conflict (user_id) do nothing;
  end if;
  return null;
end $$;

drop trigger if exists staff_onboarding_begin on private.app_users;
create trigger staff_onboarding_begin
  after update of must_change on private.app_users
  for each row execute function private.staff_onboarding_begin();

create or replace function public.onboarding_status(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  return private.staff_onboarding_json(private.token_user(p_token));
end $$;

-- Ticks a step ('notifications', 'tour', 'whos_who'), puts the checklist
-- away ('dismiss'), or starts it for someone who opens it themselves
-- ('start'). Returns where they are.
create or replace function public.onboarding_mark(p_token text, p_step text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if p_step is null
     or p_step not in ('start', 'notifications', 'tour', 'whos_who', 'dismiss') then
    raise exception 'bad_step' using errcode = '22023';
  end if;
  insert into private.staff_onboarding (user_id) values (me)
  on conflict (user_id) do nothing;
  update private.staff_onboarding
     set notifications_at = case when p_step = 'notifications'
                                 then coalesce(notifications_at, now()) else notifications_at end,
         tour_at = case when p_step = 'tour' then coalesce(tour_at, now()) else tour_at end,
         whos_who_at = case when p_step = 'whos_who'
                            then coalesce(whos_who_at, now()) else whos_who_at end,
         dismissed_at = case when p_step = 'dismiss'
                             then coalesce(dismissed_at, now()) else dismissed_at end
   where user_id = me;
  return private.staff_onboarding_json(me);
end $$;

-- Admin: every account's progress (those who never had the checklist
-- say "started": false).
create or replace function public.admin_onboarding_progress(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  return coalesce((
    select jsonb_agg(private.staff_onboarding_json(u.id) order by u.id)
      from private.app_users u), '[]'::jsonb);
end $$;

revoke all on function private.staff_is_admin(bigint) from public, anon, authenticated;
revoke all on function private.staff_sees_tasks(bigint) from public, anon, authenticated;
revoke all on function private.staff_editor(text, bigint) from public, anon, authenticated;
revoke all on function private.staff_profile_json(bigint, bigint) from public, anon, authenticated;
revoke all on function private.staff_onboarding_json(bigint) from public, anon, authenticated;
revoke all on function private.staff_onboarding_begin() from public, anon, authenticated;
revoke all on function public.staff_directory(text) from public;
revoke all on function public.staff_profile(text, bigint) from public;
revoke all on function public.staff_profile_save(text, bigint, text, text, text, date) from public;
revoke all on function public.staff_photo(text, bigint) from public;
revoke all on function public.staff_photo_set(text, bigint, text) from public;
revoke all on function public.onboarding_status(text) from public;
revoke all on function public.onboarding_mark(text, text) from public;
revoke all on function public.admin_onboarding_progress(text) from public;
grant execute on function public.staff_directory(text) to anon, authenticated;
grant execute on function public.staff_profile(text, bigint) to anon, authenticated;
grant execute on function public.staff_profile_save(text, bigint, text, text, text, date) to anon, authenticated;
grant execute on function public.staff_photo(text, bigint) to anon, authenticated;
grant execute on function public.staff_photo_set(text, bigint, text) to anon, authenticated;
grant execute on function public.onboarding_status(text) to anon, authenticated;
grant execute on function public.onboarding_mark(text, text) to anon, authenticated;
grant execute on function public.admin_onboarding_progress(text) to anon, authenticated;

-- The activity log notes profile changes (not photos: too big to keep).
drop trigger if exists audit_row on private.staff_profiles;
create trigger audit_row after insert or update or delete on private.staff_profiles
  for each row execute function private.audit_row();
