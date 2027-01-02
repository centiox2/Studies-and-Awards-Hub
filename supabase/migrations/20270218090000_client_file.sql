-- One client file (4.0, docs/client-file.md): who is who across the tables,
-- and how far each client is on the way from enquiry to departure.
--
-- * A client is one person. Their records stay where they are, in the
--   tables, and are linked to them here. Nothing is ever written to a table
--   or to Airtable.
-- * The same full name is linked by itself, unless a phone number, an e-mail
--   or a date of birth speaks against it. A name that is only close is asked
--   about first, and the answer is remembered.
-- * Everything sent is put together for the person asking: a table they
--   can't open, or a column they may not see, is left out here.
-- * Which column means what is a list (private.client_columns) that an admin
--   can change, so a renamed column needs no new version.
-- Safe to run again.

create extension if not exists fuzzystrmatch with schema extensions;

-- ---- 1. What is kept ---------------------------------------------------------------

create table if not exists private.client_columns (
  field_id bigint primary key references private.grid_fields (id) on delete cascade,
  means text not null check (means in ('name', 'phone', 'email', 'born', 'contact',
    'country', 'status', 'enquiry', 'applied', 'offer', 'fees', 'coe', 'lodged',
    'decision', 'departed'))
);

-- How far each table was read.
create table if not exists private.client_tables (
  table_id bigint primary key references private.grid_tables (id) on delete cascade,
  seen bigint not null default 0
);

create table if not exists private.clients (
  id bigint generated always as identity primary key,
  name text not null default '',
  words text[] not null default '{}',
  -- The name's letters in order, for a space in another place.
  letters text not null default '',
  phones text[] not null default '{}',
  emails text[] not null default '{}',
  born date,
  contact_id bigint references private.app_users (id) on delete set null,
  -- How far they are, from everything known; for counting only.
  step text not null default '',
  outcome text not null default '',
  beside text not null default '',
  country text not null default '',
  step_on date,
  updated_at timestamptz not null default now()
);
create index if not exists clients_words_idx on private.clients using gin (words);
create index if not exists clients_phones_idx on private.clients using gin (phones);
create index if not exists clients_letters_idx on private.clients (letters);
create index if not exists clients_contact_idx on private.clients (contact_id);

create table if not exists private.client_records (
  table_id bigint not null references private.grid_tables (id) on delete cascade,
  rec text not null,
  client_id bigint not null references private.clients (id) on delete cascade,
  -- The name it was linked by.
  key text not null default '',
  how text not null default 'name' check (how in ('name', 'said')),
  by_id bigint references private.app_users (id) on delete set null,
  at timestamptz not null default now(),
  primary key (table_id, rec)
);
create index if not exists client_records_client_idx on private.client_records (client_id);
create index if not exists client_records_key_idx on private.client_records (key);

-- Two that may be one person, and what was said about it.
create table if not exists private.client_pairs (
  a bigint not null references private.clients (id) on delete cascade,
  b bigint not null references private.clients (id) on delete cascade,
  state text not null default 'ask' check (state in ('ask', 'unsure', 'different')),
  why text not null default '',
  by_id bigint references private.app_users (id) on delete set null,
  at timestamptz not null default now(),
  primary key (a, b),
  check (a < b)
);
create index if not exists client_pairs_b_idx on private.client_pairs (b);

-- What was put together, so that it can be taken apart again.
create table if not exists private.client_merges (
  id bigint generated always as identity primary key,
  kept bigint not null,
  records jsonb not null,
  by_id bigint references private.app_users (id) on delete set null,
  at timestamptz not null default now(),
  undone_at timestamptz
);

alter table private.client_columns enable row level security;
alter table private.client_tables enable row level security;
alter table private.clients enable row level security;
alter table private.client_records enable row level security;
alter table private.client_pairs enable row level security;
alter table private.client_merges enable row level security;
revoke all on private.client_columns, private.client_tables, private.clients,
  private.client_records, private.client_pairs, private.client_merges
  from public, anon, authenticated;

