-- Files kept outside the database, in a private bucket: photos, voice
-- messages, files on tasks and forms. The database is small (500 MB);
-- pictures would fill it.
--
-- Sending a file works as before: it's checked and saved here first. A job
-- (the file-store function, every five minutes) then takes the big ones out:
-- each is locked with a key of its own, copied to the bucket, read back, and
-- only when it came back whole does the database let its own copy go. Until
-- storage is set up, or while it can't be reached, files just stay here.
--
-- In place of the contents the row keeps a marker: 8 letters and 16 random
-- bytes. A row with one still "has" its file, and forwarding a message
-- copies the marker as it would the contents, so a stored file can belong to
-- several messages. The marker never leaves the database.
--
-- Any storage that speaks S3 will do: Backblaze B2, Cloudflare R2, Amazon,
-- or MinIO on a server of one's own. Each is a "place" with a short name.
-- Moving is adding another place and making it the one in use: new files go
-- there, the job copies the others over (checked the same way), and each
-- opens from where it is meanwhile. Nothing is deleted at the old place.
-- How to set one up and how to move: docs/file-storage.md.

create table if not exists private.file_places (
  -- Its key lies in Vault as files_<name>_key_id and files_<name>_key.
  name text primary key check (name ~ '^[a-z][a-z0-9_]{1,30}$'),
  -- Reached over https, by the phones and computers too.
  host text not null check (host ~ '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{2,5})?$'),
  region text not null check (region ~ '^[a-z0-9-]{2,40}$'),
  bucket text not null check (bucket ~ '^[A-Za-z0-9][A-Za-z0-9.-]{1,61}[A-Za-z0-9]$'),
  added_at timestamptz not null default now()
);

create table if not exists private.file_store_config (
  one boolean primary key default true check (one),
  -- Where files go now.
  place text references private.file_places (name),
  -- Whether files are being taken out. Those already out open either way.
  on_now boolean not null default false,
  -- How the last run went (null: well).
  checked_at timestamptz,
  problem text check (length(problem) <= 60)
);
insert into private.file_store_config default values on conflict do nothing;

create table if not exists private.stored_files (
  -- Its name in the bucket.
  id uuid primary key default gen_random_uuid(),
  -- What the marker says.
  token bytea not null unique default extensions.gen_random_bytes(16),
  -- The row it's taken from, and what was in it; null once it's out.
  from_table text check (from_table in ('task', 'chat', 'form')),
  from_id bigint,
  from_sum bytea,
  -- Where it is, and where it's being moved to.
  place text not null references private.file_places (name),
  moving_to text references private.file_places (name),
  -- Its own key, itself locked with the Inbox's.
  key bytea,
  iv bytea,
  size int not null default 0,
  -- SHA-256 of the file, and of what lies in the bucket.
  sum bytea,
  locked_sum bytea,
  tries int not null default 0,
  tried_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  stored_at timestamptz,
  -- Nothing points to it any more: deleted from the bucket after this.
  drop_after timestamptz
);
create unique index if not exists stored_files_from on private.stored_files (from_table, from_id)
  where from_id is not null;
create index if not exists stored_files_drop on private.stored_files (drop_after) where drop_after is not null;

alter table private.file_places enable row level security;
alter table private.file_store_config enable row level security;
alter table private.stored_files enable row level security;
revoke all on private.file_places, private.file_store_config, private.stored_files from public, anon, authenticated;

-- ---- Markers --------------------------------------------------------------

create or replace function private.file_marker(p_token bytea) returns bytea
language sql immutable set search_path = '' as $$
  select '\x53414853544f5245'::bytea || p_token;
$$;

-- The token in a marker, or null when it's a file's own contents.
create or replace function private.file_token(p_data bytea) returns bytea
language sql immutable set search_path = '' as $$
  select case when octet_length(p_data) = 24 and substring(p_data from 1 for 8) = '\x53414853544f5245'::bytea
    then substring(p_data from 9) end;
$$;

-- How much of the database a file takes: none when only its marker is here
-- (small files are never taken out, so a small rest of a big one is one).
create or replace function private.file_room(p_data bytea, p_size int) returns int
language sql immutable set search_path = '' as $$
  select case when p_data is null or (p_size > 2048 and octet_length(p_data) <= 1024) then 0 else p_size end;
$$;

