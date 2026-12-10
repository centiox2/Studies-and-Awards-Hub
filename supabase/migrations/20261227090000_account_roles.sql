-- Roles the admin makes and names (Settings › Users › Roles): each is an
-- access level (admin, admin team, director or team: what the server
-- enforces), plus report access, the pages it opens and its Overview
-- cards. Giving someone a role sets all of those at once; changing a role
-- changes everyone who has it; deleting one leaves its people as they are.
-- Three to start with: Operations manager, Department head, Data entry.

create table if not exists private.account_roles (
  id bigint generated always as identity primary key,
  name text not null check (length(name) between 1 and 40),
  base_role text not null
    check (base_role in ('admin', 'admin_team', 'director', 'team')),
  report_access text not null default 'employee'
    check (report_access in ('employee', 'head', 'manager')),
  pages text[],
  cards text[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists account_roles_name_key
  on private.account_roles (lower(name));
alter table private.account_roles enable row level security;
revoke all on private.account_roles from anon, authenticated;

alter table private.app_users
  add column if not exists role_id bigint
    references private.account_roles (id) on delete set null;

insert into private.account_roles (name, base_role, report_access, pages, cards)
values
  ('Operations manager', 'team', 'manager', null, '{department}'),
  ('Department head', 'team', 'head', null, '{department}'),
  ('Data entry', 'admin_team', 'employee',
   '{home,dailyReports,todo,week,applications,students}', '{}')
on conflict do nothing;

-- The page names an account can be limited to (as admin_set_user_pages).
create or replace function private.clean_pages(p text[])
returns text[] language sql immutable set search_path = '' as $$
  select case when p is null then null else (
    select coalesce(array_agg(distinct x order by x), '{}')
      from unnest(p) x
      where x in ('home', 'dailyReports', 'week', 'revenue', 'applications',
                  'students', 'history', 'staff', 'reports', 'settings',
                  'todo', 'news')) end;
$$;

create or replace function private.clean_cards(p text[])
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct x order by x), '{}')
    from unnest(coalesce(p, '{}')) x
    where x in ('myDay', 'department');
$$;

create or replace function private.role_json(p_id bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', r.id,
    'name', r.name,
    'base_role', r.base_role,
    'report_access', r.report_access,
    'pages', to_jsonb(r.pages),
    'cards', to_jsonb(r.cards),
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
    'role_id', u.role_id
  )
  from private.app_users u where u.id = p_id;
$$;

-- Gives the people listed [p_users] role [p_role]'s settings. The admin
-- can't take away their own admin access, there's always an active admin,
-- and anyone whose access level changes is signed out so it applies.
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
        pages = r.pages, cards = r.cards, role_id = r.id, updated_at = now()
    where id = any(p_users);
  if not exists (select 1 from private.app_users where role = 'admin' and active) then
    raise exception 'last_admin' using errcode = '42501';
  end if;
  delete from private.admin_tokens where user_id = any(changed);
end $$;
revoke all on function private.apply_role(text, bigint, bigint[]) from public, anon, authenticated;

-- Admin: every role, with how many people have it.
create or replace function public.admin_list_roles(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  return coalesce((
    select jsonb_agg(private.role_json(id) order by lower(name))
      from private.account_roles), '[]'::jsonb);
end $$;

-- Admin: adds a role (no id) or changes one, and everyone who has it.
create or replace function public.admin_save_role(p_token text, p_role jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  rid bigint := nullif(p_role->>'id', '')::bigint;
  v_name text := trim(coalesce(p_role->>'name', ''));
  v_base text := coalesce(p_role->>'base_role', 'team');
  v_access text := coalesce(nullif(p_role->>'report_access', ''), 'employee');
  v_pages text[];
  v_cards text[];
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
  if exists (select 1 from private.account_roles
             where lower(name) = lower(v_name) and id is distinct from rid) then
    raise exception 'role_name_taken' using errcode = '23505';
  end if;
  if rid is null then
    insert into private.account_roles (name, base_role, report_access, pages, cards)
      values (v_name, v_base, v_access, v_pages, v_cards)
      returning id into rid;
    return private.role_json(rid);
  end if;
  update private.account_roles
    set name = v_name, base_role = v_base, report_access = v_access,
        pages = v_pages, cards = v_cards, updated_at = now()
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

-- Admin: deletes a role. Its people keep the settings it gave them.
create or replace function public.admin_delete_role(p_token text, p_role_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  delete from private.account_roles where id = p_role_id;
end $$;

-- Admin: gives account [p_user_id] role [p_role_id] (its settings with
-- it), or takes it away (null: their settings stay, as one-offs).
create or replace function public.admin_set_user_role(
  p_token text, p_user_id bigint, p_role_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  if not exists (select 1 from private.app_users where id = p_user_id) then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  if p_role_id is null then
    update private.app_users set role_id = null, updated_at = now()
      where id = p_user_id;
  else
    perform private.apply_role(p_token, p_role_id, array[p_user_id]);
  end if;
  return private.user_json(p_user_id);
end $$;

revoke all on function public.admin_list_roles(text) from public;
revoke all on function public.admin_save_role(text, jsonb) from public;
revoke all on function public.admin_delete_role(text, bigint) from public;
revoke all on function public.admin_set_user_role(text, bigint, bigint) from public;
grant execute on function public.admin_list_roles(text) to anon, authenticated;
grant execute on function public.admin_save_role(text, jsonb) to anon, authenticated;
grant execute on function public.admin_delete_role(text, bigint) to anon, authenticated;
grant execute on function public.admin_set_user_role(text, bigint, bigint)
  to anon, authenticated;