-- The columns as they're called today. (A sponsor or a parent isn't the
-- client: their columns aren't here.)
insert into private.client_columns (field_id, means)
select f.id, v.means
  from (values
    ('student tracker', 'student name', 'name'),
    ('student tracker', 'poc', 'contact'),
    ('student tracker', 'status', 'status'),
    ('student tracker', 'application date', 'applied'),
    ('student tracker', 'offer letter received', 'offer'),
    ('student tracker', 'fee payment', 'fees'),
    ('student tracker', 'coe date', 'coe'),
    ('student tracker', 'visa lodge date', 'lodged'),
    ('applications tracker', 'student name', 'name'),
    ('applications tracker', 'country', 'country'),
    ('applications tracker', 'poc', 'contact'),
    ('applications tracker', 'status', 'status'),
    ('applications tracker', 'app submitted date', 'applied'),
    ('applications tracker', 'offer letter received date', 'offer'),
    ('applications tracker', 'coe /cas issue date', 'coe'),
    ('student onboarding tracker', 'student name', 'name'),
    ('student onboarding tracker', 'student phone number', 'phone'),
    ('student onboarding tracker', 'student email', 'email'),
    ('student onboarding tracker', 'poc assigned', 'contact'),
    ('student onboarding tracker', 'date and time', 'enquiry'),
    ('medicals/gsr/visa/coe tracker', 'student name', 'name'),
    ('medicals/gsr/visa/coe tracker', 'coe date', 'coe'),
    ('medicals/gsr/visa/coe tracker', 'visa lodge date', 'lodged'),
    ('medicals/gsr/visa/coe tracker', 'status 1', 'status'),
    ('medicals/gsr/visa/coe tracker', 'status 2', 'status'),
    ('medicals/gsr/visa/coe tracker', 'status 3', 'status'),
    ('visa allocation tracker', 'student name', 'name'),
    ('visa allocation tracker', 'visa status', 'status'),
    ('student referrals tracker 2026', 'name', 'name'),
    ('student referrals tracker 2026', 'country', 'country'),
    ('student referrals tracker 2026', 'contact', 'phone'),
    ('masomo welfare tracker 2026', 'student name', 'name'),
    ('bank statement tracker', 'name of student', 'name'),
    ('documentation tracker', 'students name', 'name'),
    ('compliance and verification tracker', 'student name', 'name'),
    ('gsr/sop tracker', 'name', 'name'),
    ('daily updates welfare tracker', 'name of student', 'name'),
    ('sacco statement tracker', 'student', 'name'),
    ('combined bank statement tracker', 'student''s name', 'name'),
    ('masomo welfare 2026 a/c building clients', 'name of student', 'name'),
    ('masomo welfare bank statement per day tracker', 'name of student', 'name'),
    ('skilled visa clients', 'applicant name', 'name'),
    ('skilled visa clients', 'client whatsapp number', 'phone'),
    ('skilled visa clients', 'dob applicant', 'born')
  ) v(tbl, col, means)
  join private.grid_tables g on lower(btrim(g.name)) = v.tbl and g.practice_of is null
  join private.grid_fields f on f.table_id = g.id and f.deleted_at is null
                            and lower(btrim(f.name)) = v.col
on conflict (field_id) do nothing;

-- ---- 2. Names ------------------------------------------------------------------------

-- The words of a name: small letters, no accents, signs or titles, each once
-- and in order. None when it holds two people, or isn't a name.
create or replace function private.client_words(p_name text)
returns text[] language plpgsql immutable set search_path = '' as $$
declare
  n text := lower(regexp_replace(normalize(coalesce(p_name, ''), NFKD), '[\u0300-\u036f]', '', 'g'));
  v text[];
begin
  n := btrim(regexp_replace(n, '\([^)]*\)', ' ', 'g'), E' \n\r\t');
  if n ~ '[/&+;\n]' or n ~ '\m(and|na)\M' then return '{}'; end if;
  n := regexp_replace(n, '[''’‘`´]', '', 'g');
  select coalesce(array_agg(distinct w order by w), '{}') into v
    from regexp_split_to_table(regexp_replace(n, '[^[:alpha:]]+', ' ', 'g'), ' +') w
   where w <> '' and w not in ('mr', 'mrs', 'ms', 'miss', 'dr', 'prof', 'eng', 'rev');
  if cardinality(v) > 6 then return '{}'; end if;
  return v;
end $$;

-- Its letters in order: "Wan Jiru" and "Wanjiru" are the same.
create or replace function private.client_letters(p_words text[])
returns text language sql immutable set search_path = '' as $$
  select coalesce(string_agg(c, '' order by c), '')
    from regexp_split_to_table(array_to_string(p_words, ''), '') c $$;

-- Whether two names are close enough to ask, and why: 'same', 'spaces',
-- 'short' (a name more on one side), 'spelling'. Null: no.
create or replace function private.client_near(a text[], b text[])
returns text language plpgsql immutable set search_path = '' as $$
declare
  ra text[] := array(select unnest(a) except select unnest(b));
  rb text[] := array(select unnest(b) except select unnest(a));
  shared int := cardinality(a) - cardinality(ra);
  x text;
  y text;
begin
  if cardinality(a) < 2 or cardinality(b) < 2 then return null; end if;
  if cardinality(ra) = 0 and cardinality(rb) = 0 then return 'same'; end if;
  if private.client_letters(a) = private.client_letters(b) then return 'spaces'; end if;
  if (cardinality(ra) = 0 or cardinality(rb) = 0) and shared >= 2 then return 'short'; end if;
  if cardinality(ra) = 1 and cardinality(rb) = 1 and shared >= 1 then
    x := ra[1]; y := rb[1];
    if (length(x) = 1 and left(y, 1) = x) or (length(y) = 1 and left(x, 1) = y) then
      return 'short';
    end if;
    if least(length(x), length(y)) >= 3 and extensions.levenshtein(left(x, 60), left(y, 60))
         <= (case when least(length(x), length(y)) < 6 then 1 else 2 end) then
      return 'spelling';
    end if;
  end if;
  return null;
end $$;

-- Telephone numbers in a text: the last nine figures of each.
create or replace function private.client_phones(p text)
returns text[] language sql immutable set search_path = '' as $$
  select coalesce(array_agg(distinct right(d, 9)), '{}')
    from (select regexp_replace(m[1], '[^0-9]', '', 'g') as d
            from regexp_matches(coalesce(p, ''), '(\+?[0-9][0-9 ().-]{7,18}[0-9])', 'g') m) x
   where length(d) between 9 and 15 $$;

