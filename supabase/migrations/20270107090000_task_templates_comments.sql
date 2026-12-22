-- Task templates, and reactions and replies in a task's conversation.
--
-- * private.task_templates: a task kept to start new ones from: its title,
--   details, checklist, urgency, who it's for and who helps, when it's due
--   (so many days on, at a time) and whether it repeats. Everyone keeps
--   their own (100 at most). Admins and department heads (report_access
--   'head') can also share one with a department (a head: their own; an
--   admin: any) or the whole office. Everyone sees their own, their
--   department's and the office's; admins also see every shared one.
--   The owner changes or deletes a template; an admin any of them.
-- * Reactions: 👍 ✅ 👀 🎉 ❤️ 🙏 on a comment, one of each per person,
--   pressed again to take it back (private.report_comment_reactions).
-- * Replies: a comment can answer a comment (report_comments.parent_id),
--   one level only: a reply to a reply is refused. The reply's author is
--   noted to the comment's author ('comment'), and anyone @named who can
--   see the task ('mention').
-- * Both check the caller may see the task (private.can_see_task), as
--   adding a comment does. The conversation (public.report_comments) now
--   says what each comment answers and its reactions.
-- Safe to run again.

-- ---- 1. Templates --------------------------------------------------------

create table if not exists private.task_templates (
  id bigint generated always as identity primary key,
  owner_id bigint references private.app_users (id) on delete cascade,
  name text not null check (length(trim(name)) between 1 and 80),
  scope text not null default 'mine'
    check (scope in ('mine', 'department', 'office')),
  department_id bigint references public.departments (id) on delete set null,
  body jsonb not null default '{}'::jsonb
    check (jsonb_typeof(body) = 'object' and length(body::text) <= 40000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists task_templates_owner_idx
  on private.task_templates (owner_id);
create index if not exists task_templates_department_idx
  on private.task_templates (department_id) where department_id is not null;
alter table private.task_templates enable row level security;
revoke all on private.task_templates from public, anon, authenticated;

-- Whether [p_user] is an active admin.
create or replace function private.template_is_admin(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select role = 'admin' and active
                     from private.app_users where id = p_user), false);
$$;

-- Whether [p_user] heads a department (and so may share with it).
create or replace function private.template_is_head(p_user bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select active and report_access = 'head'
                          and department_id is not null
                     from private.app_users where id = p_user), false);
$$;

-- Ids from a JSON array: whole numbers of active accounts, at most [p_max],
-- in the order given, each once.
create or replace function private.template_people(p jsonb, p_max int)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_out jsonb := '[]'::jsonb;
  e jsonb;
  v bigint;