-- ---- Links ----------------------------------------------------------------

-- Text as it goes in a signed address.
create or replace function private.uri_text(p_text text) returns text
language sql immutable set search_path = '' as $$
  select coalesce(string_agg(case when c ~ '^[A-Za-z0-9_.~-]$' then c
    else (select string_agg('%' || upper(lpad(to_hex(get_byte(b, i)), 2, '0')), '' order by i)
            from (select convert_to(c, 'UTF8') b) x, generate_series(0, octet_length(b) - 1) i) end, '' order by n), '')
    from regexp_split_to_table(p_text, '') with ordinality t(c, n) where c <> '';
$$;

-- A link that does one thing (p_method) with one file, for p_seconds: AWS
-- Signature Version 4 in the address, as every S3 storage reads it.
create or replace function private.s3_link(p_method text, p_host text, p_path text, p_region text,
  p_id text, p_secret text, p_at timestamptz, p_seconds int)
returns text language plpgsql immutable set search_path = '' as $$
declare
  v_at text := to_char(p_at at time zone 'UTC', 'YYYYMMDD"T"HH24MISS"Z"');
  v_day text := left(v_at, 8);
  v_scope text := v_day || '/' || p_region || '/s3/aws4_request';
  v_query text;
  v_ask text;
  k bytea;
begin
  v_query := 'X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=' || private.uri_text(p_id || '/' || v_scope)
    || '&X-Amz-Date=' || v_at || '&X-Amz-Expires=' || p_seconds || '&X-Amz-SignedHeaders=host';
  v_ask := concat_ws(E'\n', p_method, p_path, v_query, 'host:' || p_host, '', 'host', 'UNSIGNED-PAYLOAD');
  v_ask := concat_ws(E'\n', 'AWS4-HMAC-SHA256', v_at, v_scope,
    encode(extensions.digest(convert_to(v_ask, 'UTF8'), 'sha256'), 'hex'));
  k := extensions.hmac(convert_to(v_day, 'UTF8'), convert_to('AWS4' || p_secret, 'UTF8'), 'sha256');
  k := extensions.hmac(convert_to(p_region, 'UTF8'), k, 'sha256');
  k := extensions.hmac(convert_to('s3', 'UTF8'), k, 'sha256');
  k := extensions.hmac(convert_to('aws4_request', 'UTF8'), k, 'sha256');
  return 'https://' || p_host || p_path || '?' || v_query || '&X-Amz-Signature='
    || encode(extensions.hmac(convert_to(v_ask, 'UTF8'), k, 'sha256'), 'hex');
end $$;

-- The same for one of ours at a place; null when that isn't set up.
create or replace function private.file_link(p_method text, p_place text, p_id uuid, p_seconds int)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  c private.file_places;
  v_id text;
  v_key text;
begin
  select * into c from private.file_places where name = p_place;
  select decrypted_secret into v_id from vault.decrypted_secrets where name = 'files_' || p_place || '_key_id' limit 1;
  select decrypted_secret into v_key from vault.decrypted_secrets where name = 'files_' || p_place || '_key' limit 1;
  if c.name is null or coalesce(btrim(v_id), '') = '' or coalesce(btrim(v_key), '') = '' then
    return null;
  end if;
  return private.s3_link(p_method, c.host, '/' || c.bucket || '/files/' || p_id, c.region,
    btrim(v_id), btrim(v_key), now(), p_seconds);
end $$;

-- ---- Opening a file -------------------------------------------------------

-- A file for someone who may have it (the caller has checked): its contents,
-- or a link of 15 minutes with the key it's locked with. Apps from before
-- this can't open those, and are told to update.
create or replace function private.file_out(p_data bytea, p_links boolean)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  s private.stored_files;
  v_token bytea := private.file_token(p_data);
  v_link text;
begin
  if v_token is not null then
    select * into s from private.stored_files where token = v_token and stored_at is not null;
  end if;
  if s.id is null then
    return jsonb_build_object('data', translate(encode(p_data, 'base64'), E'\n', ''));
  end if;
  if not coalesce(p_links, false) then
    raise exception 'update_required' using errcode = '55000';
  end if;
  v_link := private.file_link('GET', s.place, s.id, 900);
  if v_link is null then
    raise exception 'files_away' using errcode = '55000';
  end if;
  return jsonb_build_object('link', v_link,
    'key', encode(private.inbox_open_bytes(s.key, private.inbox_key()), 'hex'),
    'iv', encode(s.iv, 'hex'), 'sum', encode(s.sum, 'hex'));
