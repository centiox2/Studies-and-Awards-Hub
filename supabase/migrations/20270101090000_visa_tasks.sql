-- Visa tasks: "Assign a task › Visa". A visa task is an ordinary task
-- with a client (a Student tracker record), the visa it's for and the
-- client's Google Drive folder, and a checklist of what to look for in
-- that folder.
--
-- * activity_reports.visa: {type, rec, client, folder_id, folder_name,
--   folder_path} set by whoever gives the task; the Drive check adds
--   checked_at and check_error.
-- * Checklist steps can have "match" words: a step with them is a document
--   the Drive check looks for by file name. "auto" marks a tick the check
--   made; only those does it take back. Only whoever gives the task (or
--   its owner) changes match words; any tick a person makes clears "auto".
-- * private.visa_lists: saved document lists per country and visa type.
-- * The google-drive function checks open visa tasks every hour, 8am-7pm
--   Kenya time, Monday to Saturday (cron), and on "Check now".

alter table public.activity_reports add column if not exists visa jsonb;

-- Up to 8 match words (or short phrases), each once, as typed.
create or replace function private.clean_match(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(to_jsonb(c.w) order by c.k), '[]'::jsonb)
    from (select b.w, b.k, row_number() over (order by b.k) n
            from (select distinct on (lower(a.w)) a.w, a.k
                    from (select left(trim(regexp_replace(x #>> '{}', '\s+', ' ', 'g')), 40) w, k
                            from jsonb_array_elements(
                                   case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
                                 with ordinality y(x, k)
                           where jsonb_typeof(x) = 'string') a
                   where length(a.w) > 0
                   order by lower(a.w), a.k) b) c
   where c.n <= 8;
$function$;

-- Steps as before, now keeping "match" (when sent) and "auto".
create or replace function private.clean_checklist(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', left(coalesce(nullif(trim(i->>'id'), ''), md5(i::text || n::text)), 40),
        'text', left(trim(i->>'text'), 300),
        'done', coalesce((i->>'done')::boolean, false))
      || case when s.students <> '[]'::jsonb
           then jsonb_build_object('students', s.students) else '{}'::jsonb end
      || case when s.payments <> '[]'::jsonb
           then jsonb_build_object('payments', s.payments) else '{}'::jsonb end
      || case when jsonb_typeof(i->'match') = 'array'
           then jsonb_build_object('match', private.clean_match(i->'match'))
           else '{}'::jsonb end
      || case when i->>'auto' = 'true' then '{"auto": true}'::jsonb else '{}'::jsonb end
      order by n), '[]'::jsonb)
    from jsonb_array_elements(
           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
         with ordinality x(i, n)
    cross join lateral (
      select
        (select coalesce(jsonb_agg(v order by k), '[]'::jsonb)
           from (select distinct on (lower(trim(st #>> '{}')))
                        to_jsonb(left(trim(st #>> '{}'), 90)) v, k
                   from jsonb_array_elements(
                          case when jsonb_typeof(i->'students') = 'array'
                               then i->'students' else '[]'::jsonb end)
                        with ordinality y(st, k)
                  where jsonb_typeof(st) = 'string'
                    and length(trim(st #>> '{}')) > 0
                  order by lower(trim(st #>> '{}')), k) a
          where k <= 10) students,
        (select coalesce(jsonb_agg(distinct pa), '[]'::jsonb)
           from (select (pv #>> '{}')::bigint pa
                   from jsonb_array_elements(
                          case when jsonb_typeof(i->'payments') = 'array'
                               then i->'payments' else '[]'::jsonb end)
                        with ordinality z(pv, k)
                  where jsonb_typeof(pv) = 'number' and k <= 10) b) payments
    ) s
   where n <= 50
     and jsonb_typeof(i) = 'object'
     and length(trim(coalesce(i->>'text', ''))) > 0;
$function$;

-- What people may not set on steps themselves: match words are kept from
-- before unless the task's owner or whoever gave it sends them (a step
-- without "match", from an older app, keeps its words); "auto" stays only
-- while the tick is the one the Drive check made.
create or replace function private.keep_step_meta(p_role text, p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(
      (n.i - 'match' - 'auto')
      || case when w.words <> '[]'::jsonb
           then jsonb_build_object('match', w.words) else '{}'::jsonb end
      || case when o.i is not null
               and o.i->>'auto' = 'true'
               and o.i->>'done' = 'true'
               and n.i->>'done' = 'true'
           then '{"auto": true}'::jsonb else '{}'::jsonb end
      order by n.k), '[]'::jsonb)
    from jsonb_array_elements(coalesce(p_new, '[]'::jsonb)) with ordinality n(i, k)
    left join lateral (
      select x from jsonb_array_elements(coalesce(p_old, '[]'::jsonb)) x
       where x->>'id' = n.i->>'id' limit 1) o(i) on true
    cross join lateral (
      select private.clean_match(
        case when p_role in ('own', 'assigner') and n.i ? 'match' then n.i->'match'
             else coalesce(o.i->'match', '[]'::jsonb) end) words) w;
$function$;

-- A visa task's details, as given; null when there's nothing.
create or replace function private.clean_visa(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select case when jsonb_typeof(p) <> 'object' then null else nullif(jsonb_strip_nulls(
    jsonb_build_object(
      'type', nullif(left(trim(coalesce(p->>'type', '')), 80), ''),
      'rec', case when coalesce(p->>'rec', '') ~ '^rec[A-Za-z0-9]{3,30}$' then p->>'rec' end,
      'client', nullif(left(trim(coalesce(p->>'client', '')), 120), ''),
      'folder_id', case when coalesce(p->>'folder_id', '') ~ '^[A-Za-z0-9_-]{10,200}$'
                        then p->>'folder_id' end,
      'folder_name', nullif(left(trim(coalesce(p->>'folder_name', '')), 200), ''),
      'folder_path', nullif(left(trim(coalesce(p->>'folder_path', '')), 400), ''))),
    '{}'::jsonb) end;
$function$;

-- report_save: steps keep their match words and Drive ticks; a visa task
-- keeps its visa (only its owner or whoever gave it changes it); the next
-- of a repeating one starts unchecked.
select private.patch_function(
  'public.report_save(text,jsonb)'::regprocedure,
  array[
    array[
$o$    else coalesce(before.checklist, '[]'::jsonb) end;$o$,
$n$    else coalesce(before.checklist, '[]'::jsonb) end;
  v_checklist := private.keep_step_meta(
    case when rid is null then 'own' when v_role = 'helper' then 'doer' else v_role end,
    case when rid is null then '[]'::jsonb else before.checklist end,
    v_checklist);$n$],
    array[
$o$due_time, opened_at, checklist, reviewer_id, countries, more_reviewers)$o$,
$n$due_time, opened_at, checklist, reviewer_id, countries, more_reviewers, visa)$n$],
    array[
$o$private.clean_countries(p_report->'countries'), v_more)$o$,
$n$private.clean_countries(p_report->'countries'), v_more,
        private.clean_visa(p_report->'visa'))$n$],
    array[
$o$        countries = case when p_report ? 'countries'$o$,
$n$        visa = case when p_report ? 'visa' and v_role in ('own', 'assigner')
                    then private.clean_visa(p_report->'visa') || coalesce(
                      case when before.visa->>'folder_id'
                                = private.clean_visa(p_report->'visa')->>'folder_id'
                           then jsonb_strip_nulls(jsonb_build_object(
                             'checked_at', before.visa->'checked_at',
                             'check_error', before.visa->'check_error')) end,
                      '{}'::jsonb)
                    else before.visa end,
        countries = case when p_report ? 'countries'$n$],
    array[
$o$        countries, more_reviewers)
      values (saved.user_id$o$,
$n$        countries, more_reviewers, visa)
      values (saved.user_id$n$],
    array[
$o$saved.reviewer_id, saved.countries, saved.more_reviewers)$o$,
$n$saved.reviewer_id, saved.countries, saved.more_reviewers,
        saved.visa - 'checked_at' - 'check_error')$n$],
    array[
$o$jsonb_agg(i || '{"done": false}'::jsonb)$o$,
$n$jsonb_agg((i - 'auto') || '{"done": false}'::jsonb)$n$]
  ]
);

-- report_checklist: the same rules for steps saved on their own.
select private.patch_function(
  'public.report_checklist(text,bigint,jsonb)'::regprocedure,
  array[array[
$o$  perform private.check_steps(case when v_role = 'helper' then 'doer' else v_role end,
    r.checklist, v_new);$o$,
$n$  perform private.check_steps(case when v_role = 'helper' then 'doer' else v_role end,
    r.checklist, v_new);
  v_new := private.keep_step_meta(
    case when v_role = 'helper' then 'doer' else v_role end, r.checklist, v_new);$n$]]
);

-- Saved document lists: one per country and visa type.
create table if not exists private.visa_lists (
  id bigint generated always as identity primary key,
  country text not null,
  visa_type text not null check (length(visa_type) between 1 and 80),
  items jsonb not null default '[]'::jsonb,
  updated_by bigint references private.app_users (id) on delete set null,
  updated_at timestamptz not null default now()
);
create unique index if not exists visa_lists_country_type
  on private.visa_lists (country, lower(visa_type));
alter table private.visa_lists enable row level security;

-- A list's items: [{text, match}] (up to 50; match words optional).
create or replace function private.clean_visa_items(p jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(
      jsonb_build_object('text', left(trim(i->>'text'), 300))
      || case when private.clean_match(i->'match') <> '[]'::jsonb
           then jsonb_build_object('match', private.clean_match(i->'match'))
           else '{}'::jsonb end
      order by n), '[]'::jsonb)
    from jsonb_array_elements(
           case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end)
         with ordinality x(i, n)
   where n <= 50
     and jsonb_typeof(i) = 'object'
     and length(trim(coalesce(i->>'text', ''))) > 0;
$function$;

create or replace function private.visa_list_json(l private.visa_lists)
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  select jsonb_build_object(
    'id', l.id, 'country', l.country, 'type', l.visa_type, 'items', l.items,
    'updated_at', l.updated_at,
    'updated_by_name', (select full_name from private.app_users where id = l.updated_by));
$function$;

-- Everyone who sees tasks can use the lists.
create or replace function public.visa_lists(p_token text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
begin
  perform private.require_page(p_token, 'dailyReports');
  return coalesce((
    select jsonb_agg(private.visa_list_json(l) order by l.country, lower(l.visa_type))
      from private.visa_lists l), '[]'::jsonb);
end $function$;

-- Whoever can give tasks saves lists: by id, else by country and type
-- (the same country and type replaces that list).
create or replace function public.visa_list_save(p_token text, p jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_id bigint := nullif(p->>'id', '')::bigint;
  v_country text := (private.clean_countries(jsonb_build_array(p->>'country')))[1];
  v_type text := left(trim(regexp_replace(coalesce(p->>'type', ''), '\s+', ' ', 'g')), 80);
  v_items jsonb := private.clean_visa_items(p->'items');
  saved private.visa_lists;
begin
  perform private.require_page(p_token, 'dailyReports');
  if not private.can_assign(me) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if v_country is null then
    raise exception 'bad_country' using errcode = '22023';
  end if;
  if length(v_type) = 0 then
    raise exception 'visa_type_required' using errcode = '22023';
  end if;
  if v_items = '[]'::jsonb then
    raise exception 'visa_items_required' using errcode = '22023';
  end if;
  begin
    if v_id is not null then
      update private.visa_lists
         set country = v_country, visa_type = v_type, items = v_items,
             updated_by = me, updated_at = now()
       where id = v_id
       returning * into saved;
      if saved.id is null then
        raise exception 'unknown_list' using errcode = '22023';
      end if;
    else
      insert into private.visa_lists (country, visa_type, items, updated_by)
        values (v_country, v_type, v_items, me)
        on conflict (country, lower(visa_type)) do update
          set visa_type = excluded.visa_type, items = excluded.items,
              updated_by = me, updated_at = now()
        returning * into saved;
    end if;
  exception when unique_violation then
    raise exception 'visa_list_exists' using errcode = '22023';
  end;
  return private.visa_list_json(saved);
end $function$;

create or replace function public.visa_list_delete(p_token text, p_id bigint)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
  perform private.require_page(p_token, 'dailyReports');
  if not private.can_assign(private.token_user(p_token)) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from private.visa_lists where id = p_id;
end $function$;

revoke all on function public.visa_lists(text) from public;
revoke all on function public.visa_list_save(text, jsonb) from public;
revoke all on function public.visa_list_delete(text, bigint) from public;
grant execute on function public.visa_lists(text) to anon, authenticated;
grant execute on function public.visa_list_save(text, jsonb) to anon, authenticated;
grant execute on function public.visa_list_delete(text, bigint) to anon, authenticated;

-- File names as words: "JanePassport_scan-2.pdf" -> " jane passport scan 2 pdf ".
create or replace function private.visa_words(t text)
returns text
language sql
immutable
set search_path to ''
as $function$
  select ' ' || trim(regexp_replace(
    lower(regexp_replace(coalesce(t, ''), '([a-z])([A-Z])', '\1 \2', 'g')),
    '[^a-z0-9]+', ' ', 'g')) || ' ';
$function$;

-- Whether any of [p_names] (already as visa_words) has a word starting
-- with one of [p_match] ("statement" finds "Bank statements.pdf").
create or replace function private.visa_found(p_names text[], p_match jsonb)
returns boolean
language sql
immutable
set search_path to ''
as $function$
  select exists (
    select 1
      from jsonb_array_elements_text(
             case when jsonb_typeof(p_match) = 'array' then p_match else '[]'::jsonb end) m(w)
      cross join lateral (select trim(private.visa_words(m.w)) w) q
      join unnest(coalesce(p_names, '{}')) n(name)
        on q.w <> '' and position(' ' || q.w in n.name) > 0);
$function$;

-- Open visa tasks with a folder: the ones checked longest ago first.
create or replace function public.drive_visa_due(p_limit integer)
returns jsonb
language sql
security definer
set search_path to ''
as $function$
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'folder_id', t.folder_id)), '[]'::jsonb)
    from (select r.id, r.visa->>'folder_id' folder_id
            from public.activity_reports r
           where r.visa ? 'folder_id'
             and r.status <> 'done'
             and r.review in ('none', 'returned')
             and exists (select 1 from jsonb_array_elements(r.checklist) i
                          where jsonb_array_length(coalesce(i->'match', '[]'::jsonb)) > 0)
           order by r.visa->>'checked_at' nulls first, r.id
           limit least(greatest(coalesce(p_limit, 100), 1), 500)) t;
$function$;

-- "Check now": a visa task someone can see, with its folder.
create or replace function public.drive_visa_task(p_token text, p_report bigint)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report;
  if r.id is null or not private.can_see_task(me, r) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  if not coalesce(r.visa ? 'folder_id', false) then
    raise exception 'no_visa_folder' using errcode = '22023';
  end if;
  return jsonb_build_object('id', r.id, 'folder_id', r.visa->>'folder_id');
end $function$;

-- The Drive check's result for one task: the file names in its folder
-- (with the folders they're in), or why it couldn't look. Ticks document
-- steps whose file is there; takes back only its own ticks whose file has
-- gone. A task sent for review, approved or done is left as it is.
create or replace function public.drive_visa_apply(p_report bigint, p_names jsonb, p_error text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  r public.activity_reports;
  saved public.activity_reports;
  v_names text[];
  v_new jsonb;
  v_error text := nullif(left(trim(coalesce(p_error, '')), 40), '');
  v_visa jsonb;
begin
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null or r.visa is null then
    return null;
  end if;
  if r.status = 'done' or r.review not in ('none', 'returned') then
    return private.report_json(r);
  end if;
  v_new := r.checklist;
  if v_error is null then
    select coalesce(array_agg(private.visa_words(x)), '{}') into v_names
      from (select x from jsonb_array_elements_text(
                     case when jsonb_typeof(p_names) = 'array' then p_names else '[]'::jsonb end) x
             limit 3000) a;
    select coalesce(jsonb_agg(
        case
          when jsonb_array_length(coalesce(i->'match', '[]'::jsonb)) = 0 then i
          when private.visa_found(v_names, i->'match') then
            case when i->>'done' = 'true' then i
                 else i || '{"done": true, "auto": true}'::jsonb end
          when i->>'auto' = 'true' then (i - 'auto') || '{"done": false}'::jsonb
          else i end
        order by k), '[]'::jsonb)
      into v_new
      from jsonb_array_elements(r.checklist) with ordinality c(i, k);
  end if;
  v_visa := (r.visa - 'check_error') || jsonb_build_object('checked_at', now())
    || case when v_error is null then '{}'::jsonb
            else jsonb_build_object('check_error', v_error) end;
  if v_new is distinct from r.checklist
     or (r.visa->>'check_error') is distinct from v_error then
    update public.activity_reports
       set checklist = v_new, visa = v_visa, updated_at = now()
     where id = r.id
     returning * into saved;
    if v_new is distinct from r.checklist then
      insert into public.activity_changes (report_id, changed_by, action, before, after)
        values (r.id, null, 'edited', to_jsonb(r), to_jsonb(saved));
    end if;
  else
    update public.activity_reports set visa = v_visa where id = r.id
     returning * into saved;
  end if;
  return private.report_json(saved);
end $function$;

-- The key the hourly job shows the google-drive function.
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'drive_job_key') then
    perform vault.create_secret(
      replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
      'drive_job_key', 'google-drive: the hourly visa check''s key');
  end if;
  if not exists (select 1 from vault.secrets where name = 'drive_function_url') then
    perform vault.create_secret(
      'https://dpmluuckgstycdctqwym.supabase.co/functions/v1/google-drive',
      'drive_function_url', 'google-drive function address (hourly visa check)');
  end if;
end $$;

create or replace function public.drive_job_ok(p_key text)
returns boolean
language sql
security definer
set search_path to ''
as $function$
  select coalesce(length(p_key) >= 32 and exists (
    select 1 from vault.decrypted_secrets
     where name = 'drive_job_key' and decrypted_secret = p_key), false);
$function$;

-- The hourly check: asks the google-drive function to look, when Drive is
-- connected and there's a visa task to check.
create or replace function private.drive_visa_dispatch()
returns void
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_key text;
  v_url text;
begin
  if not exists (select 1 from private.drive_account
                  where secret_id is not null and root_id is not null) then
    return;
  end if;
  if public.drive_visa_due(1) = '[]'::jsonb then
    return;
  end if;
  select decrypted_secret into v_key from vault.decrypted_secrets where name = 'drive_job_key';
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'drive_function_url';
  if v_key is null or v_url is null then
    return;
  end if;
  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-drive-job', v_key),
    body := '{"action": "visa_job"}'::jsonb,
    timeout_milliseconds := 150000);
end $function$;

revoke all on function private.drive_visa_dispatch() from public, anon, authenticated;

-- Every hour from 8am to 7pm Kenya time (UTC+3), Monday to Saturday.
select cron.schedule('drive-visa-check', '0 5-16 * * 1-6',
  'select private.drive_visa_dispatch()');

-- Only the edge function (service role) calls these.
do $$
declare
  fn text;
begin
  foreach fn in array array[
    'public.drive_visa_due(integer)',
    'public.drive_visa_task(text, bigint)',
    'public.drive_visa_apply(bigint, jsonb, text)',
    'public.drive_job_ok(text)'
  ] loop
    execute format('revoke all on function %s from public, anon, authenticated', fn);
    execute format('grant execute on function %s to service_role', fn);
  end loop;
end $$;
