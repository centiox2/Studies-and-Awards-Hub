-- Rights per action (Settings › Users › Roles, and per person): on top of
-- the access level and pages, the admin can take single actions away from
-- a role or a person: making receipts, giving tasks to others, approving
-- tasks, changing students, linking Drive folders and so on. Admins always
-- keep every action. A right can only take away what the access level
-- already allows; it never adds anything.
--
-- Also: the activity log can be searched (who, what, when, area, words),
-- and roles, client documents and receipts are now noted in it.

-- ---- 1. Which actions are taken away ---------------------------------------

alter table private.account_roles
  add column if not exists blocked text[] not null default '{}';
alter table private.app_users
  add column if not exists blocked text[] not null default '{}';

-- The action names the app knows. Some are kept by the app alone (exports
-- and bulk changes happen on the device); the rest are checked here too.
create or replace function private.clean_actions(p text[])
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct x order by x), '{}')
    from unnest(coalesce(p, '{}')) x
    where x in ('receipts', 'export_money',
                'assign', 'review', 'delete_tasks', 'bulk_tasks',
                'edit_students', 'student_docs', 'drive_folders',
                'export_students',
                'approve_leave', 'team_activity');
$$;
revoke all on function private.clean_actions(text[]) from public, anon, authenticated;

-- Whether account [p_user] may do [p_action]: admins always may; anyone
-- else unless it was taken away. Unknown or switched-off accounts may not.
create or replace function private.account_may(p_user bigint, p_action text)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((
    select u.role = 'admin' or not (p_action = any(u.blocked))
      from private.app_users u
      where u.id = p_user and u.active), false);
$$;
revoke all on function private.account_may(bigint, text) from public, anon, authenticated;

-- Refuses the signed-in person an action that was taken away from them.
create or replace function private.require_action(p_token text, p_action text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not private.account_may(private.token_user(p_token), p_action) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;
revoke all on function private.require_action(text, text) from public, anon, authenticated;

-- ---- 2. Roles and accounts carry them ---------------------------------------

create or replace function private.role_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id,
    'name', r.name,
    'base_role', r.base_role,
    'report_access', r.report_access,
    'pages', to_jsonb(r.pages),
    'cards', to_jsonb(r.cards),
    'blocked', to_jsonb(r.blocked),
    'members', (select count(*) from private.app_users u where u.role_id = r.id)
  )
  from private.account_roles r where r.id = p_id;
$$;

create or replace function private.user_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', u.id,
    'username', u.username,
    'full_name', u.full_name,
    'role', u.role,
    'staff_id', u.staff_id,
    'active', u.active,
    'must_change', u.must_change,
    'last_sign_in', u.last_sign_in,
    'locked', coalesce(u.locked_until > now(), false),
    'department_id', u.department_id,
    'report_access', u.report_access,
    'pages', to_jsonb(u.pages),
    'cards', to_jsonb(u.cards),
    'role_id', u.role_id,
    'sees_transactions', u.sees_transactions,
    'blocked', to_jsonb(u.blocked)
  )
  from private.app_users u where u.id = p_id;
$$;

create or replace function private.apply_role(p_token text, p_role bigint, p_users bigint[])
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint;
  r private.account_roles;
  changed bigint[];
begin
  begin
    me := private.token_user(p_token);
  exception when others then
    me := null; -- the old shared admin profile
  end;
  select * into r from private.account_roles where id = p_role;
  if r.id is null then
    raise exception 'unknown_role' using errcode = '22023';
  end if;
  if me = any(p_users) and r.base_role <> 'admin' then
    raise exception 'own_account' using errcode = '42501';
  end if;
  select coalesce(array_agg(id), '{}') into changed
    from private.app_users where id = any(p_users) and role <> r.base_role;
  update private.app_users
    set role = r.base_role, report_access = r.report_access,
        pages = r.pages, cards = r.cards, blocked = r.blocked,
        role_id = r.id, updated_at = now()
    where id = any(p_users);
  if not exists (select 1 from private.app_users where role = 'admin' and active) then
    raise exception 'last_admin' using errcode = '42501';
  end if;
  delete from private.admin_tokens where user_id = any(changed);