end $$;

-- The three ways to open one, as they are but for what they hand out, and
-- with p_links. (The ones with fewer parts go: two would be ambiguous.)
do $$
declare
  v record;
  src text;
  i int;
begin
  for v in select * from (values
      ('public.report_file_get(text,bigint)', 'p_file bigint', array[
        ['jsonb_build_object(''data'', translate(encode(f.data, ''base64''), E''\n'', ''''),',
         'private.file_out(f.data, p_links) || jsonb_build_object(']]),
      ('public.inbox_file_get(text,bigint)', 'p_file bigint', array[
        ['jsonb_build_object(''data'',', 'private.file_out('],
        ['translate(encode(private.inbox_open_bytes(f.data, k), ''base64''), E''\n'', ''''))',
         'private.inbox_open_bytes(f.data, k), p_links)']]),
      ('public.office_form_get(text,bigint)', 'p_id bigint', array[
        [', ''data'', encode(d.data, ''base64''))', ') || private.file_out(d.data, p_links)']])
    ) x(fn, part, edits)
  loop
    continue when to_regprocedure(v.fn) is null;
    src := pg_get_functiondef(v.fn::regprocedure);
    if position(v.part || ')' in src) = 0 then
      raise exception '% is not as expected', v.fn;
    end if;
    src := replace(src, v.part || ')', v.part || ', p_links boolean DEFAULT false)');
    for i in 1 .. array_length(v.edits, 1) loop
      if position(v.edits[i][1] in src) = 0 then
        raise exception 'part % of % is not as expected', i, v.fn;
      end if;
      src := replace(src, v.edits[i][1], v.edits[i][2]);
    end loop;
    execute src;
    execute 'drop function ' || v.fn;
  end loop;
end $$;

-- ---- Room -----------------------------------------------------------------

