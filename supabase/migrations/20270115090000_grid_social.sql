-- Tables (docs/tables.md): comments on a record, following a record, and
-- which records others changed since a person last looked.
--
-- * private.grid_comments: one line per comment. They belong to the record:
--   a deleted record keeps them and has them again when it's put back. Kept
--   here only; nothing is sent to Airtable. Whoever may see the table may
--   comment; one's own can be changed or deleted, others' deleted by whoever
--   manages the table. The writer's name stays when their account goes.
-- * private.grid_seen: up to which line of the history a person has seen a
--   table (upto), and up to where they had it open (opened, for the dot on
--   its tab); private.grid_seen_recs: records looked at since. Nothing is
--   kept per cell. What a person changed themselves, and a change only to
--   columns they can't see, is never pointed out. The history only has real
--   changes, so a copy that changed nothing shows nothing.
-- * private.grid_follows: who follows which record. What changes is noted in
--   private.grid_follow_due as the history is written, and told a few minutes
--   after the last change (private.grid_follow_run, every minute): one
--   notification a record, or one for all of them when more than 3 of a
--   table's changed together.
-- * Two kinds of notification: 'grid_comment' and 'grid_follow', which say
--   the record they're about (report_notifications.grid_table, grid_rec).
-- Safe to run again.

create table if not exists private.grid_comments (
  id bigint generated always as identity primary key,
  table_id bigint not null,
  rec text not null,
  user_id bigint references private.app_users (id) on delete set null,
  who text not null default '',
  body text not null check (length(body) <= 2000 and length(trim(body)) > 0),
  -- What the app called it, so one sent twice (a lost connection) is there once.
  key text check (length(key) <= 60),
  created_at timestamptz not null default now(),
  edited_at timestamptz,
  foreign key (table_id, rec) references private.grid_rows (table_id, rec) on delete cascade
);
create index if not exists grid_comments_rec_idx on private.grid_comments (table_id, rec, id);
create unique index if not exists grid_comments_key_idx
  on private.grid_comments (user_id, key) where key is not null;

create table if not exists private.grid_seen (
  user_id bigint not null references private.app_users (id) on delete cascade,
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  opened bigint not null,
  upto bigint not null,
  primary key (user_id, table_id)
);
create index if not exists grid_seen_table_idx on private.grid_seen (table_id);

create table if not exists private.grid_seen_recs (
  user_id bigint not null references private.app_users (id) on delete cascade,
  table_id bigint not null,
  rec text not null,
  upto bigint not null,
  primary key (user_id, table_id, rec),
  foreign key (table_id, rec) references private.grid_rows (table_id, rec) on delete cascade
);
create index if not exists grid_seen_recs_rec_idx on private.grid_seen_recs (table_id, rec);

create table if not exists private.grid_follows (
  table_id bigint not null,
  rec text not null,
  user_id bigint not null references private.app_users (id) on delete cascade,
  -- False: they stopped, so a comment of theirs doesn't start it again.
  following boolean not null default true,
  -- The last line of the history they were told about.
  told bigint not null default 0,
  primary key (table_id, rec, user_id),
  foreign key (table_id, rec) references private.grid_rows (table_id, rec) on delete cascade
);
create index if not exists grid_follows_user_idx on private.grid_follows (user_id);

create table if not exists private.grid_follow_due (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  rec text not null,
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  primary key (table_id, rec)
);

create index if not exists grid_history_table_idx on private.grid_history (table_id, id);

alter table public.report_notifications
  add column if not exists grid_table bigint references private.grid_tables (id) on delete cascade,
  add column if not exists grid_rec text;
create index if not exists report_notifications_grid_idx
  on public.report_notifications (grid_table) where grid_table is not null;