end $$;
revoke all on function private.apply_role(text, bigint, bigint[]) from public, anon, authenticated;

-- Admin: adds a role (no id) or changes one, and everyone who has it.
-- [blocked] is optional: left out, a role keeps the actions it had.
create or replace function public.admin_save_role(p_token text, p_role jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  rid bigint := nullif(p_role->>'id', '')::bigint;
  v_name text := trim(coalesce(p_role->>'name', ''));
  v_base text := coalesce(p_role->>'base_role', 'team');
  v_access text := coalesce(nullif(p_role->>'report_access', ''), 'employee');
  v_pages text[];
  v_cards text[];
  v_blocked text[];
  members bigint[];
begin
  perform private.check_token(p_token);
  if length(v_name) = 0 or length(v_name) > 40 then
    raise exception 'bad_role_name' using errcode = '22023';
  end if;
  if v_base not in ('admin', 'admin_team', 'director', 'team') then
    raise exception 'unknown_profile' using errcode = '22023';
  end if;
  if v_access not in ('employee', 'head', 'manager') then
    raise exception 'bad_access' using errcode = '22023';
  end if;
  if jsonb_typeof(p_role->'pages') = 'array' then
    select private.clean_pages(array_agg(x)) into v_pages
      from jsonb_array_elements_text(p_role->'pages') x;
    v_pages := coalesce(v_pages, '{}');
  end if;
  select private.clean_cards(array_agg(x)) into v_cards
    from jsonb_array_elements_text(coalesce(p_role->'cards', '[]'::jsonb)) x;
  if jsonb_typeof(p_role->'blocked') = 'array' then
    select private.clean_actions(array_agg(x)) into v_blocked
      from jsonb_array_elements_text(p_role->'blocked') x;
  elsif rid is not null then
    select blocked into v_blocked from private.account_roles where id = rid;
  end if;
  -- Admins keep every action.
  v_blocked := case when v_base = 'admin' then '{}'
                    else coalesce(v_blocked, '{}') end;
  if exists (select 1 from private.account_roles
             where lower(name) = lower(v_name) and id is distinct from rid) then
    raise exception 'role_name_taken' using errcode = '23505';
  end if;
  if rid is null then
    insert into private.account_roles
        (name, base_role, report_access, pages, cards, blocked)
      values (v_name, v_base, v_access, v_pages, v_cards, v_blocked)
      returning id into rid;
    return private.role_json(rid);
  end if;
  update private.account_roles
    set name = v_name, base_role = v_base, report_access = v_access,
        pages = v_pages, cards = v_cards, blocked = v_blocked,
        updated_at = now()
    where id = rid;
  if not found then
    raise exception 'unknown_role' using errcode = '22023';
  end if;
  select coalesce(array_agg(id), '{}') into members
    from private.app_users where role_id = rid;
  if cardinality(members) > 0 then
    perform private.apply_role(p_token, rid, members);
  end if;
  return private.role_json(rid);
end $$;

-- Admin: takes actions away from one person (their role, if any, stays
-- theirs only when the list matches it; the app shows "custom" otherwise).
create or replace function public.admin_set_user_actions(
  p_token text, p_user_id bigint, p_blocked text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_role text;
begin
  perform private.check_token(p_token);
  select role into v_role from private.app_users where id = p_user_id;
  if v_role is null then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  update private.app_users
    set blocked = case when v_role = 'admin' then '{}'
                       else private.clean_actions(p_blocked) end,
        updated_at = now()
    where id = p_user_id;
  return private.user_json(p_user_id);
end $$;
revoke all on function public.admin_set_user_actions(text, bigint, text[]) from public;
grant execute on function public.admin_set_user_actions(text, bigint, text[]) to anon, authenticated;

-- An account made an admin keeps every action; one moved away from admin
-- starts with none taken away (as before this change).
create or replace function private.admin_keeps_actions()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.role = 'admin' and new.blocked <> '{}' then
    new.blocked := '{}';
  end if;
  return new;
end $$;
revoke all on function private.admin_keeps_actions() from public, anon, authenticated;
drop trigger if exists admin_keeps_actions on private.app_users;
create trigger admin_keeps_actions before insert or update of role, blocked
  on private.app_users for each row execute function private.admin_keeps_actions();

-- ---- 3. The checks -----------------------------------------------------------

-- Giving tasks (and visa task lists) to others.
create or replace function private.can_assign(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.app_users where id = p_user and active)
     and private.account_may(p_user, 'assign');
$$;

-- The rest: a check at the start of each function, keeping its signature,
-- arguments, privileges and body (as security_audit_hardening did for
-- pages). A missing function or an unexpected definition stops here.
do $$
declare
  api record;
  definition text;
  guarded text;
begin
  for api in select * from (values
    ('public.receipt_issue(text,bigint,bigint,text)',
     'perform private.require_action(p_token, ''receipts'');'),
    ('public.report_review(text,bigint,text,text)',
     'perform private.require_action(p_token, ''review'');'),
    ('public.report_delete(text,bigint)',
     'perform private.require_action(p_token, ''delete_tasks'');'),
    ('public.students_reassign(text,text[],text)',
     'perform private.require_action(p_token, ''edit_students'');'),
    ('public.student_link_set(text,text,text,boolean)',
     'perform private.require_action(p_token, ''edit_students'');'),
    -- Notes stay open to everyone who sees the student.
    ('public.students_update(text,text,text,text,jsonb,text)',
     'if p_status is not null or p_steps is not null or p_contact is not null '
     'then perform private.require_action(p_token, ''edit_students''); end if;'),
    ('public.student_document_save(text,text,bigint,text,text,date,text)',
     'perform private.require_action(p_token, ''student_docs'');'),
    ('public.student_document_delete(text,bigint)',
     'perform private.require_action(p_token, ''student_docs'');'),
    ('public.drive_student_link(text,text,text,text,text)',
     'perform private.require_action(p_token, ''drive_folders'');'),
    ('public.team_activity(text,date)',
     'perform private.require_action(p_token, ''team_activity'');')
  ) as list(signature, guard)
  loop
    definition := pg_get_functiondef(api.signature::regprocedure);
    if position('private.require_action(' in definition) > 0 then
      continue; -- already guarded (migration run again)
    end if;
    guarded := regexp_replace(definition, E'\nbegin\\M',
      E'\nbegin\n  ' || api.guard, 'i');
    if guarded = definition then
      raise exception 'Action check could not be installed for %', api.signature;
    end if;
    execute guarded;
  end loop;
end $$;

-- ---- 4. Activity log: searchable, and more of it ----------------------------

create or replace function private.audit_row()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  o jsonb := case when tg_op <> 'INSERT' then private.audit_clean(to_jsonb(old)) end;
  n jsonb := case when tg_op <> 'DELETE' then private.audit_clean(to_jsonb(new)) end;
  keys text[];
  pk text;
begin
  if tg_op = 'UPDATE' then
    -- Re-uploads write rows unchanged: nothing to note.
    select array_agg(k order by k) into keys
      from jsonb_object_keys(n) k
      -- Sign-ins and lock-outs aren't edits.
      where k not in ('updated_at', 'last_login', 'last_seen', 'last_sign_in',
                      'failed_logins', 'failed_attempts', 'tries',
                      'locked_until')
        and (o -> k) is distinct from (n -> k);
    if keys is null then return null; end if;
  end if;
  pk := coalesce(n, o) ->> case tg_table_name
    when 'app_settings' then 'key'
    when 'day_notes' then 'day_id'
    when 'ai_summary_access' then 'user_id'
    when 'payment_receipts' then 'receipt_no'
    when 'staff_profiles' then 'user_id'
    when 'leave_allowances' then 'user_id'
    when 'leave_allowance_defaults' then 'type'
    else 'id' end;
  insert into private.audit_log (actor, actor_id, action, table_name,
                                 record_id, changed, old_row, new_row)
  values (
    coalesce(nullif(current_setting('app.actor', true), ''), 'System'),
    nullif(current_setting('app.actor_id', true), '')::bigint,
    case tg_op when 'INSERT' then 'added' when 'UPDATE' then 'changed'
               else 'deleted' end,
    tg_table_name, pk, coalesce(keys, '{}'), o, n);
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['account_roles', 'student_documents', 'payment_receipts']
  loop
    execute format('drop trigger if exists audit_row on private.%I', t);
    execute format(
      'create trigger audit_row after insert or update or delete on private.%I '
      'for each row execute function private.audit_row()', t);
  end loop;
end $$;

create index if not exists audit_log_actor on private.audit_log (actor_id, id desc);
create index if not exists audit_log_table on private.audit_log (table_name, id desc);

-- Admins: the log, newest first, a page at a time, narrowed by
-- [p_filter]: before (an id), limit (1–200, 100), tables (names), actor_id,
-- action (added/changed/deleted), from/to (dates, Kenya time, inclusive)
-- and q (words found in the record or what changed). Returns
-- {entries, more}.
create or replace function public.audit_search(p_token text, p_filter jsonb default '{}')
returns jsonb language plpgsql stable security definer set search_path = ''
set "TimeZone" to 'Africa/Nairobi' as $$
declare
  f jsonb := coalesce(p_filter, '{}'::jsonb);
  v_before bigint := nullif(f->>'before', '')::bigint;
  v_limit int := least(greatest(coalesce(nullif(f->>'limit', '')::int, 100), 1), 200);
  v_tables text[];
  v_actor bigint := nullif(f->>'actor_id', '')::bigint;
  v_action text := nullif(f->>'action', '');
  v_from date := nullif(f->>'from', '')::date;
  v_to date := nullif(f->>'to', '')::date;
  v_q text := nullif(trim(left(coalesce(f->>'q', ''), 100)), '');
  rows jsonb;
  n int;
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_action is not null and v_action not in ('added', 'changed', 'deleted') then
    raise exception 'bad_request' using errcode = '22023';
  end if;
  if jsonb_typeof(f->'tables') = 'array' then
    select array_agg(x) into v_tables
      from jsonb_array_elements_text(f->'tables') x;
  end if;
  if v_q is not null then
    -- Found as typed: % and _ match themselves.
    v_q := '%' || replace(replace(replace(v_q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;
  select coalesce(jsonb_agg(to_jsonb(a) order by a.id desc), '[]'), count(*)
    into rows, n
    from (
      select * from private.audit_log l
      where (v_before is null or l.id < v_before)
        and (v_tables is null or l.table_name = any(v_tables))
        and (v_actor is null or l.actor_id = v_actor)
        and (v_action is null or l.action = v_action)
        and (v_from is null or l.at >= v_from::timestamptz)
        and (v_to is null or l.at < (v_to + 1)::timestamptz)
        and (v_q is null
             or l.actor ilike v_q
             or l.record_id ilike v_q
             or coalesce(l.new_row, l.old_row)::text ilike v_q
             or l.old_row::text ilike v_q)
      order by l.id desc
      limit v_limit + 1
    ) a;
  if n > v_limit then
    -- One more than asked for: there's more; leave the extra one out.
    select jsonb_agg(e order by (e->>'id')::bigint desc) into rows
      from (select e from jsonb_array_elements(rows) e
            order by (e->>'id')::bigint desc limit v_limit) x;
  end if;
  return jsonb_build_object('entries', rows, 'more', n > v_limit);
end $$;
revoke all on function public.audit_search(text, jsonb) from public;
grant execute on function public.audit_search(text, jsonb) to anon, authenticated;