-- Only what's in the database counts towards how full it may get.
do $$
declare v record;
begin
  for v in select * from (values
      ('public.inbox_file(text,bigint,text,text,text,int,int[])',
       'sum(size), 0) from private.inbox_files where data', 'sum(private.file_room(data, size)), 0) from private.inbox_files where data'),
      ('public.inbox_forward(text,text,bigint,bigint[],bigint[])',
       'sum(size), 0) from private.inbox_files where data', 'sum(private.file_room(data, size)), 0) from private.inbox_files where data'),
      ('public.office_form_save(text,bigint,text,text,text,text,text,text,text)',
       'sum(size), 0) from private.office_forms where id is distinct from p_id)',
       'sum(private.file_room(d.data, o.size)), 0) from private.office_forms o
          join private.office_form_files d on d.form_id = o.id where o.id is distinct from p_id)')) x(fn, was, now)
  loop
    if position(v.now in pg_get_functiondef(v.fn::regprocedure)) = 0 then
      perform private.patch_function(v.fn::regprocedure, array[array[v.was, v.now]]);
    end if;
  end loop;
end $$;

-- As before, for what's in the database; "away" is what's in storage, and
-- how that goes.
create or replace function public.inbox_storage(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return (
    with f as (select *, private.file_room(data, size) as room from private.inbox_files where data is not null)
    select jsonb_build_object('limit', 250 * 1024 * 1024,
      'used', coalesce(sum(room), 0), 'files', count(*) filter (where room > 0),
      'photos', coalesce(sum(room) filter (where voice_ms is null and mime like 'image/%'), 0),
      'voice', coalesce(sum(room) filter (where voice_ms is not null), 0),
      'old', (select jsonb_agg(jsonb_build_object('months', a.months, 'size', a.size, 'files', a.files) order by a.months)
                from (select x.months, coalesce(sum(o.room), 0) as size, count(o.id) as files
                        from (values (3), (6), (12)) x(months)
                        left join f o on o.room > 0 and o.message_id is not null
                             and o.created_at < now() - make_interval(months => x.months)
                       group by x.months) a),
      'away', (select jsonb_build_object('on', c.on_now, 'problem', c.problem,
                  'size', coalesce(sum(s.size), 0), 'files', count(s.id))
                 from private.file_store_config c
                 left join private.stored_files s on s.stored_at is not null and s.drop_after is null
                group by c.one))
    from f);
end $$;

-- Clearing old files makes room, so it leaves those in storage alone.
do $$
begin
  if position('file_room' in pg_get_functiondef('public.inbox_storage_clear(text,int)'::regprocedure)) = 0 then
    perform private.patch_function('public.inbox_storage_clear(text,int)', array[array[
      'where data is not null and message_id is not null',
      'where private.file_room(data, size) > 0 and message_id is not null']]);
  end if;
end $$;

-- ---- The job --------------------------------------------------------------

create or replace function private.file_store_check(p_job_token text) returns void
language plpgsql stable security definer set search_path = '' as $$
declare expected text;
begin
  select decrypted_secret into expected from vault.decrypted_secrets where name = 'file_store_job_token';
  if expected is null or p_job_token is distinct from expected then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;

-- What's to be taken out: files over 2 KB still in the database, and in the
-- Inbox only those that were sent. One that didn't work waits longer each
-- time, so it doesn't hold up the others.
create or replace function private.files_waiting()
returns table (kind text, id bigint) language sql stable security definer set search_path = '' as $$
  select x.kind, x.id from (
      select 'task'::text as kind, f.id, f.created_at as at from public.report_files f where octet_length(f.data) > 2048
      union all
      select 'chat', f.id, f.created_at from private.inbox_files f
       where octet_length(f.data) > 2048 and f.size > 2048 and f.message_id is not null
      union all
      select 'form', d.form_id, o.updated_at from private.office_form_files d join private.office_forms o on o.id = d.form_id
       where octet_length(d.data) > 2048) x
    left join private.stored_files s on s.from_table = x.kind and s.from_id = x.id
   where s.id is null or s.tried_at < now() - make_interval(mins => least(10 * greatest(s.tries, 1), 1440))
   order by coalesce(s.tries, 0), x.at, x.id
   limit 1;
$$;

-- A row's contents as they are here, and the file itself.
create or replace function private.file_source(p_kind text, p_id bigint, out raw bytea, out plain bytea)
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_kind = 'task' then
    select data into raw from public.report_files where id = p_id;
    plain := raw;
  elsif p_kind = 'chat' then
    select data into raw from private.inbox_files where id = p_id;
    plain := private.inbox_open_bytes(raw, private.inbox_key());
  else
    select data into raw from private.office_form_files where form_id = p_id;
    plain := raw;
  end if;
end $$;

-- The next stored file that's still at another place than the one in use.
create or replace function private.files_to_move()
returns setof private.stored_files language sql stable security definer set search_path = '' as $$
  select s.* from private.stored_files s join private.file_store_config c on c.place <> s.place
   where s.stored_at is not null and s.drop_after is null
     and (s.moving_to is null or s.tried_at < now() - make_interval(mins => least(10 * greatest(s.tries, 1), 1440)))
   order by case when s.moving_to is null then 0 else s.tries end, s.stored_at, s.id
   limit 1;
$$;

-- The next file to copy, locked: its contents ("body"), or where to read
-- them when it moves from another place ("from"); where to put it, and
-- where to read it back. Null when there's none.
create or replace function public.file_store_next(p_job_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  w record;
  src record;
  s private.stored_files;
  v_place text;
  v_key bytea := extensions.gen_random_bytes(32);
  v_iv bytea := extensions.gen_random_bytes(16);
  v_locked bytea;
begin
  perform private.file_store_check(p_job_token);
  select place into v_place from private.file_store_config where on_now;
  if v_place is null then
    return null;
  end if;
  -- One picks at a time.
  perform pg_advisory_xact_lock(hashtext('file_store'));
  select * into w from private.files_waiting();
  if w.id is null then
    select * into s from private.files_to_move();
    if s.id is null then
      return null;
    end if;
    update private.stored_files set moving_to = v_place, tried_at = now(),
        tries = case when moving_to is null then 1 else tries + 1 end
     where id = s.id;
    if private.file_link('GET', s.place, s.id, 300) is null or private.file_link('PUT', v_place, s.id, 300) is null then
      raise exception 'files_away' using errcode = '55000';
    end if;
    return jsonb_build_object('id', s.id, 'from', private.file_link('GET', s.place, s.id, 300),
      'put', private.file_link('PUT', v_place, s.id, 300), 'get', private.file_link('GET', v_place, s.id, 300));
  end if;
  select * into src from private.file_source(w.kind, w.id);
  v_locked := extensions.encrypt_iv(src.plain, v_key, v_iv, 'aes-cbc/pad:pkcs');
  insert into private.stored_files (place, from_table, from_id, from_sum, key, iv, size, sum, locked_sum, tries)
    values (v_place, w.kind, w.id, extensions.digest(src.raw, 'sha256'), private.inbox_seal_bytes(v_key, private.inbox_key()), v_iv,
            octet_length(src.plain), extensions.digest(src.plain, 'sha256'), extensions.digest(v_locked, 'sha256'), 1)
    on conflict (from_table, from_id) where from_id is not null do update
      set place = excluded.place, from_sum = excluded.from_sum, key = excluded.key, iv = excluded.iv, size = excluded.size, sum = excluded.sum,
          locked_sum = excluded.locked_sum, tries = private.stored_files.tries + 1, tried_at = now(), drop_after = null
    returning * into s;
  if private.file_link('PUT', s.place, s.id, 300) is null then
    raise exception 'files_away' using errcode = '55000';
  end if;
  return jsonb_build_object('id', s.id, 'put', private.file_link('PUT', s.place, s.id, 300),
    'get', private.file_link('GET', s.place, s.id, 300),
    'body', translate(encode(v_locked, 'base64'), E'\n', ''));
end $$;

-- It's there: p_sum is the SHA-256 of what came back when it was read. The
-- database lets go of its copy only if that's what was sent, and the row
-- still has what was copied. True when it did.
create or replace function public.file_store_done(p_job_token text, p_id uuid, p_sum text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  s private.stored_files;
  v_raw bytea;
  v_marker bytea;
begin
  perform private.file_store_check(p_job_token);
  perform pg_advisory_xact_lock(hashtext('file_store'));
  select * into s from private.stored_files where id = p_id and (from_id is not null or moving_to is not null) for update;
  if s.id is null or s.locked_sum is distinct from decode(p_sum, 'hex') then
    return false;
  end if;
  if s.moving_to is not null then
    update private.stored_files set place = s.moving_to, moving_to = null, tries = 0 where id = s.id;
    return true;
  end if;
  if s.from_table = 'task' then
    select data into v_raw from public.report_files where id = s.from_id for update;
  elsif s.from_table = 'chat' then
    select data into v_raw from private.inbox_files where id = s.from_id for update;
  else
    select data into v_raw from private.office_form_files where form_id = s.from_id for update;
  end if;
  if v_raw is null or extensions.digest(v_raw, 'sha256') is distinct from s.from_sum then
    -- Deleted or replaced meanwhile: this copy is no one's.
    update private.stored_files set from_table = null, from_id = null, drop_after = now() where id = s.id;
    return false;
  end if;
  v_marker := private.file_marker(s.token);
  if s.from_table = 'task' then
    update public.report_files set data = v_marker where id = s.from_id;
  elsif s.from_table = 'chat' then
    update private.inbox_files set data = private.inbox_seal_bytes(v_marker, private.inbox_key()) where id = s.from_id;
  else
    update private.office_form_files set data = v_marker where form_id = s.from_id;
  end if;
  update private.stored_files set stored_at = now(), from_table = null, from_id = null, from_sum = null, tries = 0
   where id = s.id;
  return true;
end $$;

-- Which stored files nothing points to any more: kept 30 days more (the
-- nightly copy of the database has only their markers), then deleted.
create or replace function private.file_store_sweep() returns void
language plpgsql security definer set search_path = '' as $$
declare v_used bytea[];
begin
  -- Not while one is being let go of: its row would seem to have no marker.
  perform pg_advisory_xact_lock(hashtext('file_store'));
  lock table private.stored_files in share row exclusive mode;
  if not exists (select 1 from private.stored_files) then
    return;
  end if;
  select coalesce(array_agg(distinct t), '{}') into v_used from (
      select private.file_token(data) t from public.report_files where octet_length(data) = 24
      union all
      select private.file_token(private.inbox_open_bytes(data, private.inbox_key())) from private.inbox_files
       where data is not null and size > 2048 and octet_length(data) <= 1024
      union all
      select private.file_token(data) from private.office_form_files where octet_length(data) = 24) x
   where t is not null;
  update private.stored_files set drop_after = null
   where stored_at is not null and drop_after is not null and token = any (v_used);
  update private.stored_files set drop_after = now() + interval '30 days'
   where stored_at is not null and drop_after is null and token <> all (v_used);
  -- Never finished, and what it was for is gone.
  update private.stored_files s set from_table = null, from_id = null, drop_after = now()
   where s.stored_at is null and s.from_id is not null and s.tried_at < now() - interval '1 hour'
     and not exists (select 1 from public.report_files f where s.from_table = 'task' and f.id = s.from_id and f.data is not null)
     and not exists (select 1 from private.inbox_files f where s.from_table = 'chat' and f.id = s.from_id and f.data is not null)
     and not exists (select 1 from private.office_form_files f where s.from_table = 'form' and f.form_id = s.from_id);
end $$;

-- What's to be deleted from the bucket now, with the links that do it.
create or replace function public.file_store_gone(p_job_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.file_store_check(p_job_token);
  if not exists (select 1 from private.stored_files where drop_after < now()) then
    return '[]';
  end if;
  -- Looked at again right before: nothing in use is ever deleted.
  perform private.file_store_sweep();
  return coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'delete', private.file_link('DELETE', x.place, x.id, 300)))
    from (select id, place from private.stored_files where drop_after < now() order by drop_after limit 50) x), '[]');
end $$;

create or replace function public.file_store_erased(p_job_token text, p_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.file_store_check(p_job_token);
  delete from private.stored_files where id = any (p_ids) and drop_after < now();
end $$;

-- How a run went (null: well), for admins to see.
create or replace function public.file_store_report(p_job_token text, p_problem text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.file_store_check(p_job_token);
  update private.file_store_config set checked_at = now(), problem = left(nullif(btrim(p_problem), ''), 60) where one;
end $$;

-- Wakes the file-store function when there's something for it.
create or replace function private.file_store_wake() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_job text;
begin
  if not (select on_now from private.file_store_config) then
    return;
  end if;
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'file_store_url';
  select decrypted_secret into v_job from vault.decrypted_secrets where name = 'file_store_job_token';
  if v_url is null or v_job is null or v_url !~ '^https://[A-Za-z0-9.-]+/functions/v1/file-store$' then
    return;
  end if;
  if not exists (select 1 from private.files_waiting())
     and not exists (select 1 from private.files_to_move())
     and not exists (select 1 from private.stored_files where drop_after < now()) then
    return;
  end if;
  perform net.http_post(url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-file-job-token', v_job),
    body := '{}'::jsonb, timeout_milliseconds := 60000);
end $$;

do $$
begin
  -- The job's token: made here, kept in Vault, never shown.
  if not exists (select 1 from vault.secrets where name = 'file_store_job_token') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'),
      'file_store_job_token', 'file-store: proves a call came from this database');
  end if;
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('file-store', 'file-store-sweep');
    perform cron.schedule('file-store', '*/5 * * * *', 'select private.file_store_wake()');
    perform cron.schedule('file-store-sweep', '40 0 * * *', 'select private.file_store_sweep()');
  end if;
end $$;

revoke all on function private.file_marker(bytea), private.file_token(bytea), private.file_room(bytea, int),
  private.uri_text(text), private.s3_link(text, text, text, text, text, text, timestamptz, int),
  private.file_link(text, text, uuid, int), private.files_to_move(), private.file_out(bytea, boolean), private.file_store_check(text),
  private.files_waiting(), private.file_source(text, bigint), private.file_store_sweep(), private.file_store_wake(),
  public.file_store_next(text), public.file_store_done(text, uuid, text), public.file_store_gone(text),
  public.file_store_erased(text, uuid[]), public.file_store_report(text, text),
  public.report_file_get(text, bigint, boolean), public.inbox_file_get(text, bigint, boolean),
  public.office_form_get(text, bigint, boolean)
  from public, anon, authenticated;
grant execute on function public.file_store_next(text), public.file_store_done(text, uuid, text),
  public.file_store_gone(text), public.file_store_erased(text, uuid[]), public.file_store_report(text, text)
  to service_role;
grant execute on function public.report_file_get(text, bigint, boolean), public.inbox_file_get(text, bigint, boolean),
  public.office_form_get(text, bigint, boolean) to anon, authenticated;
notify pgrst, 'reload schema';