-- A cell in words.
create or replace function private.client_cell(f private.grid_fields, p_cells jsonb)
returns text language sql immutable set search_path = '' as $$
  select private.airtable_text(private.grid_to_airtable(f, p_cells -> f.id::text)) $$;

-- A date out of a cell; of a moment, the day in Nairobi.
create or replace function private.client_day(p text)
returns date language plpgsql stable set search_path = '' as $$
begin
  if p ~ '^\d{4}-\d\d-\d\d$' then return p::date; end if;
  if p ~ '^\d{4}-\d\d-\d\dT' then
    return (p::timestamptz at time zone 'Africa/Nairobi')::date;
  end if;
  return null;
exception when others then
  return null; -- (30 February.)
end $$;

-- ---- 3. Who is who ------------------------------------------------------------------

-- What a record says about the person.
create or replace function private.client_says(p_table bigint, p_cells jsonb,
  out name text, out phones text[], out emails text[], out born date, out contact text)
language sql stable security definer set search_path = '' as $$
  select coalesce(max(v) filter (where c.means = 'name'), ''),
         private.client_phones(string_agg(v, E'\n') filter (where c.means = 'phone')),
         coalesce(array_agg(lower(v)) filter (where c.means = 'email' and v like '%_@_%'), '{}'),
         private.client_day(max(v) filter (where c.means = 'born')),
         coalesce(max(v) filter (where c.means = 'contact'), '')
    from private.client_columns c
    join private.grid_fields f on f.id = c.field_id and f.table_id = p_table and f.deleted_at is null
    cross join lateral (select private.airtable_text(private.grid_to_airtable(f, p_cells -> f.id::text),
                                                     c.means = 'name') as v) x
   where c.means in ('name', 'phone', 'email', 'born', 'contact') and v <> '' $$;

-- Something speaks against it being the same person.
create or replace function private.client_differs(c private.clients,
  p_phones text[], p_emails text[], p_born date)
returns boolean language sql immutable set search_path = '' as $$
  select coalesce(c.born <> p_born, false)
      or (cardinality(c.phones) > 0 and cardinality(p_phones) > 0
          and not c.phones && p_phones and not c.emails && p_emails)
      or (cardinality(c.emails) > 0 and cardinality(p_emails) > 0
          and not c.emails && p_emails and not c.phones && p_phones) $$;