begin
  if jsonb_typeof(p) is distinct from 'array' then
    return v_out;
  end if;
  for e in select x from jsonb_array_elements(p) with ordinality y(x, n) where n <= 200
  loop
    exit when jsonb_array_length(v_out) >= p_max;
    continue when jsonb_typeof(e) <> 'number' or (e #>> '{}') !~ '^[0-9]{1,15}$';
    v := (e #>> '{}')::bigint;
    continue when v_out @> jsonb_build_array(v);
    continue when not exists (select 1 from private.app_users where id = v and active);
    v_out := v_out || jsonb_build_array(v);
  end loop;
  return v_out;
end $$;

-- A template's contents, cleaned: only what the form uses, within the
-- form's own limits.
create or replace function private.clean_template_body(p jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  b jsonb := case when jsonb_typeof(p) = 'object' then p else '{}'::jsonb end;
  v_days int;
  v_minute int;
begin
  if jsonb_typeof(b->'due_days') = 'number' and (b->>'due_days') ~ '^[0-9]{1,4}$' then
    v_days := (b->>'due_days')::int;
    if v_days > 365 then v_days := null; end if;
  end if;
  if jsonb_typeof(b->'due_minute') = 'number' and (b->>'due_minute') ~ '^[0-9]{1,4}$' then
    v_minute := (b->>'due_minute')::int;
    if v_minute > 1439 then v_minute := null; end if;
  end if;
  return jsonb_build_object(
    'title', left(trim(coalesce(b->>'title', '')), 300),
    'details', left(trim(coalesce(b->>'details', '')), 4000),
    'checklist', (
      select coalesce(jsonb_agg(to_jsonb(t) order by n), '[]'::jsonb)
        from (
          select left(trim(case when jsonb_typeof(e) = 'object' then e->>'text'
                                when jsonb_typeof(e) = 'string' then e #>> '{}' end), 300) t,
                 n
            from jsonb_array_elements(
                   case when jsonb_typeof(b->'checklist') = 'array'
                        then b->'checklist' else '[]'::jsonb end)
                 with ordinality y(e, n)
        ) s
       where length(coalesce(t, '')) > 0 and n <= 50),
    'urgency', case when b->>'urgency' in ('low', 'normal', 'high', 'urgent')
                    then b->>'urgency' else 'normal' end,
    'people', private.template_people(b->'people', 20),
    'helpers', private.template_people(b->'helpers', 10),
    'due_days', v_days,
    'due_minute', case when v_days is null then null else v_minute end,
    'repeat', case when b->>'repeat' in ('weekly', 'monthly')
                   then b->>'repeat' end);
end $$;

create or replace function private.task_template_json(
  t private.task_templates, p_me bigint, p_admin boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', t.id,
    'name', t.name,
    'scope', t.scope,
    'department_id', t.department_id,
    'department_name', (select name from public.departments where id = t.department_id),
    'owner_id', t.owner_id,
    'owner_name', coalesce((select full_name from private.app_users where id = t.owner_id), ''),
    'mine', t.owner_id is not distinct from p_me,
    'can_edit', t.owner_id is not distinct from p_me or p_admin,
    'body', t.body,
    'updated_at', t.updated_at);
$$;

-- Every template the caller may use, by name, and what they may share.
create or replace function public.task_templates(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_admin boolean;
  v_head boolean;
  v_dept bigint;
begin
  perform private.require_page(p_token, 'dailyReports');
  v_admin := private.template_is_admin(me);
  v_head := private.template_is_head(me);
  select department_id into v_dept from private.app_users where id = me;
  return jsonb_build_object(
    'me', jsonb_build_object(
      'admin', v_admin,
      'head', v_head,
      'department_id', v_dept,
      'can_share', v_admin or v_head),
    'templates', coalesce((
      select jsonb_agg(private.task_template_json(t, me, v_admin)
                       order by lower(t.name), t.id)
        from private.task_templates t
       where t.owner_id = me
          or t.scope = 'office'
          or (t.scope = 'department' and v_dept is not null
              and t.department_id = v_dept)
          or (v_admin and t.scope <> 'mine')), '[]'::jsonb));
end $$;

-- Adds (no id) or changes a template. Sharing it needs an admin or a
-- department head; a head shares with their own department only. Someone
-- who shared one and is no longer a head may still change it (it stays
-- shared as it was) or make it their own again. An admin may change
-- anyone's shared templates, never someone's own.
create or replace function public.task_template_save(p_token text, p_template jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_admin boolean;
  v_may_share boolean;
  v_id bigint;
  v_name text := trim(coalesce(p_template->>'name', ''));
  v_scope text := coalesce(nullif(p_template->>'scope', ''), 'mine');
  v_dept bigint;
  v_owner bigint;
  old private.task_templates;
  saved private.task_templates;
begin
  perform private.require_page(p_token, 'dailyReports');
  v_admin := private.template_is_admin(me);
  v_may_share := v_admin or private.template_is_head(me);
  if jsonb_typeof(p_template) is distinct from 'object' then
    raise exception 'bad_template' using errcode = '22023';
  end if;
  if coalesce(p_template->>'id', '') <> '' then
    if (p_template->>'id') !~ '^[0-9]{1,15}$' then
      raise exception 'unknown_template' using errcode = '22023';
    end if;
    v_id := (p_template->>'id')::bigint;
  end if;
  if length(v_name) = 0 then
    raise exception 'template_name_required' using errcode = '22023';
  end if;
  if length(v_name) > 80 then
    raise exception 'template_name_too_long' using errcode = '22023';
  end if;
  if v_scope not in ('mine', 'department', 'office') then
    raise exception 'bad_scope' using errcode = '22023';
  end if;

  -- One save at a time per person, so the count below holds.
  perform 1 from private.app_users where id = me for update;

  if v_id is not null then
    select * into old from private.task_templates where id = v_id for update;
    if old.id is null then
      raise exception 'unknown_template' using errcode = '22023';
    end if;
    if old.owner_id is distinct from me
       and not (v_admin and old.scope <> 'mine') then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    v_owner := old.owner_id;
  else
    v_owner := me;
    if (select count(*) from private.task_templates where owner_id = me) >= 100 then
      raise exception 'too_many_templates' using errcode = '22023';
    end if;
  end if;

  if v_scope <> 'mine' and not v_may_share
     and (old.id is null or old.scope is distinct from v_scope) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_scope = 'department' then
    if not v_may_share then
      v_dept := old.department_id;
    elsif v_admin and coalesce(p_template->>'department_id', '') ~ '^[0-9]{1,15}$' then
      v_dept := (p_template->>'department_id')::bigint;
      if not exists (select 1 from public.departments where id = v_dept) then
        raise exception 'unknown_department' using errcode = '22023';
      end if;
    else
      select department_id into v_dept from private.app_users where id = me;
    end if;
    if v_dept is null then
      raise exception 'bad_scope' using errcode = '22023';
    end if;
  end if;

  if exists (select 1 from private.task_templates
              where owner_id is not distinct from v_owner
                and lower(name) = lower(v_name)
                and id is distinct from v_id) then
    raise exception 'template_name_taken' using errcode = '23505';
  end if;

  if v_id is null then
    insert into private.task_templates (owner_id, name, scope, department_id, body)
      values (me, v_name, v_scope, v_dept,
              private.clean_template_body(p_template->'body'))
      returning * into saved;
  else
    update private.task_templates
       set name = v_name, scope = v_scope, department_id = v_dept,
           -- Left out: the contents stay (renaming, sharing).
           body = case when p_template ? 'body'
                       then private.clean_template_body(p_template->'body')
                       else body end,
           updated_at = now()
     where id = v_id
     returning * into saved;
  end if;
  return private.task_template_json(saved, me, v_admin);
end $$;

-- Deletes a template: its owner, or an admin.
create or replace function public.task_template_delete(p_token text, p_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  t private.task_templates;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into t from private.task_templates where id = p_id for update;
  if t.id is null then
    raise exception 'unknown_template' using errcode = '22023';
  end if;
  if t.owner_id is distinct from me
     and not (private.template_is_admin(me) and t.scope <> 'mine') then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from private.task_templates where id = p_id;
end $$;

-- ---- 2. Replies and reactions --------------------------------------------

alter table public.report_comments
  add column if not exists parent_id bigint
    references public.report_comments (id) on delete cascade;
create index if not exists report_comments_parent_idx
  on public.report_comments (parent_id) where parent_id is not null;

create table if not exists private.report_comment_reactions (
  comment_id bigint not null references public.report_comments (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  emoji text not null check (emoji in ('👍', '✅', '👀', '🎉', '❤️', '🙏')),
  created_at timestamptz not null default now(),
  primary key (comment_id, user_id, emoji)
);
create index if not exists report_comment_reactions_user_idx
  on private.report_comment_reactions (user_id);
alter table private.report_comment_reactions enable row level security;
revoke all on private.report_comment_reactions from public, anon, authenticated;

-- A comment's reactions: [{emoji, user_ids, names}], in the set's order,
-- each list in the order people reacted.
create or replace function private.comment_reactions_json(p_comment bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'emoji', x.emoji, 'user_ids', x.ids, 'names', x.names)
      order by array_position(array['👍', '✅', '👀', '🎉', '❤️', '🙏'], x.emoji)), '[]'::jsonb)
    from (
      select r.emoji,
             jsonb_agg(r.user_id order by r.created_at, r.user_id) ids,
             jsonb_agg(coalesce(u.full_name, '') order by r.created_at, r.user_id) names
        from private.report_comment_reactions r
        left join private.app_users u on u.id = r.user_id
       where r.comment_id = p_comment
       group by r.emoji
    ) x;
$$;

-- A comment others have answered can't be deleted: their replies would
-- go with it.
do $$
begin
  if position('has_replies' in
       pg_get_functiondef('public.report_comment_delete(text,bigint)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_comment_delete(text,bigint)', array[
      array[$o$  delete from public.report_comments c$o$,
            $n$  if exists (select 1 from public.report_comments x where x.parent_id = p_comment) then
    raise exception 'has_replies' using errcode = '22023';
  end if;
  delete from public.report_comments c$n$]
    ]);
  end if;
end $$;

-- The conversation also says what each comment answers, and its
-- reactions (a small edit: every check in it stays as it is).
do $$
begin
  if position('comment_reactions_json' in
       pg_get_functiondef('public.report_comments(text,bigint)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_comments(text,bigint)', array[
      array[$o$'user_id', c.user_id,$o$,
            $n$'user_id', c.user_id, 'parent_id', c.parent_id, 'reactions', private.comment_reactions_json(c.id),$n$]
    ]);
  end if;
end $$;

-- Answers comment [p_comment]; the task's whole timeline comes back.
create or replace function public.report_comment_reply(
  p_token text, p_comment bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  parent public.report_comments;
  r public.activity_reports;
  v_body text := left(trim(coalesce(p_body, '')), 1000);
  m record;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into parent from public.report_comments where id = p_comment;
  if parent.id is null then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  select * into r from public.activity_reports where id = parent.report_id;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if parent.parent_id is not null then
    raise exception 'reply_to_reply' using errcode = '22023';
  end if;
  if parent.kind <> 'comment' then
    raise exception 'not_a_comment' using errcode = '22023';
  end if;
  if length(v_body) = 0 then
    raise exception 'description_required' using errcode = '22023';
  end if;
  insert into public.report_comments (report_id, user_id, body, parent_id)
    values (r.id, me, v_body, parent.id);
  -- Whoever wrote the comment hears about the answer (if they still see
  -- the task); not the replier.
  if parent.user_id is not null and private.can_see_task(parent.user_id, r) then
    perform private.notify(parent.user_id, 'comment', r.id, me, v_body);
  end if;
  -- "@username": anyone else named who can see the task.
  for m in
    select distinct au.id
      from regexp_matches(v_body, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where au.id is distinct from parent.user_id
  loop
    if private.can_see_task(m.id, r) then
      perform private.notify(m.id, 'mention', r.id, me, v_body);
    end if;
  end loop;
  return public.report_comments(p_token, r.id);
end $$;

-- Adds the caller's [p_emoji] to comment [p_comment], or takes it back
-- if it's there; the task's whole timeline comes back.
create or replace function public.report_comment_react(
  p_token text, p_comment bigint, p_emoji text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c public.report_comments;
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  if coalesce(p_emoji, '') not in ('👍', '✅', '👀', '🎉', '❤️', '🙏') then
    raise exception 'bad_emoji' using errcode = '22023';
  end if;
  select * into c from public.report_comments where id = p_comment;
  if c.id is null then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  select * into r from public.activity_reports where id = c.report_id;
  if r.id is null then
    raise exception 'unknown_report' using errcode = '22023';
  end if;
  if not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if c.kind <> 'comment' then
    raise exception 'not_a_comment' using errcode = '22023';
  end if;
  -- One toggle at a time on a comment, so two at once can't both add.
  perform 1 from public.report_comments where id = c.id for update;
  delete from private.report_comment_reactions
   where comment_id = c.id and user_id = me and emoji = p_emoji;
  if not found then
    insert into private.report_comment_reactions (comment_id, user_id, emoji)
      values (c.id, me, p_emoji)
      on conflict do nothing;
  end if;
  return public.report_comments(p_token, r.id);
end $$;

-- ---- 3. Who may call what ------------------------------------------------

revoke all on function private.template_is_admin(bigint) from public, anon, authenticated;
revoke all on function private.template_is_head(bigint) from public, anon, authenticated;
revoke all on function private.template_people(jsonb, int) from public, anon, authenticated;
revoke all on function private.clean_template_body(jsonb) from public, anon, authenticated;
revoke all on function private.task_template_json(private.task_templates, bigint, boolean)
  from public, anon, authenticated;
revoke all on function private.comment_reactions_json(bigint) from public, anon, authenticated;
revoke all on function public.task_templates(text) from public;
revoke all on function public.task_template_save(text, jsonb) from public;
revoke all on function public.task_template_delete(text, bigint) from public;
revoke all on function public.report_comment_reply(text, bigint, text) from public;
revoke all on function public.report_comment_react(text, bigint, text) from public;
grant execute on function public.task_templates(text) to anon, authenticated;
grant execute on function public.task_template_save(text, jsonb) to anon, authenticated;
grant execute on function public.task_template_delete(text, bigint) to anon, authenticated;
grant execute on function public.report_comment_reply(text, bigint, text) to anon, authenticated;
grant execute on function public.report_comment_react(text, bigint, text) to anon, authenticated;

-- The activity log notes templates added, changed and deleted.
drop trigger if exists audit_row on private.task_templates;
create trigger audit_row after insert or update or delete on private.task_templates
  for each row execute function private.audit_row();
