-- 3.53: Tools › Links.
--
-- The pages online everyone needs again and again (a visa portal, where
-- biometrics are booked), kept once for the whole office. Everyone may add
-- one; it's changed or deleted by whoever added it, an admin or a head of
-- department. New table and functions only. Safe to run again.

create table if not exists private.office_links (
  id bigint generated always as identity primary key,
  added_by bigint references private.app_users (id) on delete set null,
  name text not null check (length(name) between 1 and 80),
  topic text not null default '' check (length(topic) <= 40),
  -- What it's for, or what to have at hand.
  note text not null default '' check (length(note) <= 300),
  -- No name before the host ("https://bank.example@elsewhere"): it hides
  -- where a link really goes.
  link text not null check (link ~* '^https?://[^/?#@[:space:]]+([/?#][^[:space:]]*)?$' and length(link) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists office_links_added_by on private.office_links (added_by);
alter table private.office_links enable row level security;
revoke all on private.office_links from public, anon, authenticated;

create or replace function private.office_links_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('links', coalesce((
    select jsonb_agg(jsonb_build_object('id', l.id, 'name', l.name, 'topic', l.topic, 'note', l.note,
        'link', l.link, 'by', u.full_name,
        'may_edit', l.added_by is not distinct from p_me or k.keeps)
        order by lower(l.name), l.id)
      from private.office_links l
      cross join (select private.keeps_office(p_me) as keeps) k
      left join private.app_users u on u.id = l.added_by), '[]'::jsonb));
$$;

create or replace function public.office_links(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return private.office_links_json(private.token_user(p_token));
end $$;

-- Adds one (no id) or changes it.
create or replace function public.office_link_save(p_token text, p_id bigint, p_name text, p_topic text, p_note text,
  p_link text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.tidy_line(p_name);
  v_topic text := private.tidy_line(p_topic);
  v_note text := btrim(replace(coalesce(p_note, ''), E'\r', ''), E' \n\t');
  v_link text := btrim(coalesce(p_link, ''));
  v_by bigint;
begin
  if v_name = '' then
    raise exception 'link_name_required' using errcode = '22023';
  end if;
  if length(v_name) > 80 then
    raise exception 'link_name_too_long' using errcode = '22023';
  end if;
  if length(v_topic) > 40 then
    raise exception 'topic_too_long' using errcode = '22023';
  end if;
  if length(v_note) > 300 then
    raise exception 'link_note_too_long' using errcode = '22023';
  end if;
  if v_link !~* '^https?://[^/?#@[:space:]]+([/?#][^[:space:]]*)?$' or length(v_link) > 1000 then
    raise exception 'bad_link' using errcode = '22023';
  end if;
  -- One at a time, so nothing is there twice and the limit holds.
  perform pg_advisory_xact_lock(hashtext('office_links'));
  if p_id is not null then
    select added_by into v_by from private.office_links where id = p_id for update;
    if not found then
      raise exception 'unknown_link' using errcode = '22023';
    end if;
    if v_by is distinct from me and not private.keeps_office(me) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
  elsif (select count(*) from private.office_links) >= 500 then
    raise exception 'too_many_links' using errcode = '22023';
  end if;
  if exists (select 1 from private.office_links l
              where rtrim(l.link, '/') = rtrim(v_link, '/') and l.id is distinct from p_id) then
    raise exception 'link_there' using errcode = '22023';
  end if;
  if p_id is null then
    insert into private.office_links (added_by, name, topic, note, link)
      values (me, v_name, v_topic, v_note, v_link);
  else
    update private.office_links
       set name = v_name, topic = v_topic, note = v_note, link = v_link, updated_at = now()
     where id = p_id;
  end if;
  return private.office_links_json(me);
end $$;

create or replace function public.office_link_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_by bigint;
begin
  select added_by into v_by from private.office_links where id = p_id for update;
  if found then
    if v_by is distinct from me and not private.keeps_office(me) then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    delete from private.office_links where id = p_id;
  end if;
  return private.office_links_json(me);
end $$;

drop trigger if exists audit_row on private.office_links;
create trigger audit_row after insert or update or delete on private.office_links
  for each row execute function private.audit_row();

revoke all on function private.office_links_json(bigint) from public, anon, authenticated;
do $do$
declare f text;
begin
  foreach f in array array['public.office_links(text)', 'public.office_link_save(text,bigint,text,text,text,text)',
      'public.office_link_delete(text,bigint)'] loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $do$;
