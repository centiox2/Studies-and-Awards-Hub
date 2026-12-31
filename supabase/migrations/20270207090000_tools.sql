-- 3.50: the Tools page.
--
-- 1. Message templates get a group ("Visa"), may be longer (they're what's
--    sent to clients on WhatsApp), and several can be added at once.
-- 2. Forms: files and links the office sends to clients.
-- 3. What it costs a client: a sheet of costs for each course.
--
-- Everyone may use them. The office's are changed by admins and heads of
-- department; one's own (templates, cost sheets) by oneself, and nobody
-- else hears of those. Older versions of the app go on working. Safe to run
-- again.

-- Whether [p_me] may change what's the whole office's.
create or replace function private.keeps_office(p_me bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.template_is_admin(p_me) or private.template_is_head(p_me);
$$;

-- ---- 1. Message templates ---------------------------------------------------

alter table private.message_templates add column if not exists topic text not null default '';
alter table private.message_templates drop constraint if exists message_templates_body_check;
alter table private.message_templates add constraint message_templates_body_check check (length(body) between 1 and 4000);
alter table private.message_templates drop constraint if exists message_templates_topic_check;
alter table private.message_templates add constraint message_templates_topic_check check (length(topic) <= 40);

update private.message_templates t set topic = v.topic
  from (values ('Documents we still need', 'Documents'), ('We have your documents', 'Documents'),
               ('Visa approved', 'Visa'), ('Fee reminder', 'Fees')) v (name, topic)
 where t.name = v.name and t.office and t.topic = '' and t.owner_id is null;

create or replace function private.message_templates_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'may_share', private.keeps_office(p_me),
    'templates', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'body', t.body, 'office', t.office,
          'topic', t.topic, 'may_edit', t.owner_id is not distinct from p_me or private.keeps_office(p_me))
          order by lower(t.name), t.id)
        from private.message_templates t
       where t.owner_id = p_me or t.office), '[]'::jsonb));
$$;

