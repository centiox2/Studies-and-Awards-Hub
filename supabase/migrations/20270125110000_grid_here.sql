-- Who has a table open, and which cell they are in (docs/tables.md). Asked
-- 2026-12-30: the whole team uses the tables, so each sees where the others
-- are changing something.
--
-- * The app says where its person is and is told where the others are, every
--   few seconds while the table is on the screen. One line per person and
--   table, written over each time; someone not heard from for 30 seconds is
--   gone.
-- * Only for tables the person may open. A column only managers see is never
--   named to others.
-- * The answer has the table's version too: a change someone else made is
--   read at once and not up to 20 seconds later.
-- Safe to run again.

-- Unlogged: worth nothing after a restart, and written often.
create unlogged table if not exists private.grid_here (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  user_id bigint not null references private.app_users (id) on delete cascade,
  rec text,
  field_id bigint,
  editing boolean not null default false,
  -- When they last changed something.
  edited_at timestamptz,
  at timestamptz not null default now(),
  primary key (table_id, user_id)
);
create index if not exists grid_here_at_idx on private.grid_here (at);
create index if not exists grid_here_user_idx on private.grid_here (user_id);
alter table private.grid_here enable row level security;
revoke all on private.grid_here from public, anon, authenticated;

-- I'm in [p_table], at record [p_rec] and column [p_field] if given;
-- [p_editing]: changing it. [p_leave]: gone again. Answers {version, people:
-- the others here, tables: who is changing something in the other tables}.
create or replace function public.grid_here(
  p_token text, p_table bigint, p_rec text default null, p_field bigint default null,
  p_editing boolean default false, p_leave boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_level int;
  v_edits boolean;
begin
  if p_leave then
    delete from private.grid_here where table_id = p_table and user_id = me;
    return '{}';
  end if;
  v_level := private.grid_require(me, p_table, 1);
  -- Someone who only looks changes nothing.
  v_edits := coalesce(p_editing, false) and v_level >= 2;
  insert into private.grid_here as h (table_id, user_id, rec, field_id, editing, edited_at, at)
    values (p_table, me,
      case when p_rec ~ '^rec[A-Za-z0-9]{14}$' then p_rec end,
      (select f.id from private.grid_fields f where f.id = p_field and f.table_id = p_table),
      v_edits, case when v_edits then now() end, now())
    on conflict (table_id, user_id) do update
      set rec = excluded.rec, field_id = excluded.field_id, editing = excluded.editing,
          edited_at = coalesce(excluded.edited_at, h.edited_at), at = now();
  return jsonb_build_object(
    'version', coalesce((select version from private.grid_versions where table_id = p_table), 0),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'name', u.full_name, 'rec', h.rec,
               'field', case when v_level = 3 or not f.sensitive then f.id end,
               'editing', h.editing, 'lately', coalesce(h.edited_at > now() - interval '1 minute', false))
             order by h.editing desc, u.full_name, u.id)
        from private.grid_here h
        join private.app_users u on u.id = h.user_id and u.active
        left join private.grid_fields f on f.id = h.field_id
       where h.table_id = p_table and h.user_id <> me
         and h.at > now() - interval '30 seconds'), '[]'::jsonb),
    'tables', coalesce((
      select jsonb_agg(jsonb_build_object('table', h.table_id, 'id', u.id, 'name', u.full_name)
               order by h.table_id, u.full_name, u.id)
        from private.grid_here h
        join private.app_users u on u.id = h.user_id and u.active
       where h.table_id <> p_table and h.user_id <> me
         and h.at > now() - interval '30 seconds'
         and h.edited_at > now() - interval '1 minute'
         and private.grid_level(me, h.table_id) > 0), '[]'::jsonb));
end $$;

do $$
begin
  revoke all on function public.grid_here(text, bigint, text, bigint, boolean, boolean)
    from public, anon, authenticated;
  grant execute on function public.grid_here(text, bigint, text, bigint, boolean, boolean)
    to anon, authenticated;
end $$;