-- The client's own facts, from the records they have now. Without any left
-- the client goes.
create or replace function private.client_refresh(p_client bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  r record;
begin
  if p_client is null then return; end if;
  -- (The name as the student tracker has it; else the fullest.)
  with x as (
    select s.*, t.airtable_id = (select table_id from private.student_config where id = 1) as main,
           cr.table_id
      from private.client_records cr
      join private.grid_tables t on t.id = cr.table_id
      join private.grid_rows g on g.table_id = cr.table_id and g.rec = cr.rec and g.deleted_at is null
      cross join lateral private.client_says(cr.table_id, g.cells) s
     where cr.client_id = p_client)
  select (select btrim(regexp_replace(name, '\s+', ' ', 'g')) from x where name <> ''
           order by coalesce(main, false) desc, cardinality(private.client_words(name)) desc,
                    length(name) desc, table_id limit 1) as name,
         (select coalesce(array_agg(distinct p), '{}') from x, unnest(x.phones) p) as phones,
         (select coalesce(array_agg(distinct e), '{}') from x, unnest(x.emails) e) as emails,
         (select min(born) from x) as born,
         (select private.student_contact_user((private.student_contact_name(contact)).name)
            from x where contact <> ''
           order by coalesce(main, false) desc, table_id limit 1) as contact,
         (select count(*) from x) as n
    into r;
  if r.n = 0 then
    delete from private.clients c where c.id = p_client
      and not exists (select 1 from private.client_records cr where cr.client_id = p_client);
    return;
  end if;
  update private.clients c set name = coalesce(r.name, ''),
      words = private.client_words(r.name), letters = private.client_letters(private.client_words(r.name)),
      phones = r.phones, emails = r.emails, born = r.born, contact_id = r.contact, updated_at = now()
   where c.id = p_client;
end $$;

-- Asks about everyone this client could be.
create or replace function private.client_ask(p_client bigint)
returns void language sql security definer set search_path = '' as $$
  insert into private.client_pairs (a, b, why)
  select least(c.id, o.id), greatest(c.id, o.id), w.why
    from private.clients c
    join private.clients o on o.id <> c.id
     and (o.words && c.words or o.letters = c.letters)
    cross join lateral (select coalesce(private.client_near(c.words, o.words),
      case when o.phones && c.phones and o.words && c.words then 'phone' end) as why) w
   where c.id = p_client and w.why is not null
  on conflict (a, b) do nothing $$;

-- Links one record, by its name. Returns its client.
create or replace function private.client_place(p_table bigint, p_rec text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  g private.grid_rows;
  now_at private.client_records;
  s record;
  v_key text := '';
  v_found bigint[];
  v_client bigint;
begin
  select * into g from private.grid_rows where table_id = p_table and rec = p_rec;
  select * into now_at from private.client_records where table_id = p_table and rec = p_rec;
  if g.id is not null and g.deleted_at is null then
    select * into s from private.client_says(p_table, g.cells);
    v_key := array_to_string(private.client_words(s.name), ' ');
    if v_key not like '% %' then v_key := ''; end if; -- One name is too little to go on.
  end if;

  if now_at.client_id is not null then
    -- What somebody said stays, whatever the name becomes.
    if now_at.how = 'said' or now_at.key = v_key then
      perform private.client_refresh(now_at.client_id);
      return now_at.client_id;
    end if;
    delete from private.client_records where table_id = p_table and rec = p_rec;
    perform private.client_refresh(now_at.client_id);
  end if;
  if v_key = '' then return null; end if;

  select array_agg(distinct c.id) into v_found
    from private.client_records r join private.clients c on c.id = r.client_id
   where r.key = v_key and not private.client_differs(c, s.phones, s.emails, s.born);
  if cardinality(v_found) = 1 then
    v_client := v_found[1];
  else
    insert into private.clients (name) values (s.name) returning id into v_client;
  end if;
  insert into private.client_records (table_id, rec, client_id, key)
    values (p_table, p_rec, v_client, v_key);
  perform private.client_refresh(v_client);
  if v_found is null or cardinality(v_found) <> 1 then
    perform private.client_ask(v_client);
  end if;
  return v_client;
end $$;

-- ---- 4. The path ------------------------------------------------------------------------

create or replace function private.client_steps()
returns text[] language sql immutable set search_path = '' as $$
  select array['enquiry', 'applied', 'offer', 'fees', 'coe', 'lodged', 'decision', 'departed'] $$;

-- What a status says: the step that is done, how the visa went, lodged once
-- more, or something beside the path.
create or replace function private.client_status(p text,
  out step text, out outcome text, out again boolean, out beside text)
language sql immutable set search_path = '' as $$
  select case
      when s ~ '^departed' then 'departed'
      when s ~ 'visa granted|^denied$|visa (denied|refused)' then 'decision'
      when s ~ '(visa )?lo(dg|gd)ed|^awaiting visa$|awaiting visa (outcome|decision)|visa outcome|^s56' then 'lodged'
      when s ~ '(coe|cas|pal) +issued|^archived - coe|coe received' then 'coe'
      when s ~ '^awaiting (new )?(coe|cas|loa)' then 'fees'
      when s ~ '^(conditional )?offer letter|^offer stage|sign offer|^to pay school fees|gte doc|gte outcome' then 'offer'
      when s ~ '(a|^)waiting (for )?offer' then 'applied' end,
    case when s ~ 'visa granted' then 'granted'
         when s ~ '^denied$|visa (denied|refused)' then 'refused' end,
    s ~ 're-? ?lodge|redo visa',
    case when s ~ 'withdraw|drop ?out' then 'withdrawn'
         when s ~ 'refund' then 'refunded'
         when s ~ 'on hold|^paused' then 'hold' end
    from (select lower(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g'))) as s) x $$;

-- Whether [p_user] may see this record here.
create or replace function private.client_may(p_user bigint, p_table bigint, p_rec text)
returns boolean language sql stable security definer set search_path = '' as $$
  select private.grid_level(p_user, p_table) > 0
      or (private.may_see_student(p_user, p_rec) and exists (
            select 1 from private.grid_tables t join private.student_config c on c.table_id = t.airtable_id
             where t.id = p_table and c.id = 1)) $$;

-- How far a client is, from what [p_user] may see (null: from everything).
-- Null when nothing says they're on the way.
-- {country, others, beside, step, outcome, on, attempts: [{steps: [{step,
--  state: done|now|next, on, from: [{table, on}]}], outcome}]}
create or replace function private.client_path(p_client bigint, p_user bigint default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  steps constant text[] := private.client_steps();
  facts jsonb;
  v_country text;
  v_others jsonb;
  v_beside text;
  v_outcome text := '';
  v_again boolean;
  v_reached int;
  v_lodged date[] := '{}';
  v_tries int;
  d date;
  i int;
  n int;
  v_from jsonb;
  v_on date;
  v_state text;
  v_list jsonb;
  v_attempts jsonb := '[]';
  v_last date;
  v_step_on date;
begin
  with recs as (
    select cr.table_id, cr.rec, t.name as tbl, g.cells,
           case when p_user is null then 3 else private.grid_level(p_user, cr.table_id) end as level
      from private.client_records cr
      join private.grid_tables t on t.id = cr.table_id and t.archived_at is null
      join private.grid_rows g on g.table_id = cr.table_id and g.rec = cr.rec and g.deleted_at is null
     where cr.client_id = p_client
       and (p_user is null or private.client_may(p_user, cr.table_id, cr.rec))
  ), cells as (
    select r.table_id, r.rec, r.tbl, c.means, x.v
      from recs r
      join private.grid_fields f on f.table_id = r.table_id and f.deleted_at is null
      join private.client_columns c on c.field_id = f.id
      cross join lateral (select private.client_cell(f, r.cells) as v) x
     where x.v <> '' and (r.level >= 3 or not f.sensitive)
       and c.means not in ('name', 'phone', 'email', 'born', 'contact')
  ), one as (
    select table_id, rec, tbl, means as step, private.client_day(v) as "on",
           null::text as outcome, false as again, null::text as beside
      from cells where means = any (steps) and private.client_day(v) is not null
    union all
    select c.table_id, c.rec, c.tbl, s.step, null, s.outcome, s.again, s.beside
      from cells c cross join lateral private.client_status(c.v) s
     where c.means = 'status' and (s.step is not null or s.again or s.beside is not null)
  ), land as (
    select table_id, rec, max(case lower(btrim(v)) when 'newzealand' then 'New Zealand'
                                when 'uk' then 'UK' else initcap(btrim(v)) end) as country
      from cells where means = 'country' group by 1, 2
  )
  select coalesce(jsonb_agg(jsonb_build_object('t', o.table_id, 'tbl', o.tbl, 'rec', o.rec,
           'step', o.step, 'n', array_position(steps, o.step), 'on', o."on", 'outcome', o.outcome,
           'again', o.again, 'beside', o.beside, 'country', l.country)), '[]')
    into facts
    from one o left join land l using (table_id, rec);

  -- The country they are furthest with; then the one last worked on.
  select f->>'country' into v_country from jsonb_array_elements(facts) f
   where f->>'country' is not null
   group by 1 order by bool_and(f->>'beside' is not null), max((f->>'n')::int) desc nulls last,
     max(f->>'on') desc nulls last, 1 limit 1;
  select jsonb_agg(distinct f->'country') into v_others from jsonb_array_elements(facts) f
   where f->>'country' <> v_country;
  select coalesce(jsonb_agg(f), '[]') into facts from jsonb_array_elements(facts) f
   where f->>'country' is null or f->>'country' = v_country;

  select max((f->>'n')::int), coalesce(bool_or((f->>'again')::boolean), false),
         case when bool_or(f->>'outcome' = 'granted') then 'granted'
              when bool_or(f->>'outcome' = 'refused') then 'refused' else '' end
    into v_reached, v_again, v_outcome from jsonb_array_elements(facts) f;
  if v_reached is null then return null; end if;
  -- (The student tracker's word first: it is about the person, the others
  -- about one application.)
  select f->>'beside' into v_beside from jsonb_array_elements(facts) f
    join private.grid_tables t on t.id = (f->>'t')::bigint
    join private.student_config c on c.id = 1 and c.table_id = t.airtable_id
   where f->>'beside' is not null limit 1;
  if v_beside is null and not exists (
      select 1 from jsonb_array_elements(facts) f join private.grid_tables t on t.id = (f->>'t')::bigint
        join private.student_config c on c.id = 1 and c.table_id = t.airtable_id) then
    select f->>'beside' into v_beside from jsonb_array_elements(facts) f
     where f->>'beside' is not null limit 1;
  end if;

  -- Lodged more than a month apart is lodged again, after a refusal.
  for d in select distinct (f->>'on')::date from jsonb_array_elements(facts) f
            where f->>'step' = 'lodged' and f->>'on' is not null order by 1 loop
    if cardinality(v_lodged) = 0 or d > v_last + 30 then v_lodged := v_lodged || d; end if;
    v_last := d;
  end loop;
  v_tries := greatest(1, cardinality(v_lodged), case when v_again then 2 else 1 end);
  if v_again and v_outcome = 'refused' then v_outcome := ''; end if; -- (Of the time before.)

  for n in 1..v_tries loop
    v_list := '[]';
    for i in 1..cardinality(steps) loop
      continue when n > 1 and i < 6;
      v_from := null; v_on := null;
      if steps[i] = 'lodged' and v_tries > 1 then
        v_on := v_lodged[case when cardinality(v_lodged) = v_tries then n
                              when n = 1 then 1 end];
        select jsonb_agg(distinct jsonb_build_object('table', f->>'tbl', 'on', f->'on')) into v_from
          from jsonb_array_elements(facts) f
         where f->>'step' = 'lodged' and (f->>'on')::date between v_on and v_on + 30;
      else
        select min((f->>'on')::date),
               jsonb_agg(distinct jsonb_build_object('table', f->>'tbl', 'on', f->'on'))
                 filter (where f->>'on' is not null)
          into v_on, v_from from jsonb_array_elements(facts) f
         where f->>'step' = steps[i] and n = v_tries;
        if n < v_tries and i < 6 then
          select min((f->>'on')::date),
                 jsonb_agg(distinct jsonb_build_object('table', f->>'tbl', 'on', f->'on'))
                   filter (where f->>'on' is not null)
            into v_on, v_from from jsonb_array_elements(facts) f where f->>'step' = steps[i];
        end if;
      end if;
      if n < v_tries then
        -- An earlier try went as far as its refusal.
        v_state := case when i <= 7 then 'done' else 'next' end;
      elsif n > 1 and v_reached < 6 then
        v_state := case when i = 6 then 'now' else 'next' end;
      elsif n > 1 and v_reached = 6 and cardinality(v_lodged) < v_tries
            and not exists (select 1 from jsonb_array_elements(facts) f
                             where f->>'step' = 'lodged' and (f->>'again')::boolean) then
        v_state := case when i = 6 then 'now' else 'next' end;
      else
        v_state := case when i <= v_reached then 'done'
                        when i = v_reached + 1 and v_outcome <> 'refused' then 'now'
                        else 'next' end;
      end if;
      if v_state = 'done' and v_on is not null and n = v_tries then
        v_step_on := greatest(v_step_on, v_on);
      end if;
      v_list := v_list || jsonb_build_object('step', steps[i], 'state', v_state, 'on', v_on,
        'from', coalesce(v_from, '[]'));
    end loop;
    v_attempts := v_attempts || jsonb_build_object('steps', v_list,
      'outcome', case when n < v_tries then 'refused' else v_outcome end);
  end loop;

  return jsonb_build_object('country', coalesce(v_country, ''), 'others', coalesce(v_others, '[]'),
    'beside', coalesce(v_beside, ''), 'outcome', v_outcome, 'on', v_step_on,
    'step', coalesce((select s->>'step' from jsonb_array_elements(v_attempts->-1->'steps') with ordinality x(s, k)
                       where s->>'state' = 'done' order by k desc limit 1),
                     case when v_tries > 1 then 'coe' else steps[v_reached] end),
    'attempts', v_attempts);
end $$;

create or replace function private.client_step_keep(p_client bigint)
returns void language plpgsql security definer set search_path = '' as $$
declare p jsonb := private.client_path(p_client);
begin
  update private.clients set step = coalesce(p->>'step', ''), outcome = coalesce(p->>'outcome', ''),
      beside = coalesce(p->>'beside', ''), country = coalesce(p->>'country', ''),
      step_on = (p->>'on')::date
   where id = p_client;
end $$;

-- ---- 5. Keeping up -----------------------------------------------------------------------

-- Reads what changed in the tables since last time. Every two minutes; a
-- look at one number for each table when nothing did.
create or replace function private.clients_run()
returns int language plpgsql security definer set search_path = '' as $$
declare
  t record;
  r record;
  v_was bigint;
  v_is bigint;
  v_done int := 0;
  v_touched bigint[];
  v_began timestamptz := clock_timestamp();
begin
  if not pg_try_advisory_xact_lock(20270218) then return 0; end if;
  for t in
    select g.id, v.version, coalesce(k.seen, 0) as seen
      from private.grid_tables g
      join private.grid_versions v on v.table_id = g.id
      left join private.client_tables k on k.table_id = g.id
     where g.practice_of is null and g.archived_at is null and v.version > coalesce(k.seen, 0)
       and exists (select 1 from private.client_columns c join private.grid_fields f on f.id = c.field_id
                    where f.table_id = g.id and c.means = 'name' and f.deleted_at is null)
     order by g.airtable_id = (select table_id from private.student_config where id = 1) desc nulls last, g.id
  loop
    v_touched := '{}';
    for r in select rec from private.grid_rows where table_id = t.id and version > t.seen order by id loop
      select client_id into v_was from private.client_records where table_id = t.id and rec = r.rec;
      v_is := private.client_place(t.id, r.rec);
      v_touched := v_touched || array_remove(array[v_was, v_is], null);
      v_done := v_done + 1;
    end loop;
    perform private.client_step_keep(c) from (select distinct unnest(v_touched) as c) x;
    insert into private.client_tables as k (table_id, seen) values (t.id, t.version)
      on conflict (table_id) do update set seen = excluded.seen;
    -- (The rest the next time: the first run reads everything.)
    exit when clock_timestamp() > v_began + interval '20 seconds';
  end loop;
  return v_done;
end $$;

-- ---- 6. What the app asks -------------------------------------------------------------------

-- Whether [p_user] looks after this client, leads whoever does, or is an
-- admin: they say who is who.
create or replace function private.client_theirs(p_user bigint, p_contact bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.app_users u where u.id = p_user and u.active
    and (u.role = 'admin' or u.report_access = 'manager' or u.id = p_contact
      or (u.report_access = 'head' and u.department_id is not null
          and u.department_id = (select department_id from private.app_users where id = p_contact)))) $$;

-- A client's records that [p_user] may see, each with a few of its cells.
create or replace function private.client_list(p_user bigint, p_client bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('t', cr.table_id, 'table', t.name, 'icon', t.icon,
           'rec', cr.rec, 'name', (private.client_says(cr.table_id, g.cells)).name,
           'how', cr.how, 'by', case when cr.by_id is not null then private.person(cr.by_id) end,
           'at', cr.at, 'opens', lv.level > 0, 'cells', coalesce(c.cells, '[]'))
           order by t.position, t.id, g.position), '[]')
    from private.client_records cr
    join private.grid_tables t on t.id = cr.table_id and t.archived_at is null
    join private.grid_rows g on g.table_id = cr.table_id and g.rec = cr.rec and g.deleted_at is null
    cross join lateral (select private.grid_level(p_user, cr.table_id) as level) lv
    left join lateral (
      select jsonb_agg(jsonb_build_array(x.name, x.type, left(x.v, 120)) order by x.position) as cells
        from (select f.name, f.type, f.position, private.client_cell(f, g.cells) as v
                from private.grid_fields f
               where f.table_id = cr.table_id and f.deleted_at is null
                 and f.type in ('choice', 'choices', 'date', 'datetime', 'money')
                 and (lv.level >= 3 or not f.sensitive)
                 and coalesce(g.cells -> f.id::text, 'null') not in ('null', '""', '[]')
               order by f.position limit 4) x where x.v <> '') c on true
   where cr.client_id = p_client and private.client_may(p_user, cr.table_id, cr.rec) $$;

-- The client a record belongs to, for its page.
create or replace function public.client_file(p_token text, p_table bigint, p_rec text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  c private.clients;
begin
  if not private.client_may(me, p_table, p_rec) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select cl.* into c from private.client_records r join private.clients cl on cl.id = r.client_id
   where r.table_id = p_table and r.rec = p_rec;
  if c.id is null then return jsonb_build_object('client', null); end if;
  return jsonb_build_object('client', c.id, 'contact', c.contact_id,
    'contact_name', case when c.contact_id is not null then private.person(c.contact_id) end,
    'mine', private.client_theirs(me, c.contact_id),
    'path', private.client_path(c.id, me),
    'records', private.client_list(me, c.id),
    'asks', case when private.client_theirs(me, c.contact_id)
                 then private.client_asks(me, c.id, 5) else '[]'::jsonb end);
end $$;

-- The same by a record of the student tracker, as the app knows a student.
create or replace function public.client_of_student(p_token text, p_rec text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.client_file(p_token, (private.tracker_table(c.table_id)).id, p_rec)
    from private.student_config c where c.id = 1 $$;

-- "Is this the same person?" for [p_user]: of one client, or of all theirs.
-- A name is only shown out of a table they can open.
create or replace function private.client_asks(p_user bigint, p_client bigint default null, p_most int default 40)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('a', x.a, 'b', x.b, 'why', x.why, 'state', x.state,
           'left', x.la, 'right', x.lb) order by x.state, x.at desc, x.a), '[]')
    from (select p.a, p.b, p.why, p.state, p.at, private.client_list(p_user, p.a) as la,
                 private.client_list(p_user, p.b) as lb
            from private.client_pairs p
            join private.clients a on a.id = p.a
            join private.clients b on b.id = p.b
           where p.state <> 'different'
             and (p_client is null and p.state = 'ask' or p_client in (p.a, p.b))
             and (private.client_theirs(p_user, a.contact_id) or private.client_theirs(p_user, b.contact_id))
             and exists (select 1 from private.client_records r where r.client_id = p.a
                          and private.client_may(p_user, r.table_id, r.rec))
             and exists (select 1 from private.client_records r where r.client_id = p.b
                          and private.client_may(p_user, r.table_id, r.rec))
           order by p.state, p.at desc, p.a limit least(greatest(p_most, 1), 100)) x $$;

create or replace function public.client_questions(p_token text)
returns jsonb language sql stable security definer set search_path = '' as $$
  select private.client_asks(private.token_user(p_token)) $$;

-- Whether [p_user] may answer about these two: theirs, and something of each
-- to be seen.
create or replace function private.client_need(p_user bigint, p_a bigint, p_b bigint)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if p_a = p_b or not exists (select 1 from private.clients a, private.clients b
      where a.id = p_a and b.id = p_b
        and (private.client_theirs(p_user, a.contact_id) or private.client_theirs(p_user, b.contact_id)))
     or exists (select 1 from unnest(array[p_a, p_b]) c where not exists (
          select 1 from private.client_records r where r.client_id = c
           and private.client_may(p_user, r.table_id, r.rec))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
end $$;

-- 'same': one client from now on; 'different': never asked again; 'unsure'.
create or replace function public.client_answer(p_token text, p_a bigint, p_b bigint, p_answer text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_kept bigint;
  v_gone bigint;
  v_merge bigint;
  o record;
begin
  perform pg_advisory_xact_lock(20270218);
  perform private.client_need(me, p_a, p_b);
  if p_answer in ('different', 'unsure') then
    insert into private.client_pairs as p (a, b, state, by_id)
      values (least(p_a, p_b), greatest(p_a, p_b), p_answer, me)
      on conflict (a, b) do update set state = excluded.state, by_id = me, at = now();
    return jsonb_build_object('client', p_a);
  elsif p_answer is distinct from 'same' then
    raise exception 'bad_answer' using errcode = '22023';
  end if;
  -- The one with more records stays.
  select client_id into v_kept from private.client_records where client_id in (p_a, p_b)
   group by client_id order by count(*) desc, client_id limit 1;
  v_gone := case when v_kept = p_a then p_b else p_a end;
  insert into private.client_merges (kept, records, by_id)
    select v_kept, jsonb_agg(jsonb_build_array(table_id, rec, how, by_id)), me
      from private.client_records where client_id = v_gone returning id into v_merge;
  for o in select case when a = v_gone then b else a end as other, state, why, by_id
             from private.client_pairs where v_gone in (a, b) and v_kept not in (a, b) loop
    insert into private.client_pairs as p (a, b, state, why, by_id)
      values (least(v_kept, o.other), greatest(v_kept, o.other), o.state, o.why, o.by_id)
      on conflict (a, b) do update set state = excluded.state, by_id = excluded.by_id
        where excluded.state = 'different';
  end loop;
  update private.client_records set client_id = v_kept, how = 'said', by_id = me, at = now()
   where client_id = v_gone;
  delete from private.clients where id = v_gone;
  perform private.client_refresh(v_kept);
  perform private.client_step_keep(v_kept);
  return jsonb_build_object('client', v_kept, 'merge', v_merge);
end $$;

-- Takes apart what was put together last, as it was; it's asked again.
create or replace function public.client_undo(p_token text, p_merge bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  m private.client_merges;
  v_new bigint;
begin
  perform pg_advisory_xact_lock(20270218);
  select * into m from private.client_merges where id = p_merge and undone_at is null for update;
  if m.id is null or not (m.by_id = me or private.client_theirs(me,
       (select contact_id from private.clients where id = m.kept))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  insert into private.clients (name) values ('') returning id into v_new;
  update private.client_records r set client_id = v_new, how = x.e->>2, by_id = (x.e->>3)::bigint
    from jsonb_array_elements(m.records) x(e)
   where r.table_id = (x.e->>0)::bigint and r.rec = x.e->>1 and r.client_id = m.kept;
  update private.client_merges set undone_at = now() where id = m.id;
  perform private.client_refresh(v_new);
  perform private.client_refresh(m.kept);
  perform private.client_step_keep(v_new);
  perform private.client_step_keep(m.kept);
  if exists (select 1 from private.clients where id = v_new)
     and exists (select 1 from private.clients where id = m.kept) then
    insert into private.client_pairs (a, b, why) values (least(v_new, m.kept), greatest(v_new, m.kept), 'same')
      on conflict (a, b) do nothing;
  end if;
  return jsonb_build_object('client', v_new);
end $$;

-- "This record is someone else's."
create or replace function public.client_apart(p_token text, p_table bigint, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_was bigint;
  v_new bigint;
begin
  perform pg_advisory_xact_lock(20270218);
  select r.client_id into v_was from private.client_records r join private.clients c on c.id = r.client_id
   where r.table_id = p_table and r.rec = p_rec and private.client_theirs(me, c.contact_id)
     and private.client_may(me, p_table, p_rec);
  if v_was is null then raise exception 'not_allowed' using errcode = '42501'; end if;
  if (select count(*) from private.client_records where client_id = v_was) < 2 then
    return jsonb_build_object('client', v_was);
  end if;
  insert into private.clients (name) values ('') returning id into v_new;
  update private.client_records set client_id = v_new, how = 'said', by_id = me, at = now()
   where table_id = p_table and rec = p_rec;
  perform private.client_refresh(v_new);
  perform private.client_refresh(v_was);
  perform private.client_step_keep(v_new);
  perform private.client_step_keep(v_was);
  if exists (select 1 from private.clients where id = v_was) then
    insert into private.client_pairs as p (a, b, state, by_id)
      values (least(v_was, v_new), greatest(v_was, v_new), 'different', me)
      on conflict (a, b) do update set state = 'different', by_id = me, at = now();
  end if;
  return jsonb_build_object('client', v_new);
end $$;

-- Which column means what (admins).
create or replace function public.client_columns_list(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.need_admin(p_token);
  return coalesce((
    select jsonb_agg(jsonb_build_object('t', g.id, 'table', g.name, 'columns', (
             select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'type', f.type,
                      'means', c.means) order by f.position)
               from private.grid_fields f left join private.client_columns c on c.field_id = f.id
              where f.table_id = g.id and f.deleted_at is null
                and f.type not in ('files', 'links', 'checkbox', 'people', 'money', 'number')))
             order by g.position, g.id)
      from private.grid_tables g where g.practice_of is null and g.archived_at is null), '[]');
end $$;

create or replace function public.client_column_set(p_token text, p_field bigint, p_means text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_table bigint;
begin
  perform private.need_admin(p_token);
  select table_id into v_table from private.grid_fields where id = p_field and deleted_at is null;
  if v_table is null then raise exception 'unknown_field' using errcode = '22023'; end if;
  if coalesce(p_means, '') = '' then
    delete from private.client_columns where field_id = p_field;
  else
    -- (A table has one column with the client's name.)
    if p_means = 'name' then
      delete from private.client_columns c using private.grid_fields f
       where f.id = c.field_id and f.table_id = v_table and c.means = 'name';
    end if;
    insert into private.client_columns (field_id, means) values (p_field, p_means)
      on conflict (field_id) do update set means = excluded.means;
  end if;
  -- Read afresh.
  delete from private.client_tables where table_id = v_table;
end $$;

-- ---- 7. Who may call what --------------------------------------------------------------------

revoke all on all functions in schema private from public, anon, authenticated;
do $$
declare f text;
begin
  foreach f in array array[
    'public.client_file(text, bigint, text)', 'public.client_of_student(text, text)',
    'public.client_questions(text)', 'public.client_answer(text, bigint, bigint, text)',
    'public.client_undo(text, bigint)', 'public.client_apart(text, bigint, text)',
    'public.client_columns_list(text)', 'public.client_column_set(text, bigint, text)']
  loop
    execute 'revoke all on function ' || f || ' from public';
    execute 'grant execute on function ' || f || ' to anon, authenticated';
  end loop;
  perform cron.schedule('clients-run', '*/2 * * * *', 'select private.clients_run()');
end $$;