create or replace function private.message_template_held(p_me bigint, p_id bigint)
returns private.message_templates language plpgsql security definer set search_path = '' as $$
declare t private.message_templates;
begin
  select * into t from private.message_templates where id = p_id for update;
  if t.id is null or not (t.owner_id is not distinct from p_me or t.office) then
    raise exception 'unknown_template' using errcode = '22023';
  end if;
  if t.owner_id is distinct from p_me and not private.keeps_office(p_me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return t;
end $$;

-- [p_text] on one line, its spaces tidied.
create or replace function private.tidy_line(p_text text)
returns text language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'));
$$;

-- [p_topic] null: as it was (an older app, which knows no groups).
drop function if exists public.message_template_save(text, bigint, text, text, boolean);
create or replace function public.message_template_save(p_token text, p_id bigint, p_name text, p_body text,
  p_office boolean, p_topic text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.tidy_line(p_name);
  v_topic text := private.tidy_line(p_topic);
  v_body text := btrim(replace(coalesce(p_body, ''), E'\r', ''), E' \n\t');
  v_office boolean := coalesce(p_office, false);
  old private.message_templates;
begin
  if v_name = '' then
    raise exception 'template_name_required' using errcode = '22023';
  end if;
  if length(v_name) > 60 then
    raise exception 'template_name_too_long' using errcode = '22023';
  end if;
  if length(v_topic) > 40 then
    raise exception 'topic_too_long' using errcode = '22023';
  end if;
  if v_body = '' then
    raise exception 'template_words_required' using errcode = '22023';
  end if;
  if length(v_body) > 4000 then
    raise exception 'template_too_long' using errcode = '22023';
  end if;
  -- One save at a time for each person, so the count holds.
  perform 1 from private.app_users where id = me for update;
  if p_id is not null then
    old := private.message_template_held(me, p_id);
  elsif (select count(*) from private.message_templates where owner_id = me) >= 300 then
    raise exception 'too_many_templates' using errcode = '22023';
  end if;
  -- (Someone no longer a head may still change the words of theirs.)
  if v_office and not coalesce(old.office, false) and not private.keeps_office(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_id is null then
    insert into private.message_templates (owner_id, name, body, office, topic)
      values (me, v_name, v_body, v_office, v_topic);
  else
    update private.message_templates
       set name = v_name, body = v_body, office = v_office, updated_at = now(),
           topic = case when p_topic is null then topic else v_topic end,
           -- Made with the app and now only for oneself: it's theirs.
           owner_id = case when v_office then owner_id else coalesce(owner_id, me) end
     where id = p_id;
  end if;
  return private.message_templates_json(me);
end $$;

-- Several at once: [{"name", "body", "topic"}], all of them or none.
create or replace function public.message_templates_add(p_token text, p_templates jsonb, p_office boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  t jsonb;
begin
  if jsonb_typeof(p_templates) is distinct from 'array' or jsonb_array_length(p_templates) not between 1 and 100 then
    raise exception 'too_many_templates' using errcode = '22023';
  end if;
  for t in select * from jsonb_array_elements(p_templates) loop
    perform public.message_template_save(p_token, null, t ->> 'name', t ->> 'body', p_office, coalesce(t ->> 'topic', ''));
  end loop;
  return private.message_templates_json(me);
end $$;

-- ---- 2. Forms ---------------------------------------------------------------

create table if not exists private.office_forms (
  id bigint generated always as identity primary key,
  added_by bigint references private.app_users (id) on delete set null,
  name text not null check (length(name) between 1 and 80),
  topic text not null default '' check (length(topic) <= 40),
  -- What it's for, or how to fill it in.
  note text not null default '' check (length(note) <= 300),
  -- A page to open, or a file (its contents in office_form_files).
  link text check (link ~* '^https?://\S+$' and length(link) <= 1000),
  file_name text check (length(file_name) between 1 and 200),
  mime text,
  size int,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((link is null) <> (file_name is null))
);
-- Apart from the details: the activity log copies those whole.
create table if not exists private.office_form_files (
  form_id bigint primary key references private.office_forms (id) on delete cascade,
  data bytea not null
);
alter table private.office_forms enable row level security;
alter table private.office_form_files enable row level security;
revoke all on private.office_forms, private.office_form_files from public, anon, authenticated;

create or replace function private.office_forms_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'may_edit', private.keeps_office(p_me),
    'forms', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'topic', f.topic, 'note', f.note,
          'link', f.link, 'file_name', f.file_name, 'mime', f.mime, 'size', f.size, 'updated_at', f.updated_at)
          order by lower(f.name), f.id)
        from private.office_forms f), '[]'::jsonb));
$$;

