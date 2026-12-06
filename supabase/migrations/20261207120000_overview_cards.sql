-- Overview cards an admin gives to people: "My day" (their tasks, students
-- and to-dos together) and "Department" (their department at a glance).
-- Also: the page list kept "Student tracker" out by mistake, so limiting
-- someone's pages always took it away.

alter table private.app_users
  add column if not exists cards text[] not null default '{}';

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
    'cards', to_jsonb(u.cards)
  )
  from private.app_users u where u.id = p_id;
$$;

create or replace function public.admin_set_user_pages(
  p_token text, p_user_id bigint, p_pages text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v text[];
begin
  perform private.check_token(p_token);
  if not exists (select 1 from private.app_users where id = p_user_id) then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  if p_pages is not null then
    select coalesce(array_agg(distinct p order by p), '{}') into v
      from unnest(p_pages) p
      where p in ('home', 'dailyReports', 'week', 'revenue', 'applications',
                  'students', 'history', 'staff', 'reports', 'settings',
                  'todo', 'news');
  end if;
  update private.app_users
    set pages = v, updated_at = now()
    where id = p_user_id;
  return private.user_json(p_user_id);
end $$;

-- Admin: which of these cards account [p_user_id] gets on Overview.
create or replace function public.admin_set_user_cards(
  p_token text, p_user_id bigint, p_cards text[])
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v text[];
begin
  perform private.check_token(p_token);
  if not exists (select 1 from private.app_users where id = p_user_id) then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  select coalesce(array_agg(distinct c order by c), '{}') into v
    from unnest(coalesce(p_cards, '{}')) c
    where c in ('myDay', 'department');
  update private.app_users
    set cards = v, updated_at = now()
    where id = p_user_id;
  return private.user_json(p_user_id);
end $$;

revoke all on function public.admin_set_user_cards(text, bigint, text[]) from public;
grant execute on function public.admin_set_user_cards(text, bigint, text[])
  to anon, authenticated;
