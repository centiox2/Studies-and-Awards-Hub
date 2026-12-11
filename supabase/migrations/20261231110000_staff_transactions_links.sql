-- Staff the admin allows can see Revenue › All transactions (read only),
-- and transactions can be linked to tasks, both ways.
--
-- * private.app_users.sees_transactions: the admin's switch (Settings ›
--   Users), off for everyone to start with. Those people download the
--   transactions with everything else (not the revenue change log, which
--   stays with the admin and the director).
-- * public.revenue_task_links: which transaction goes with which task.
--   Anyone who sees transactions can link one to a task they can see; a
--   task says which transactions are linked (payment_ids), and only those
--   who see transactions can tell what they are.

alter table private.app_users
  add column if not exists sees_transactions boolean not null default false;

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
    'sees_transactions', u.sees_transactions
  )
  from private.app_users u where u.id = p_id;
$$;

-- Whether the person signed in with [p_token] sees transactions: the admin
-- and the director (when Revenue is among their pages), or anyone the
-- admin switched on.
create or replace function private.token_sees_money(p_token text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  r text;
  pg text[];
  flag boolean;
begin
  begin
    r := private.token_role(p_token);
  exception when others then
    return false;
  end;
  pg := private.token_pages(p_token);
  select u.sees_transactions into flag
    from private.admin_tokens t
    join private.app_users u on u.id = t.user_id and u.active
   where t.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
  return (r in ('admin', 'director') and private.may_sync(pg, 'revenue_entries'))
      or coalesce(flag, false);
end $$;
revoke all on function private.token_sees_money(text) from public;

-- The download: transactions for whoever sees them; the change log only
-- for the admin and the director.
select private.patch_function('public.sync_read(text)', array[
  array[$o$  money boolean := r in ('admin', 'director') and private.may_sync(pg, 'revenue_entries');
$o$,
        $n$  money boolean := private.token_sees_money(p_token);
  history boolean := r in ('admin', 'director') and private.may_sync(pg, 'revenue_entries');
$n$],
  array[$o$'revenue_changes', case when money then$o$,
        $n$'revenue_changes', case when history then$n$]
]);

-- Switching someone on or off changes what they download: their next
-- check downloads again.
select private.patch_function('public.sync_read_if_changed(text,text)', array[
  array[$o$coalesce(array_to_string(pg, ','), '*'));$o$,
        $n$coalesce(array_to_string(pg, ','), '*') || '|' ||
        private.token_sees_money(p_token)::text);$n$]
]);

create or replace function public.admin_set_user_transactions(
  p_token text, p_user_id bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  update private.app_users
     set sees_transactions = coalesce(p_on, false), updated_at = now()
   where id = p_user_id;
  if not found then
    raise exception 'unknown_user' using errcode = '22023';
  end if;
  return private.user_json(p_user_id);
end $$;
revoke all on function public.admin_set_user_transactions(text, bigint, boolean) from public;
grant execute on function public.admin_set_user_transactions(text, bigint, boolean)
  to anon, authenticated;

-- ---------------------------------------------------------------- Links ---

create table if not exists public.revenue_task_links (
  revenue_id bigint not null references public.revenue_entries (id) on delete cascade,
  report_id bigint not null references public.activity_reports (id) on delete cascade,
  linked_by bigint references private.app_users (id) on delete set null,
  linked_at timestamptz not null default now(),
  primary key (revenue_id, report_id)
);
create index if not exists revenue_task_links_report_idx
  on public.revenue_task_links (report_id);
alter table public.revenue_task_links enable row level security;
revoke all on public.revenue_task_links from anon, authenticated;

-- A task says which transactions are linked to it (ids only).
create or replace function private.report_json(r public.activity_reports)
returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(r) || jsonb_build_object(
    'user_name', (select full_name from private.app_users where id = r.user_id),
    'department_name', (select name from public.departments where id = r.department_id),
    'assigned_by_name', (select full_name from private.app_users where id = r.assigned_by),
    'reviewed_by_name', (select full_name from private.app_users where id = r.reviewed_by),
    'reviewer_name', (select full_name from private.app_users where id = r.reviewer_id),
    'reviewers', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name) order by k.o)
        from unnest(array[r.reviewer_id] || coalesce(r.more_reviewers, '{}'))
             with ordinality k(id, o)
        join private.app_users u on u.id = k.id
       where k.id is not null), '[]'::jsonb),
    'comment_count', (select count(*) from public.report_comments c
                      where c.report_id = r.id and c.kind = 'comment'),
    'file_count', (select count(*) from public.report_files f
                   where f.report_id = r.id),
    'last_review_note', (select c.body from public.report_comments c
                         where c.report_id = r.id and c.kind in ('approved', 'returned')
                         order by c.id desc limit 1),
    'collaborators', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name)
                       order by lower(u.full_name))
        from public.activity_collaborators k
        join private.app_users u on u.id = k.user_id
       where k.report_id = r.id), '[]'::jsonb),
    'payment_ids', coalesce((
      select jsonb_agg(l.revenue_id order by l.revenue_id)
        from public.revenue_task_links l
       where l.report_id = r.id), '[]'::jsonb));
$$;

-- Links or unlinks transaction [p_revenue] and task [p_report]. Returns
-- the task.
create or replace function public.report_payment_link(
  p_token text, p_report bigint, p_revenue bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  if not private.token_sees_money(p_token) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select * into r from public.activity_reports where id = p_report;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if not exists (select 1 from public.revenue_entries where id = p_revenue) then
    raise exception 'unknown_payment' using errcode = '22023';
  end if;
  if coalesce(p_on, true) then
    insert into public.revenue_task_links (revenue_id, report_id, linked_by)
      values (p_revenue, p_report, me)
      on conflict do nothing;
  else
    delete from public.revenue_task_links
     where revenue_id = p_revenue and report_id = p_report;
  end if;
  return private.report_json(r);
end $$;
revoke all on function public.report_payment_link(text, bigint, bigint, boolean) from public;
grant execute on function public.report_payment_link(text, bigint, bigint, boolean)
  to anon, authenticated;

-- For All transactions: each link to a task the person can see, with the
-- task's title, so a transaction shows the tasks it goes with.
create or replace function public.revenue_task_links(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  if not private.token_sees_money(p_token) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'revenue_id', l.revenue_id,
             'report_id', a.id,
             'description', a.description,
             'user_name', (select full_name from private.app_users where id = a.user_id),
             'status', a.status,
             'review', a.review)
           order by l.revenue_id, a.id)
      from public.revenue_task_links l
      join public.activity_reports a on a.id = l.report_id
     where private.can_see_task(me, a)), '[]'::jsonb);
end $$;
revoke all on function public.revenue_task_links(text) from public;
grant execute on function public.revenue_task_links(text) to anon, authenticated;