create or replace function public.office_forms(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return private.office_forms_json(private.token_user(p_token));
end $$;

-- Adds one (no id) or changes it. A file ([p_file_name] with [p_data],
-- base64) or a [p_link] takes the place of what was there; with neither, a
-- form that's there keeps its own.
create or replace function public.office_form_save(p_token text, p_id bigint, p_name text, p_topic text, p_note text,
  p_link text default null, p_file_name text default null, p_mime text default null, p_data text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.tidy_line(p_name);
  v_topic text := private.tidy_line(p_topic);
  v_note text := btrim(replace(coalesce(p_note, ''), E'\r', ''), E' \n\t');
  v_link text := nullif(btrim(coalesce(p_link, '')), '');
  v_file text := nullif(left(btrim(coalesce(p_file_name, '')), 200), '');
  v_data bytea;
  v_id bigint := p_id;
begin
  if not private.keeps_office(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_name = '' then
    raise exception 'form_name_required' using errcode = '22023';
  end if;
  if length(v_name) > 80 then
    raise exception 'form_name_too_long' using errcode = '22023';
  end if;
  if length(v_topic) > 40 then
    raise exception 'topic_too_long' using errcode = '22023';
  end if;
  if length(v_note) > 300 then
    raise exception 'form_note_too_long' using errcode = '22023';
  end if;
  if v_link is not null and (v_link !~* '^https?://\S+$' or length(v_link) > 1000) then
    raise exception 'bad_link' using errcode = '22023';
  end if;
  if v_file is not null then
    if private.risky_file_name(v_file) then
      raise exception 'blocked_file_type' using errcode = '22023';
    end if;
    begin
      v_data := decode(coalesce(p_data, ''), 'base64');
    exception when others then
      raise exception 'bad_file' using errcode = '22023';
    end;
    if length(v_data) = 0 then
      raise exception 'bad_file' using errcode = '22023';
    end if;
    if length(v_data) > 10 * 1024 * 1024 then
      raise exception 'file_too_big' using errcode = '22023';
    end if;
    v_link := null;
  end if;
  -- One at a time, so the limits hold.
  perform pg_advisory_xact_lock(hashtext('office_forms'));
  if p_id is not null then
    perform 1 from private.office_forms where id = p_id for update;
    if not found then
      raise exception 'unknown_form' using errcode = '22023';
    end if;
  else
    if v_link is null and v_file is null then
      raise exception 'form_empty' using errcode = '22023';
    end if;
    if (select count(*) from private.office_forms) >= 200 then
      raise exception 'too_many_forms' using errcode = '22023';
    end if;
  end if;
  if v_data is not null and length(v_data)
     + (select coalesce(sum(size), 0) from private.office_forms where id is distinct from p_id) > 100 * 1024 * 1024 then
    raise exception 'forms_full' using errcode = '22023';
  end if;
  if p_id is null then
    insert into private.office_forms (added_by, name, topic, note, link, file_name, mime, size)
      values (me, v_name, v_topic, v_note, v_link, v_file,
              case when v_file is not null then coalesce(nullif(left(btrim(p_mime), 120), ''), 'application/octet-stream') end,
              length(v_data))
      returning id into v_id;
  else
    update private.office_forms f
       set name = v_name, topic = v_topic, note = v_note, updated_at = now(),
           link = case when v_link is null and v_file is null then f.link else v_link end,
           file_name = case when v_link is null and v_file is null then f.file_name else v_file end,
           mime = case when v_link is null and v_file is null then f.mime
                       when v_file is not null then coalesce(nullif(left(btrim(p_mime), 120), ''), 'application/octet-stream') end,
           size = case when v_link is null and v_file is null then f.size else length(v_data) end
     where f.id = p_id;
    if v_link is not null then
      delete from private.office_form_files where form_id = p_id;
    end if;
  end if;
  if v_data is not null then
    insert into private.office_form_files (form_id, data) values (v_id, v_data)
      on conflict (form_id) do update set data = excluded.data;
  end if;
  return private.office_forms_json(me);
end $$;

-- A form's file, base64.
create or replace function public.office_form_get(p_token text, p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v jsonb;
begin
  select jsonb_build_object('file_name', f.file_name, 'mime', f.mime, 'data', encode(d.data, 'base64')) into v
    from private.office_forms f join private.office_form_files d on d.form_id = f.id
   where f.id = p_id;
  if v is null then
    raise exception 'unknown_form' using errcode = '22023';
  end if;
  return v;
end $$;

create or replace function public.office_form_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if not private.keeps_office(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from private.office_forms where id = p_id;
  return private.office_forms_json(me);
end $$;

-- ---- 3. Costs ---------------------------------------------------------------

-- A course and what it costs a client, line by line, or one worked out for a
-- client and kept by whoever did it.
create table if not exists private.cost_sheets (
  id bigint generated always as identity primary key,
  owner_id bigint references private.app_users (id) on delete set null,
  name text not null check (length(name) between 1 and 120),
  -- The college and the city.
  place text not null default '' check (length(place) <= 120),
  client text not null default '' check (length(client) <= 120),
  -- What the course is paid in.
  money text not null default 'AUD' check (money ~ '^[A-Z]{3}$'),
  -- [{"n" name, "to" who is paid, "g" group, "a" amount, "c" its currency,
  --   "off" left out, "t" it's the tuition of a semester}]
  lines jsonb not null check (jsonb_typeof(lines) = 'array'),
  office boolean not null default false,
  updated_at timestamptz not null default now()
);
create index if not exists cost_sheets_owner on private.cost_sheets (owner_id);

-- The office's own figures: {"rates": {"AUD": 90}, "bank": {"living": …}}.
create table if not exists private.cost_figures (
  id int primary key default 1 check (id = 1),
  figures jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
insert into private.cost_figures (id) values (1) on conflict do nothing;
alter table private.cost_sheets enable row level security;
alter table private.cost_figures enable row level security;
revoke all on private.cost_sheets, private.cost_figures from public, anon, authenticated;

create or replace function private.cost_sheets_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'may_share', private.keeps_office(p_me),
    'figures', (select figures from private.cost_figures where id = 1),
    'sheets', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', s.id, 'name', s.name, 'place', s.place,
          'client', nullif(s.client, ''), 'money', s.money, 'lines', s.lines, 'office', s.office,
          'may_edit', s.owner_id is not distinct from p_me or private.keeps_office(p_me)))
          order by lower(s.name), lower(s.place), s.id)
        from private.cost_sheets s
       where s.owner_id = p_me or s.office), '[]'::jsonb));
$$;

create or replace function public.cost_sheets(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  return private.cost_sheets_json(private.token_user(p_token));
end $$;

create or replace function private.cost_sheet_held(p_me bigint, p_id bigint)
returns private.cost_sheets language plpgsql security definer set search_path = '' as $$
declare s private.cost_sheets;
begin
  select * into s from private.cost_sheets where id = p_id for update;
  if s.id is null or not (s.owner_id is not distinct from p_me or s.office) then
    raise exception 'unknown_cost_sheet' using errcode = '22023';
  end if;
  if s.owner_id is distinct from p_me and not private.keeps_office(p_me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return s;
end $$;

-- [p_lines] as they're kept; refused when one of them can't be a cost.
create or replace function private.cost_lines(p_lines jsonb)
returns jsonb language plpgsql immutable set search_path = '' as $$
declare
  l jsonb;
  kept jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines) > 60 then
    raise exception 'bad_costs' using errcode = '22023';
  end if;
  for l in select * from jsonb_array_elements(p_lines) loop
    if jsonb_typeof(l) is distinct from 'object'
       or length(private.tidy_line(l ->> 'n')) not between 1 and 80
       or length(coalesce(l ->> 'to', '')) > 80
       or jsonb_typeof(l -> 'a') is distinct from 'number'
       or (l ->> 'a')::numeric not between 0 and 1000000000
       or coalesce(l ->> 'c', '') !~ '^[A-Z]{3}$' then
      raise exception 'bad_costs' using errcode = '22023';
    end if;
    kept := kept || jsonb_strip_nulls(jsonb_build_object(
      'n', private.tidy_line(l ->> 'n'), 'to', nullif(private.tidy_line(l ->> 'to'), ''),
      'g', left(l ->> 'g', 20), 'a', round((l ->> 'a')::numeric, 2), 'c', l ->> 'c',
      'off', case when l -> 'off' = 'true'::jsonb then true end,
      't', case when l -> 't' = 'true'::jsonb then true end));
  end loop;
  return kept;
end $$;

create or replace function public.cost_sheet_save(p_token text, p_id bigint, p_name text, p_place text, p_client text,
  p_money text, p_lines jsonb, p_office boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.tidy_line(p_name);
  v_place text := private.tidy_line(p_place);
  v_client text := private.tidy_line(p_client);
  v_office boolean := coalesce(p_office, false);
  v_lines jsonb := private.cost_lines(p_lines);
  old private.cost_sheets;
  v_id bigint := p_id;
begin
  if v_name = '' then
    raise exception 'course_required' using errcode = '22023';
  end if;
  if greatest(length(v_name), length(v_place), length(v_client)) > 120 then
    raise exception 'cost_name_too_long' using errcode = '22023';
  end if;
  if coalesce(p_money, '') !~ '^[A-Z]{3}$' then
    raise exception 'bad_costs' using errcode = '22023';
  end if;
  -- The office's are for every client.
  if v_office then v_client := ''; end if;
  perform 1 from private.app_users where id = me for update;
  if p_id is not null then
    old := private.cost_sheet_held(me, p_id);
  elsif (select count(*) from private.cost_sheets where owner_id = me and office = v_office)
        >= (case when v_office then 400 else 200 end) then
    raise exception 'too_many_cost_sheets' using errcode = '22023';
  end if;
  if v_office and not private.keeps_office(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if p_id is null then
    insert into private.cost_sheets (owner_id, name, place, client, money, lines, office)
      values (me, v_name, v_place, v_client, p_money, v_lines, v_office)
      returning id into v_id;
  else
    update private.cost_sheets
       set name = v_name, place = v_place, client = v_client, money = p_money, lines = v_lines, office = v_office,
           updated_at = now(), owner_id = case when v_office then owner_id else coalesce(owner_id, me) end
     where id = p_id;
  end if;
  return private.cost_sheets_json(me) || jsonb_build_object('saved', v_id);
end $$;

create or replace function public.cost_sheet_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  perform private.cost_sheet_held(me, p_id);
  delete from private.cost_sheets where id = p_id;
  return private.cost_sheets_json(me);
end $$;

-- The office's figures: numbers of nought or more, by currency and by name.
create or replace function public.cost_figures_save(p_token text, p_figures jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  part text;
  v jsonb;
  kept jsonb := '{}'::jsonb;
begin
  if not private.keeps_office(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  foreach part in array array['rates', 'bank'] loop
    v := coalesce(p_figures -> part, '{}'::jsonb);
    if jsonb_typeof(v) <> 'object' or (select count(*) from jsonb_object_keys(v)) > 20 then
      raise exception 'bad_costs' using errcode = '22023';
    end if;
    if exists (select 1 from jsonb_each(v) e where jsonb_typeof(e.value) <> 'number' or length(e.key) > 20) then
      raise exception 'bad_costs' using errcode = '22023';
    end if;
    if exists (select 1 from jsonb_each_text(v) e
                where e.value::numeric not between 0 and 1000000000 or (part = 'rates' and e.value::numeric = 0)) then
      raise exception 'bad_costs' using errcode = '22023';
    end if;
    kept := kept || jsonb_build_object(part, v);
  end loop;
  update private.cost_figures set figures = kept, updated_at = now() where id = 1;
  return private.cost_sheets_json(me);
end $$;

-- ---- The log, and who may call what -----------------------------------------

do $do$
declare t text;
begin
  foreach t in array array['office_forms', 'cost_sheets', 'cost_figures'] loop
    execute format('drop trigger if exists audit_row on private.%I', t);
    execute format('create trigger audit_row after insert or update or delete on private.%I '
                   'for each row execute function private.audit_row()', t);
  end loop;
end $do$;

do $do$
declare f text;
begin
  foreach f in array array['private.keeps_office(bigint)', 'private.tidy_line(text)',
      'private.message_templates_json(bigint)', 'private.message_template_held(bigint,bigint)',
      'private.office_forms_json(bigint)', 'private.cost_sheets_json(bigint)', 'private.cost_sheet_held(bigint,bigint)',
      'private.cost_lines(jsonb)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['public.message_template_save(text,bigint,text,text,boolean,text)',
      'public.message_templates_add(text,jsonb,boolean)', 'public.office_forms(text)',
      'public.office_form_save(text,bigint,text,text,text,text,text,text,text)', 'public.office_form_get(text,bigint)',
      'public.office_form_delete(text,bigint)', 'public.cost_sheets(text)',
      'public.cost_sheet_save(text,bigint,text,text,text,text,jsonb,boolean)', 'public.cost_sheet_delete(text,bigint)',
      'public.cost_figures_save(text,jsonb)'] loop
    execute format('revoke all on function %s from public', f);
    execute format('grant execute on function %s to anon, authenticated', f);
  end loop;
end $do$;