do $$
declare t text;
begin
  foreach t in array array['grid_comments', 'grid_seen', 'grid_seen_recs',
                           'grid_follows', 'grid_follow_due'] loop
    execute format('alter table private.%I enable row level security', t);
    execute format('revoke all on private.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---- 1. The new kinds ------------------------------------------------------

-- Added to whatever kinds there are by now, wherever they're listed.
do $$
declare
  v_def text;
  v_kinds text[];
begin
  select pg_get_constraintdef(oid) into v_def from pg_constraint
   where conrelid = 'public.report_notifications'::regclass
     and conname = 'report_notifications_kind_check';
  if v_def is not null and position('grid_follow' in v_def) = 0 then
    v_kinds := array(select distinct m[1] from regexp_matches(v_def, '''([a-z_]+)''', 'g') m)
               || array['grid_comment', 'grid_follow'];
    alter table public.report_notifications drop constraint report_notifications_kind_check;
    execute format('alter table public.report_notifications
      add constraint report_notifications_kind_check check (kind = any (array[%s]))',
      (select string_agg(quote_literal(k), ', ') from unnest(v_kinds) k));
  end if;
  v_kinds := private.notify_kinds();
  if not 'grid_follow' = any (v_kinds) then
    execute format('create or replace function private.notify_kinds()
      returns text[] language sql immutable set search_path = '''' as %L',
      format('select array[%s]', (
        select string_agg(quote_literal(k), ', ' order by n)
          from unnest(v_kinds || array['grid_comment', 'grid_follow']) with ordinality x(k, n))));
  end if;
  -- They pop up on phones like the kinds beside them.
  v_def := pg_get_functiondef('private.push_wake()'::regprocedure);
  if position('''grid_follow''' in v_def) = 0 then
    execute replace(v_def, '''leave_decision'')',
                    '''leave_decision'', ''grid_comment'', ''grid_follow'')');
  end if;
  v_def := pg_get_functiondef('public.push_claim(text)'::regprocedure);
  if position('''grid_follow''' in v_def) = 0 then
    execute replace(v_def, '''leave_decision'')',
                    '''leave_decision'', ''grid_comment'', ''grid_follow'')');
  end if;
  -- And the list says which record they're about.
  v_def := pg_get_functiondef('public.report_notifications(text)'::regprocedure);
  if position('''grid_rec''' in v_def) = 0 then
    execute replace(v_def, '''student_id'', n.student_id,',
                    '''student_id'', n.student_id, ''grid_table'', n.grid_table, ''grid_rec'', n.grid_rec,');
  end if;
end $$;

-- ---- 2. Helpers ------------------------------------------------------------

-- What [p_user] may do with [p_table] as it's listed: an archived one is
-- nobody's to be told about.
create or replace function private.grid_told_level(p_user bigint, p_table bigint)
returns int language sql stable security definer set search_path = '' as $$
  select case when exists (select 1 from private.grid_tables
                            where id = p_table and archived_at is null)
              then private.grid_level(p_user, p_table) else 0 end;
$$;

-- The columns of [p_table] that [p_level] sees, by their ids as in cells.
create or replace function private.grid_columns_seen(p_table bigint, p_level int)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(f.id::text), '{}') from private.grid_fields f
   where f.table_id = p_table and f.deleted_at is null and (p_level = 3 or not f.sensitive);
$$;

-- What a record is called, for someone of [p_level].
create or replace function private.grid_rec_name(p_table bigint, p_rec text, p_level int)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((
    select nullif(left(trim(regexp_replace(case
        when f.type = 'choice' then (
          select c->>'name' from jsonb_array_elements(f.options->'choices') c
           where c->'id' = r.cells->(f.id::text) limit 1)
        when f.type in ('choices', 'people', 'links', 'files', 'checkbox') then null
        else r.cells->>(f.id::text) end, '\s+', ' ', 'g')), 60), '')
      from private.grid_rows r
      join lateral (select * from private.grid_fields x
                     where x.table_id = r.table_id and x.deleted_at is null
                       and (p_level = 3 or not x.sensitive)
                     order by x.position, x.id limit 1) f on true
     where r.table_id = p_table and r.rec = p_rec), 'A record without a name');
$$;

-- A record someone may comment on or follow. Refuses otherwise.
create or replace function private.grid_require_rec(p_table bigint, p_rec text)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from private.grid_rows
                  where table_id = p_table and rec = p_rec and deleted_at is null) then
    raise exception 'unknown_record' using errcode = '22023';
  end if;
end $$;

-- One notification about a record (null: the table), through private.notify
-- like all others.
create or replace function private.grid_notify(
  p_user bigint, p_kind text, p_table bigint, p_rec text, p_actor bigint, p_body text, p_dedupe text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.notify(p_user, p_kind, null, p_actor, p_body, p_dedupe);
  update public.report_notifications set grid_table = p_table, grid_rec = p_rec
   where dedupe = p_dedupe and user_id = p_user and grid_table is null;
end $$;

-- ---- 3. Following ----------------------------------------------------------

-- [p_user] follows the record from now on, unless they once stopped.
create or replace function private.grid_follow_auto(p_user bigint, p_table bigint, p_rec text)
returns void language sql security definer set search_path = '' as $$
  insert into private.grid_follows (table_id, rec, user_id, told)
    values (p_table, p_rec, p_user, coalesce((
      select max(id) from private.grid_history where table_id = p_table and rec = p_rec), 0))
    on conflict do nothing;
$$;

-- Follows a record, or stops. Returns whether it's followed now.
create or replace function public.grid_follow_set(
  p_token text, p_table bigint, p_rec text, p_on boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.grid_require(me, p_table, 1);
  if p_on is null then raise exception 'bad_value' using errcode = '22023'; end if;
  perform private.grid_require_rec(p_table, p_rec);
  insert into private.grid_follows as f (table_id, rec, user_id, following, told)
    values (p_table, p_rec, me, p_on, coalesce((
      select max(id) from private.grid_history where table_id = p_table and rec = p_rec), 0))
    on conflict (table_id, rec, user_id) do update
      set following = excluded.following,
          told = case when f.following then f.told else excluded.told end;
  return p_on;
end $$;

-- A change to a record someone else follows: told in a few minutes.
create or replace function private.grid_follow_note()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from private.grid_follows
              where table_id = new.table_id and rec = new.rec and following
                and user_id is distinct from new.user_id) then
    insert into private.grid_follow_due (table_id, rec) values (new.table_id, new.rec)
      on conflict (table_id, rec) do update set last_at = now();
  end if;
  return null;
end $$;

drop trigger if exists grid_follow_note on private.grid_history;
create trigger grid_follow_note after insert on private.grid_history
  for each row execute function private.grid_follow_note();

-- "Ada changed Status and Notes. Airtable changed Amount.": what others did
-- to a record after line [p_after] of the history, up to [p_upto], as
-- [p_user] may know it. Null: nothing. Never what the cells hold.
create or replace function private.grid_follow_text(
  p_user bigint, p_level int, p_table bigint, p_rec text, p_after bigint, p_upto bigint)
returns text language sql stable security definer set search_path = '' as $$
  with lines as (
    select h.id, h.action, h.user_id, h.who, h.before || h.after as cells
      from private.grid_history h
     where h.table_id = p_table and h.rec = p_rec and h.id > p_after and h.id <= p_upto
       and h.user_id is distinct from p_user
  ), did as (
    select l.user_id, l.who, l.id,
           case l.action when 'deleted' then 'deleted the record'
                when 'restored' then 'put the record back' else 'added the record' end as what
      from lines l where l.action <> 'changed'
    union all
    select x.user_id, x.who, x.id, 'changed ' || case
             when cardinality(x.names) = 1 then x.names[1]
             when cardinality(x.names) <= 4 then
               array_to_string(x.names[1:cardinality(x.names) - 1], ', ')
               || ' and ' || x.names[cardinality(x.names)]
             else array_to_string(x.names[1:3], ', ')
               || ' and ' || (cardinality(x.names) - 3) || ' more fields' end
      from (select l.user_id, l.who, min(l.id) as id,
                   (select array_agg(f.name order by f.position, f.id)
                      from private.grid_fields f
                     where f.table_id = p_table and f.deleted_at is null
                       and (p_level = 3 or not f.sensitive)
                       and exists (select 1 from lines m
                                    where m.action = 'changed' and m.who = l.who
                                      and m.user_id is not distinct from l.user_id
                                      and m.cells ? f.id::text)) as names
              from lines l where l.action = 'changed' group by l.user_id, l.who) x
     where x.names is not null
  )
  select string_agg(who || ' ' || what || '.', ' ' order by id) from did;
$$;

-- Every minute: tells the followers of records that haven't changed for 3
-- minutes (or kept changing for 15) what others did. More than 3 records of
-- a table at once, as a copy from Airtable can bring, are told as one.
create or replace function private.grid_follow_run()
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_due jsonb;
  g record;
  r record;
  v_text text;
  v_count int;
  v_told jsonb;
  v_last bigint;
  v_n int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('grid_follow')) then return 0; end if;
  with gone as (
    delete from private.grid_follow_due d
     using (select table_id, rec from private.grid_follow_due
             where last_at < now() - interval '3 minutes'
                or first_at < now() - interval '15 minutes'
             for update skip locked) x
     where d.table_id = x.table_id and d.rec = x.rec
    returning d.table_id, d.rec)
  select jsonb_agg(jsonb_build_object('t', table_id, 'r', rec, 'u', (
           select max(h.id) from private.grid_history h
            where h.table_id = gone.table_id and h.rec = gone.rec)))
    into v_due from gone;
  if v_due is null then return 0; end if;

  for g in
    select x.user_id, x.table_id, x.level, t.name
      from (select f.user_id, f.table_id,
                   private.grid_told_level(f.user_id, f.table_id) as level
              from (select distinct w.user_id, w.table_id
                      from jsonb_array_elements(v_due) d
                      join private.grid_follows w on w.table_id = (d->>'t')::bigint
                                                 and w.rec = d->>'r' and w.following) f) x
      join private.grid_tables t on t.id = x.table_id
     where x.level > 0
     order by x.user_id, x.table_id
  loop
    v_count := 0;
    v_told := '[]';
    v_last := 0;
    for r in
      select f.rec, f.told, (d->>'u')::bigint as upto
        from jsonb_array_elements(v_due) d
        join private.grid_follows f on f.table_id = g.table_id and f.rec = d->>'r'
                                   and f.user_id = g.user_id and f.following
       where (d->>'t')::bigint = g.table_id
       order by (d->>'u')::bigint
    loop
      v_text := private.grid_follow_text(g.user_id, g.level, g.table_id, r.rec, r.told, r.upto);
      continue when v_text is null;
      v_count := v_count + 1;
      v_last := greatest(v_last, r.upto);
      if v_count <= 3 then
        v_told := v_told || jsonb_build_object('rec', r.rec, 'upto', r.upto, 'text', v_text,
          'name', private.grid_rec_name(g.table_id, r.rec, g.level));
      end if;
    end loop;
    if v_count > 3 then
      perform private.grid_notify(g.user_id, 'grid_follow', g.table_id, null, null,
        v_count || ' records you follow in ' || g.name || ' changed: '
          || (v_told#>>'{0,name}') || ', ' || (v_told#>>'{1,name}')
          || ' and ' || (v_count - 2) || ' more',
        'grid_follow:' || g.user_id || ':' || g.table_id || '::' || v_last);
      v_n := v_n + 1;
    else
      for r in select e->>'rec' as rec, e->>'upto' as upto, e->>'text' as text, e->>'name' as name
                 from jsonb_array_elements(v_told) e loop
        perform private.grid_notify(g.user_id, 'grid_follow', g.table_id, r.rec, null,
          r.name || ' · ' || g.name || ': ' || r.text,
          'grid_follow:' || g.user_id || ':' || g.table_id || ':' || r.rec || ':' || r.upto);
        v_n := v_n + 1;
      end loop;
    end if;
  end loop;

  -- Also for those who may not see it now: given it again, they aren't told
  -- what happened in between.
  update private.grid_follows f set told = greatest(f.told, (d->>'u')::bigint)
    from jsonb_array_elements(v_due) d
   where f.table_id = (d->>'t')::bigint and f.rec = d->>'r' and d->>'u' is not null;
  -- One made while this ran is told next time.
  insert into private.grid_follow_due (table_id, rec)
    select (d->>'t')::bigint, d->>'r' from jsonb_array_elements(v_due) d
     where exists (select 1 from private.grid_history h
                    where h.table_id = (d->>'t')::bigint and h.rec = d->>'r'
                      and h.id > (d->>'u')::bigint)
    on conflict do nothing;
  return v_n;
end $$;

-- ---- 4. What others changed ------------------------------------------------

-- The records of [p_table] others changed after line [p_after] of its
-- history, in columns [p_user] sees, that they haven't looked at since; the
-- last 30 days, the newest first.
create or replace function private.grid_unseen(
  p_user bigint, p_level int, p_table bigint, p_after bigint, p_limit int)
returns text[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(y.rec order by y.id desc), '{}') from (
    select h.rec, max(h.id) as id
      from private.grid_history h
      join private.grid_rows r on r.table_id = h.table_id and r.rec = h.rec
                              and r.deleted_at is null
      left join private.grid_seen_recs s on s.user_id = p_user and s.table_id = h.table_id
                                        and s.rec = h.rec
      cross join (select private.grid_columns_seen(p_table, p_level) as ids) c
     where h.table_id = p_table and h.id > greatest(p_after, coalesce(s.upto, 0))
       and h.at > now() - interval '30 days'
       and h.user_id is distinct from p_user
       and (h.action <> 'changed' or h.before ?| c.ids or h.after ?| c.ids)
     group by h.rec order by max(h.id) desc limit p_limit) y;
$$;

-- What the app marks in a table: {changed: [rec], comments: {rec: how many},
-- follows: [rec], upto}. The first time nothing is new. [p_open]: it's on
-- the person's screen, so its tab needs no dot.
create or replace function public.grid_marks(
  p_token text, p_table bigint, p_open boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
  v_max bigint;
  s private.grid_seen;
begin
  -- Waits for a change being saved, as grid_read does.
  perform 1 from private.grid_versions where table_id = p_table for share;
  select coalesce(max(id), 0) into v_max from private.grid_history where table_id = p_table;
  insert into private.grid_seen (user_id, table_id, opened, upto)
    values (me, p_table, v_max, v_max) on conflict do nothing;
  if p_open then
    update private.grid_seen set opened = v_max
     where user_id = me and table_id = p_table and opened < v_max;
  end if;
  select * into s from private.grid_seen where user_id = me and table_id = p_table;
  return jsonb_build_object('upto', v_max,
    'changed', to_jsonb(private.grid_unseen(me, v_level, p_table, s.upto, 500)),
    'comments', coalesce((
      select jsonb_object_agg(x.rec, x.n)
        from (select rec, count(*) as n from private.grid_comments
               where table_id = p_table group by rec) x), '{}'::jsonb),
    'follows', coalesce((
      select jsonb_agg(f.rec) from private.grid_follows f
       where f.table_id = p_table and f.user_id = me and f.following), '[]'::jsonb));
end $$;

-- The person looked at a record (null: "Mark all as seen"). [p_upto]: the
-- history their app knew of, so a change they haven't got yet still shows.
create or replace function public.grid_seen_set(
  p_token text, p_table bigint, p_rec text default null, p_upto bigint default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
  v_max bigint;
  v_upto bigint;
  v_all boolean := p_rec is null;
begin
  perform 1 from private.grid_versions where table_id = p_table for share;
  select coalesce(max(id), 0) into v_max from private.grid_history where table_id = p_table;
  v_upto := least(coalesce(p_upto, v_max), v_max);
  insert into private.grid_seen (user_id, table_id, opened, upto)
    values (me, p_table, v_max, v_max) on conflict do nothing;
  if not v_all then
    perform private.grid_require_rec(p_table, p_rec);
    insert into private.grid_seen_recs as s (user_id, table_id, rec, upto)
      values (me, p_table, p_rec, v_upto)
      on conflict (user_id, table_id, rec) do update set upto = greatest(s.upto, excluded.upto);
    -- That was the last one: the table's own mark says it all.
    if private.grid_unseen(me, v_level, p_table, (
         select upto from private.grid_seen where user_id = me and table_id = p_table), 1) = '{}' then
      v_all := true;
      v_upto := v_max;
    end if;
  end if;
  if v_all then
    update private.grid_seen set upto = greatest(upto, v_upto), opened = greatest(opened, v_upto)
     where user_id = me and table_id = p_table;
    delete from private.grid_seen_recs
     where user_id = me and table_id = p_table and upto <= v_upto;
  end if;
end $$;

-- The tables others changed since the person last had them open.
create or replace function public.grid_news(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(s.table_id order by s.table_id)
      from private.grid_seen s
      cross join lateral (select private.grid_told_level(me, s.table_id) as level) l
     where s.user_id = me and l.level > 0
       and private.grid_unseen(me, l.level, s.table_id, greatest(s.opened, s.upto), 1) <> '{}'),
    '[]'::jsonb);
end $$;

-- ---- 5. Comments -----------------------------------------------------------

-- A record's comments as [p_user] sees them, oldest first, who can be
-- mentioned, and whether they follow it.
create or replace function private.grid_comments_json(
  p_user bigint, p_level int, p_table bigint, p_rec text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'comments', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'user_id', c.user_id,
          'who', coalesce(u.full_name, nullif(c.who, ''), 'Someone who left'),
          'body', c.body, 'at', c.created_at, 'edited', c.edited_at is not null,
          'mine', c.user_id is not distinct from p_user,
          'may_delete', c.user_id is not distinct from p_user or p_level = 3) order by c.id)
        from private.grid_comments c left join private.app_users u on u.id = c.user_id
       where c.table_id = p_table and c.rec = p_rec), '[]'::jsonb),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'full_name', u.full_name,
          'username', u.username) order by lower(u.full_name))
        from private.app_users u
       where u.active and u.id <> p_user
         and private.grid_told_level(u.id, p_table) > 0), '[]'::jsonb),
    'following', exists (
      select 1 from private.grid_follows
       where table_id = p_table and rec = p_rec and user_id = p_user and following));
$$;

-- "@username" in [p_body]: those who may see the table, never the writer.
create or replace function private.grid_mentioned(p_table bigint, p_body text, p_user bigint)
returns setof bigint language sql stable security definer set search_path = '' as $$
  select distinct u.id
    from regexp_matches(p_body,
           '(?<![A-Za-z0-9._-])@([A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?)', 'g') x(g)
    join private.app_users u on u.username = lower(x.g[1]) and u.active
   where u.id <> p_user and private.grid_told_level(u.id, p_table) > 0;
$$;

-- Tells those mentioned in comment [c], and (a new one) the followers.
create or replace function private.grid_comment_tell(c private.grid_comments, p_new boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  p record;
  v_table text := (select name from private.grid_tables where id = c.table_id);
begin
  for p in
    select x.user_id, bool_or(x.named) as named,
           private.grid_told_level(x.user_id, c.table_id) as level
      from (select m as user_id, true as named
              from private.grid_mentioned(c.table_id, c.body, c.user_id) m
            union all
            select f.user_id, false from private.grid_follows f
             where p_new and f.table_id = c.table_id and f.rec = c.rec and f.following
               and f.user_id <> c.user_id) x
     group by x.user_id
  loop
    continue when p.level = 0;
    if p.named then
      perform private.grid_follow_auto(p.user_id, c.table_id, c.rec);
    end if;
    perform private.grid_notify(p.user_id, 'grid_comment', c.table_id, c.rec, c.user_id,
      case when p.named then 'Mention: ' else '' end
        || private.grid_rec_name(c.table_id, c.rec, p.level) || ' · ' || v_table
        || ': ' || c.body,
      'grid_comment:' || c.id || ':' || p.user_id);
  end loop;
end $$;

create or replace function private.grid_comment_body(p_body text)
returns text language plpgsql immutable set search_path = '' as $$
declare v text := regexp_replace(coalesce(p_body, ''), '^\s+|\s+$', '', 'g');
begin
  if v = '' then raise exception 'comment_empty' using errcode = '22023'; end if;
  if length(v) > 2000 then raise exception 'comment_too_long' using errcode = '22023'; end if;
  return v;
end $$;

create or replace function public.grid_comments(p_token text, p_table bigint, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
begin
  perform private.grid_require_rec(p_table, p_rec);
  return private.grid_comments_json(me, v_level, p_table, p_rec);
end $$;

create or replace function public.grid_comment_add(
  p_token text, p_table bigint, p_rec text, p_body text, p_key text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int := private.grid_require(me, p_table, 1);
  v_body text := private.grid_comment_body(p_body);
  c private.grid_comments;
begin
  -- The table's number goes up, so those who have it open see the count.
  perform private.grid_bump(p_table);
  perform private.grid_require_rec(p_table, p_rec);
  insert into private.grid_comments (table_id, rec, user_id, who, body, key)
    select p_table, p_rec, me, coalesce(u.full_name, u.username, ''), v_body, left(p_key, 60)
      from private.app_users u where u.id = me
    on conflict (user_id, key) where key is not null do nothing
    returning * into c;
  if c.id is not null then
    perform private.grid_follow_auto(me, p_table, p_rec);
    perform private.grid_comment_tell(c, true);
  end if;
  return private.grid_comments_json(me, v_level, p_table, p_rec);
end $$;

-- Changes one's own comment. Those named in it now, and not told yet, are.
create or replace function public.grid_comment_edit(p_token text, p_id bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int;
  v_body text := private.grid_comment_body(p_body);
  c private.grid_comments;
begin
  select * into c from private.grid_comments where id = p_id;
  -- Its table isn't theirs to see: as if it weren't there.
  if c.id is null or private.grid_level(me, c.table_id) = 0 then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  v_level := private.grid_require(me, c.table_id, 1);
  perform private.grid_require_rec(c.table_id, c.rec);
  if c.user_id is distinct from me then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_body <> c.body then
    perform private.grid_bump(c.table_id);
    update private.grid_comments set body = v_body, edited_at = now()
     where id = c.id returning * into c;
    if c.id is null then
      raise exception 'unknown_comment' using errcode = '22023';
    end if;
    -- What was taken out of it isn't left under the bell either.
    update public.report_notifications n
       set body = left(case when n.body like 'Mention: %' then 'Mention: ' else '' end
             || private.grid_rec_name(c.table_id, c.rec, private.grid_level(n.user_id, c.table_id))
             || ' · ' || (select name from private.grid_tables where id = c.table_id)
             || ': ' || v_body, 300)
     where n.kind = 'grid_comment' and n.grid_table = c.table_id and n.grid_rec = c.rec
       and n.dedupe like 'grid_comment:' || c.id || ':%';
    perform private.grid_comment_tell(c, false);
  end if;
  return private.grid_comments_json(me, v_level, c.table_id, c.rec);
end $$;

-- Deletes one's own comment, or (whoever manages the table) anyone's.
create or replace function public.grid_comment_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int;
  c private.grid_comments;
begin
  select * into c from private.grid_comments where id = p_id;
  if c.id is null or private.grid_level(me, c.table_id) = 0 then
    raise exception 'unknown_comment' using errcode = '22023';
  end if;
  v_level := private.grid_require(me, c.table_id, 1);
  perform private.grid_require_rec(c.table_id, c.rec);
  if c.user_id is distinct from me and v_level < 3 then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  perform private.grid_bump(c.table_id);
  delete from private.grid_comments where id = c.id;
  delete from public.report_notifications
   where kind = 'grid_comment' and grid_table = c.table_id and grid_rec = c.rec
     and dedupe like 'grid_comment:' || c.id || ':%';
  return private.grid_comments_json(me, v_level, c.table_id, c.rec);
end $$;

-- ---- 6. Who may call what, and when it runs --------------------------------

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig, n.nspname
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'private' and p.proname in ('grid_told_level', 'grid_columns_seen',
                    'grid_rec_name', 'grid_require_rec', 'grid_notify', 'grid_follow_auto',
                    'grid_follow_note', 'grid_follow_text', 'grid_follow_run', 'grid_unseen',
                    'grid_comments_json', 'grid_mentioned', 'grid_comment_tell',
                    'grid_comment_body', 'notify_kinds')
               or n.nspname = 'public' and p.proname in ('grid_follow_set', 'grid_marks',
                    'grid_seen_set', 'grid_news', 'grid_comments', 'grid_comment_add',
                    'grid_comment_edit', 'grid_comment_delete')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.nspname = 'public' then
      execute format('grant execute on function %s to anon, authenticated', f.sig);
    end if;
  end loop;
  if to_regnamespace('cron') is not null then
    perform cron.schedule('grid-follows', '* * * * *', 'select private.grid_follow_run()');
  end if;
end $$;
