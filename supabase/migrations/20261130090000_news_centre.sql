-- Immigration News Centre.
--
-- Official feeds are collected hourly by the `news-collector` Edge
-- Function. Everything lives in the private schema; the app reads and
-- changes it only through the token-checked functions below, the same way
-- as the rest of the app. The collector uses the service role and a job
-- secret held in Vault, as the AI summary does.

create table private.news_sources (
  id bigint generated always as identity primary key,
  name text not null check (length(name) between 2 and 120),
  country text not null check (country in
    ('australia','uk','germany','canada','usa','new_zealand','ireland',
     'kenya','international')),
  url text not null unique check (url ~ '^https://\S{4,}$' and length(url) <= 600),
  -- 'official': a government or immigration authority, whose wording sets
  -- the status of a change. 'news': a news outlet or the education trade
  -- press, shown as news and never given a status.
  kind text not null default 'official' check (kind in ('official','news')),
  language text not null default 'en' check (language in ('en','de')),
  -- Kept only when the title or summary mentions one of these (null: all).
  keywords text[],
  -- The publisher's icon, found by the collector (feed logo or page icon).
  logo_url text check (logo_url ~ '^https://\S{4,}$' and length(logo_url) <= 600),
  -- Pictures the site puts on every page (its default banner), which say
  -- nothing about one story; articles show the logo instead.
  generic_images text[] not null default '{}',
  enabled boolean not null default false,
  verified_at timestamptz,
  last_checked_at timestamptz,
  last_success_at timestamptz,
  last_error text,
  failures integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table private.news_articles (
  id bigint generated always as identity primary key,
  source_id bigint not null references private.news_sources(id) on delete cascade,
  url text not null unique check (url ~ '^https://'),
  guid text not null,
  title text not null check (length(title) between 1 and 400),
  summary text not null default '' check (length(summary) <= 1200),
  -- A picture link from the feed or the page's preview (og:image). Only the
  -- link is stored; the app loads it from the official site.
  image_url text check (image_url ~ '^https://\S{4,}$' and length(image_url) <= 600),
  published_at timestamptz not null,
  fetched_at timestamptz not null default now(),
  country text not null check (country in
    ('australia','uk','germany','canada','usa','new_zealand','ireland',
     'kenya','international')),
  categories text[] not null default '{}',
  -- 'proposed', 'announced' or 'in_effect' when the source says so.
  change_status text check (change_status in ('proposed','announced','in_effect')),
  effective_date date,
  student_visa boolean not null default false,
  important boolean not null default false,
  -- Admin corrections win over what the collector worked out.
  country_override text,
  categories_override text[],
  status_override text check (status_override in ('proposed','announced','in_effect','none')),
  featured boolean not null default false,
  hidden boolean not null default false,
  search tsvector generated always as (
    to_tsvector('simple', coalesce(title,'') || ' ' || coalesce(summary,''))
  ) stored,
  unique (source_id, guid)
);
create index news_articles_recent on private.news_articles (published_at desc, id desc);
create index news_articles_search on private.news_articles using gin (search);
create index news_articles_country on private.news_articles (coalesce(country_override, country), published_at desc);

create table private.news_bookmarks (
  user_id bigint not null references private.app_users(id) on delete cascade,
  article_id bigint not null references private.news_articles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, article_id)
);

create table private.news_runs (
  id uuid primary key default gen_random_uuid(),
  trigger text not null check (trigger in ('schedule','manual')),
  source_id bigint references private.news_sources(id) on delete set null,
  requested_by bigint,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  sources_ok integer not null default 0,
  sources_failed integer not null default 0,
  added integer not null default 0
);

alter table private.news_sources enable row level security;
alter table private.news_articles enable row level security;
alter table private.news_bookmarks enable row level security;
alter table private.news_runs enable row level security;
revoke all on private.news_sources, private.news_articles,
  private.news_bookmarks, private.news_runs from public, anon, authenticated;

-- Official sources checked when this was written (all return RSS or Atom).
-- Australia's Department of Home Affairs publishes no feed, so it has no
-- source until an admin adds one that passes the check.
insert into private.news_sources (name, country, url, language, keywords, enabled, verified_at) values
 ('UK Visas and Immigration (GOV.UK)', 'uk',
  'https://www.gov.uk/search/news-and-communications.atom?organisations%5B%5D=uk-visas-and-immigration',
  'en', null, true, now()),
 ('UK Visas and Immigration guidance (GOV.UK)', 'uk',
  'https://www.gov.uk/search/guidance-and-regulation.atom?organisations%5B%5D=uk-visas-and-immigration',
  'en', null, true, now()),
 ('Home Office (GOV.UK)', 'uk',
  'https://www.gov.uk/search/news-and-communications.atom?organisations%5B%5D=home-office',
  'en', array['visa','immigration','migration','student','border','asylum','skilled worker','graduate route','sponsor'], true, now()),
 ('IRCC news releases', 'canada',
  'https://api.io.canada.ca/io-server/gc/news/en/v2?dept=departmentofcitizenshipandimmigration&type=newsreleases&sort=publishedDate&orderBy=desc&pick=50&format=atom&atomtitle=IRCC',
  'en', null, true, now()),
 ('USCIS news', 'usa', 'https://www.uscis.gov/news/rss-feed/59144',
  'en', array['student','f-1','j-1','m-1','visa','fee','work','opt','h-1b','policy','rule','international'], true, now()),
 ('Irish Immigration Service', 'ireland', 'https://www.irishimmigration.ie/feed/',
  'en', null, true, now()),
 ('BAMF – Meldungen', 'germany',
  'https://www.bamf.de/SiteGlobals/Functions/RSS/DE/Feed/RSSNewsfeed_Meldungen.xml',
  'de', array['studium','studier','visum','aufenthalt','einwanderung','zuwanderung','migration','fachkräfte','arbeit','gebühr','integration','einbürgerung'], true, now()),
 ('BAMF – Pressemitteilungen', 'germany',
  'https://www.bamf.de/SiteGlobals/Functions/RSS/DE/Feed/RSSNewsfeed_Pressemitteilungen.xml',
  'de', array['studium','studier','visum','aufenthalt','einwanderung','zuwanderung','migration','fachkräfte','arbeit','gebühr','einbürgerung'], true, now()),
 ('New Zealand Government (Beehive)', 'new_zealand', 'https://www.beehive.govt.nz/rss.xml',
  'en', array['immigration','visa','migrant','international student','residence','work rights','skilled'], true, now());

-- More official feeds, and news outlets that report what matters to an
-- agency in Kenya sending students abroad: the international education
-- trade press, immigration news for each destination, and Kenyan news
-- about scholarships, visas and studying abroad. All checked when this
-- was written. News items are kept only when they mention one of the
-- keywords (null: the whole feed is about international students).
insert into private.news_sources (name, country, kind, url, language, keywords, enabled, verified_at) values
 ('UK Government news about Kenya (GOV.UK)', 'kenya', 'official',
  'https://www.gov.uk/search/news-and-communications.atom?world_locations%5B%5D=kenya',
  'en', array['visa','student','scholarship','chevening','education','study','university','migration'], true, now()),
 ('IRCC statements', 'canada', 'official',
  'https://api.io.canada.ca/io-server/gc/news/en/v2?dept=departmentofcitizenshipandimmigration&type=statements&sort=publishedDate&orderBy=desc&pick=50&format=atom&atomtitle=IRCC',
  'en', array['student','study','permit','visa','levels plan','express entry','temporary resident','processing times','international graduates'], true, now()),
 ('IRCC backgrounders', 'canada', 'official',
  'https://api.io.canada.ca/io-server/gc/news/en/v2?dept=departmentofcitizenshipandimmigration&type=backgrounders&sort=publishedDate&orderBy=desc&pick=50&format=atom&atomtitle=IRCC',
  'en', array['student','study','permit','visa','levels plan','express entry','temporary resident','processing times','international graduates'], true, now()),
 ('ICEF Monitor', 'international', 'news', 'https://monitor.icef.com/feed/', 'en', null, true, now()),
 ('The PIE News', 'international', 'news', 'https://thepienews.com/feed/', 'en', null, true, now()),
 ('Migration Policy Institute', 'international', 'news', 'https://www.migrationpolicy.org/rss.xml',
  'en', array['international student','student visa','foreign student','study permit','f-1','graduate route'], true, now()),
 ('CIC News', 'canada', 'news', 'https://www.cicnews.com/feed',
  'en', array['study permit','student','pgwp','post-graduation','dli','visa','cap '], true, now()),
 ('University Affairs', 'canada', 'news', 'https://www.universityaffairs.ca/feed/',
  'en', array['international','study permit','student visa','cap ','ircc'], true, now()),
 ('CBC News – Canada', 'canada', 'news', 'https://www.cbc.ca/webfeed/rss/rss-canada',
  'en', array['international student','study permit','immigration','ircc','temporary resident'], true, now()),
 ('Free Movement', 'uk', 'news', 'https://www.freemovement.org.uk/feed/',
  'en', array['student','graduate route','dependant','skilled worker','sponsor','immigration rules','statement of changes','visa fee','english language'], true, now()),
 ('The Guardian – UK immigration', 'uk', 'news', 'https://www.theguardian.com/uk/immigration/rss',
  'en', array['student','visa','graduate','university','net migration','dependant','skilled worker','immigration rules','settlement'], true, now()),
 ('BBC News – Education', 'uk', 'news', 'https://feeds.bbci.co.uk/news/education/rss.xml',
  'en', array['international student','visa','tuition fee','graduate route','overseas','foreign student'], true, now()),
 ('The Guardian – Australian immigration', 'australia', 'news',
  'https://www.theguardian.com/australia-news/australian-immigration-and-asylum/rss',
  'en', array['student','visa','international student','university','skilled','migration program','migration cap','net overseas migration'], true, now()),
 ('The Guardian – Australian education', 'australia', 'news',
  'https://www.theguardian.com/australia-news/australian-education/rss',
  'en', array['international student','visa','cap ','enrolment','migration','overseas student'], true, now()),
 ('ABC News (Australia)', 'australia', 'news', 'https://www.abc.net.au/news/feed/51120/rss.xml',
  'en', array['international student','student visa','migration','visa','overseas student'], true, now()),
 ('Inside Higher Ed', 'usa', 'news', 'https://www.insidehighered.com/rss.xml',
  'en', array['international','visa','f-1','opt','sevis','foreign student','travel ban'], true, now()),
 ('DW – Germany', 'germany', 'news', 'https://rss.dw.com/rdf/rss-en-ger',
  'en', array['student','university','visa','skilled','immigration','migration','blue card','opportunity card','work permit'], true, now()),
 ('The Irish Times – Education', 'ireland', 'news',
  'https://www.irishtimes.com/arc/outboundfeeds/feed-education/',
  'en', array['international student','non-eu','visa','overseas student','study visa','international education'], true, now()),
 ('RNZ – New Zealand', 'new_zealand', 'news', 'https://www.rnz.co.nz/rss/national.xml',
  'en', array['international student','visa','immigration','migrant','student'], true, now()),
 ('The Standard (Kenya)', 'kenya', 'news', 'https://www.standardmedia.co.ke/rss/kenya.php',
  'en', array['study abroad','studying abroad','scholarship','visa','embassy','high commission','passport','international student','overseas','helb','kuccps','students abroad','chevening','fulbright','daad'], true, now()),
 ('Tuko – Education (Kenya)', 'kenya', 'news', 'https://www.tuko.co.ke/rss/education.rss',
  'en', array['study abroad','studying abroad','scholarship','visa','embassy','passport','international student','overseas','helb','kuccps','abroad'], true, now()),
 ('Capital FM (Kenya)', 'kenya', 'news', 'https://www.capitalfm.co.ke/news/feed/',
  'en', array['study abroad','studying abroad','scholarship','visa','embassy','high commission','passport','international student','overseas','helb','kuccps','students abroad'], true, now()),
 ('Kenyans.co.ke', 'kenya', 'news', 'https://www.kenyans.co.ke/feeds/news',
  'en', array['study abroad','studying abroad','scholarship','visa','embassy','high commission','passport','international student','overseas','helb','kuccps','students abroad'], true, now());

-- ---------------------------------------------------------------------
-- Reading (everyone signed in who may open the News page).

-- A picture link the app may load: https, no spaces, at most 600 long.
create function private.news_picture(p_url text)
returns text language sql immutable set search_path = '' as $$
  select case when p_url ~ '^https://\S{4,}$' and length(p_url) <= 600
              then p_url end;
$$;

create function private.news_reader(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare me bigint := private.token_user(p_token);
begin
  if exists (select 1 from private.app_users
             where id = me and pages is not null and not ('news' = any(pages))) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return me;
end $$;

create function private.news_admin(p_token text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare me bigint := private.news_reader(p_token);
begin
  if private.token_role(p_token) is distinct from 'admin' then
    raise exception 'admin_required' using errcode = '42501';
  end if;
  return me;
end $$;

create function private.news_json(a private.news_articles, p_user bigint, p_admin boolean)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', a.id,
    'title', a.title,
    'summary', a.summary,
    'url', a.url,
    'published_at', a.published_at,
    'source', s.name,
    'source_id', s.id,
    'source_logo', s.logo_url,
    'source_kind', s.kind,
    'image_url', a.image_url,
    'language', s.language,
    'country', coalesce(a.country_override, a.country),
    'categories', to_jsonb(coalesce(a.categories_override, a.categories)),
    'change_status', case when a.status_override = 'none' then null
                          else coalesce(a.status_override, a.change_status) end,
    'effective_date', a.effective_date,
    'student_visa', a.student_visa,
    'important', a.important or a.featured,
    'featured', a.featured,
    'saved', exists (select 1 from private.news_bookmarks b
                     where b.user_id = p_user and b.article_id = a.id)
  ) || case when p_admin then jsonb_build_object(
    'hidden', a.hidden,
    'corrected', a.country_override is not null or a.categories_override is not null
                 or a.status_override is not null) else '{}'::jsonb end
  from private.news_sources s where s.id = a.source_id;
$$;

-- A page of articles, newest first. The cursor is the last row's
-- published_at and id, so pages don't shift as new articles arrive.
create function public.news_list(
  p_token text,
  p_query text default null,
  p_country text default null,
  p_category text default null,
  p_saved boolean default false,
  p_important boolean default false,
  p_before_at timestamptz default null,
  p_before_id bigint default null,
  p_limit integer default 30,
  p_kind text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.news_reader(p_token);
  admin boolean := private.token_role(p_token) = 'admin';
  q text := nullif(btrim(left(coalesce(p_query, ''), 120)), '');
  n integer := least(greatest(coalesce(p_limit, 30), 1), 50);
  rows jsonb;
begin
  select coalesce(jsonb_agg(private.news_json(x.art, me, admin)
                            order by x.published_at desc, x.id desc), '[]')
    into rows
    from (
      select a as art, a.published_at, a.id from private.news_articles a
      where (admin or not a.hidden)
        and (p_country is null or coalesce(a.country_override, a.country) = p_country)
        and (p_kind is null or exists (select 1 from private.news_sources s
                                       where s.id = a.source_id and s.kind = p_kind))
        and (p_category is null or p_category = any(coalesce(a.categories_override, a.categories)))
        and (not coalesce(p_saved, false) or exists (
              select 1 from private.news_bookmarks b where b.user_id = me and b.article_id = a.id))
        and (not coalesce(p_important, false) or a.featured or a.important)
        and (q is null or a.search @@ websearch_to_tsquery('simple', q)
             or a.title ilike '%' || replace(replace(q, '%', ''), '_', '') || '%')
        and (p_before_at is null or (a.published_at, a.id) < (p_before_at, coalesce(p_before_id, 9223372036854775807)))
      order by a.published_at desc, a.id desc
      limit n
    ) x;
  return jsonb_build_object('items', rows, 'more', jsonb_array_length(rows) = n);
end $$;

-- Featured first, then the most recent important changes.
create function public.news_highlights(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.news_reader(p_token);
  admin boolean := private.token_role(p_token) = 'admin';
begin
  return coalesce((
    select jsonb_agg(private.news_json(x.art, me, admin)
                     order by x.featured desc, x.published_at desc)
    from (
      select a as art, a.featured, a.published_at from private.news_articles a
      where not a.hidden and (a.featured or (a.important and a.published_at > now() - interval '45 days'))
      order by a.featured desc, a.published_at desc
      limit 6
    ) x), '[]');
end $$;

create function public.news_bookmark(p_token text, p_article bigint, p_saved boolean)
returns boolean language plpgsql security definer set search_path = '' as $$
declare me bigint := private.news_reader(p_token);
begin
  if p_saved then
    if not exists (select 1 from private.news_articles where id = p_article and not hidden) then
      raise exception 'not_found' using errcode = 'P0002';
    end if;
    insert into private.news_bookmarks(user_id, article_id) values (me, p_article)
      on conflict do nothing;
  else
    delete from private.news_bookmarks where user_id = me and article_id = p_article;
  end if;
  return p_saved;
end $$;

-- ---------------------------------------------------------------------
-- Administration.

create function public.news_sources(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_admin(p_token);
  return jsonb_build_object(
    'sources', coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'country', s.country, 'url', s.url,
        'kind', s.kind,
        'language', s.language, 'keywords', to_jsonb(s.keywords),
        'logo_url', s.logo_url,
        'enabled', s.enabled, 'verified_at', s.verified_at,
        'last_checked_at', s.last_checked_at, 'last_success_at', s.last_success_at,
        'last_error', s.last_error, 'failures', s.failures,
        'articles', (select count(*) from private.news_articles a where a.source_id = s.id)
      ) order by s.country, s.name) from private.news_sources s), '[]'),
    'runs', coalesce((select jsonb_agg(jsonb_build_object(
        'id', r.id, 'trigger', r.trigger, 'started_at', r.started_at,
        'finished_at', r.finished_at, 'sources_ok', r.sources_ok,
        'sources_failed', r.sources_failed, 'added', r.added
      ) order by r.started_at desc) from (
        select * from private.news_runs order by started_at desc limit 10) r), '[]'));
end $$;

-- Adds (p_id null) or changes a source. A new or moved URL is unverified
-- and off until a check of that source succeeds.
create function public.news_source_save(
  p_token text, p_id bigint, p_name text, p_country text, p_url text,
  p_language text, p_keywords text[], p_enabled boolean, p_kind text default 'official'
) returns bigint language plpgsql security definer set search_path = '' as $$
declare
  id_out bigint;
  old private.news_sources;
  clean_keywords text[] := (
    select array_agg(distinct lower(btrim(k))) from unnest(coalesce(p_keywords, '{}')) k
    where length(btrim(k)) between 2 and 40);
begin
  perform private.news_admin(p_token);
  if p_url is null or p_url !~ '^https://\S{4,}$' or length(p_url) > 600 then
    raise exception 'invalid_url' using errcode = '22023';
  end if;
  if coalesce(p_kind, 'official') not in ('official', 'news') then
    raise exception 'invalid_kind' using errcode = '22023';
  end if;
  if p_id is null then
    insert into private.news_sources(name, country, url, language, keywords, enabled, kind)
      values (btrim(p_name), p_country, btrim(p_url), p_language, clean_keywords, false,
              coalesce(p_kind, 'official'))
      returning id into id_out;
    return id_out;
  end if;
  select * into old from private.news_sources where id = p_id for update;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
  update private.news_sources set
    name = btrim(p_name), country = p_country, url = btrim(p_url),
    language = p_language, keywords = clean_keywords,
    kind = coalesce(p_kind, 'official'),
    verified_at = case when old.url = btrim(p_url) then old.verified_at end,
    enabled = coalesce(p_enabled, false)
      and (case when old.url = btrim(p_url) then old.verified_at end) is not null,
    updated_at = now()
  where id = p_id;
  if coalesce(p_enabled, false) and not exists (
      select 1 from private.news_sources where id = p_id and enabled) then
    raise exception 'source_not_verified' using errcode = '22023';
  end if;
  return p_id;
end $$;

create function public.news_article_update(
  p_token text, p_id bigint, p_featured boolean, p_hidden boolean,
  p_country text, p_categories text[], p_status text, p_effective_date date
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_admin(p_token);
  if p_country is not null and p_country not in
     ('australia','uk','germany','canada','usa','new_zealand','ireland',
     'kenya','international') then
    raise exception 'invalid_country' using errcode = '22023';
  end if;
  if p_categories is not null and not p_categories <@ array['student_visas',
     'immigration_policy','visa_fees','financial_requirements','work_rights',
     'university_updates','scholarships'] then
    raise exception 'invalid_category' using errcode = '22023';
  end if;
  update private.news_articles set
    featured = coalesce(p_featured, featured),
    hidden = coalesce(p_hidden, hidden),
    country_override = case when p_country is null or p_country = country then null else p_country end,
    categories_override = case when p_categories is null or p_categories = categories then null else p_categories end,
    status_override = case when p_status is null or p_status is not distinct from coalesce(change_status, 'none')
                           then null else p_status end,
    effective_date = case when p_effective_date is not null then p_effective_date else effective_date end
  where id = p_id;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
end $$;

-- ---------------------------------------------------------------------
-- Collection: pg_cron (hourly) or an admin request → Edge Function.

create function private.news_dispatch_url() returns text
language plpgsql stable security invoker set search_path = '' as $$
declare endpoint text;
begin
  select decrypted_secret into endpoint
    from vault.decrypted_secrets where name = 'news_collect_dispatch_url';
  if endpoint is null or endpoint !~ '^https://[A-Za-z0-9.-]+/functions/v1/news-collector$' then
    raise exception 'job_not_configured';
  end if;
  return endpoint;
end $$;

create function private.news_dispatch(p_run uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare secret text;
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_collect_job_token';
  if secret is null then raise exception 'job_not_configured'; end if;
  perform net.http_post(
    url := private.news_dispatch_url(),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-news-job-token', secret),
    body := jsonb_build_object('run', p_run),
    timeout_milliseconds := 120000);
end $$;

create function private.news_scheduled() returns void
language plpgsql security definer set search_path = '' as $$
declare run uuid;
begin
  if not exists (select 1 from vault.decrypted_secrets where name = 'news_collect_job_token') then
    return;
  end if;
  insert into private.news_runs(trigger) values ('schedule') returning id into run;
  perform private.news_dispatch(run);
end $$;

-- Collect now: every enabled source, or one source (which also checks a
-- new source before it can be turned on). At most one request a minute.
create function public.news_collect_now(p_token text, p_source bigint default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare me bigint := private.news_admin(p_token); run uuid;
begin
  if exists (select 1 from private.news_runs where trigger = 'manual'
             and started_at > now() - interval '1 minute' and finished_at is null) then
    raise exception 'collection_running' using errcode = '55P03';
  end if;
  if p_source is not null and not exists (select 1 from private.news_sources where id = p_source) then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  insert into private.news_runs(trigger, source_id, requested_by)
    values ('manual', p_source, me) returning id into run;
  perform private.news_dispatch(run);
  return run;
end $$;

-- The collector: which sources this run covers.
create function public.news_claim(p_job_token text, p_run uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare secret text; r private.news_runs;
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_collect_job_token';
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
  select * into r from private.news_runs where id = p_run and finished_at is null;
  if not found then return null; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', s.id, 'country', s.country, 'url', s.url, 'kind', s.kind,
      'language', s.language, 'keywords', to_jsonb(s.keywords),
      'logo_url', s.logo_url))
    from private.news_sources s
    where (r.source_id is null and s.enabled) or s.id = r.source_id), '[]');
end $$;

-- The collector: one source's parsed items, or why it failed. Duplicates
-- (same link, or same item id from the source) update nothing an admin
-- corrected. Returns how many were new, and the new ones still without a
-- picture (the collector looks for one on their pages).
create function public.news_store(
  p_job_token text, p_run uuid, p_source bigint, p_items jsonb, p_error text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare secret text; n_added integer := 0; item jsonb; src private.news_sources;
  new_url text; picture text; bare text[] := '{}';
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_collect_job_token';
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
  if not exists (select 1 from private.news_runs where id = p_run and finished_at is null) then
    raise exception 'run_finished' using errcode = '55000';
  end if;
  select * into src from private.news_sources where id = p_source for update;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
  if p_error is not null then
    update private.news_sources set last_checked_at = now(),
      last_error = left(p_error, 200), failures = failures + 1 where id = p_source;
    update private.news_runs set sources_failed = sources_failed + 1 where id = p_run;
    return jsonb_build_object('added', 0, 'without_image', '[]'::jsonb);
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then
    raise exception 'invalid_items' using errcode = '22023';
  end if;
  for item in select * from jsonb_array_elements(p_items) loop
    continue when item->>'url' !~ '^https://' or coalesce(item->>'title', '') = '';
    picture := private.news_picture(item->>'image_url');
    if picture = any(src.generic_images) then picture := null; end if;
    new_url := null;
    insert into private.news_articles(source_id, url, guid, title, summary, published_at,
      country, categories, change_status, effective_date, student_visa, important,
      image_url)
    values (p_source, left(item->>'url', 1000), left(coalesce(item->>'guid', item->>'url'), 500),
      left(item->>'title', 400), left(coalesce(item->>'summary', ''), 1200),
      least(coalesce((item->>'published_at')::timestamptz, now()), now()),
      case when src.kind = 'news' and item->>'country' in
                ('australia','uk','germany','canada','usa','new_zealand','ireland')
           then item->>'country' else src.country end,
      coalesce((select array_agg(c) from jsonb_array_elements_text(item->'categories') c
        where c in ('student_visas','immigration_policy','visa_fees','financial_requirements',
                    'work_rights','university_updates','scholarships')), '{}'),
      case when src.kind = 'official' then nullif(item->>'change_status', '') end,
      case when src.kind = 'official' then nullif(item->>'effective_date', '')::date end,
      coalesce((item->>'student_visa')::boolean, false),
      src.kind = 'official' and coalesce((item->>'important')::boolean, false),
      picture)
    on conflict do nothing
    returning url into new_url;
    if new_url is not null then
      n_added := n_added + 1;
      if picture is null then bare := bare || new_url; end if;
    end if;
  end loop;
  update private.news_sources set last_checked_at = now(), last_success_at = now(),
    last_error = null, failures = 0, verified_at = coalesce(verified_at, now())
    where id = p_source;
  update private.news_runs set sources_ok = sources_ok + 1, added = added + n_added
    where id = p_run;
  return jsonb_build_object('added', n_added, 'without_image', to_jsonb(bare));
end $$;

-- Pictures the collector found on the pages of new articles, and the
-- source's logo. A picture is only added where there is none yet.
create function public.news_media(
  p_job_token text, p_run uuid, p_source bigint, p_images jsonb, p_logo text default null
) returns integer language plpgsql security definer set search_path = '' as $$
declare secret text; item jsonb; n_set integer := 0; n_row integer;
  pic text; generic text[];
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_collect_job_token';
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
  if not exists (select 1 from private.news_runs where id = p_run and finished_at is null) then
    raise exception 'run_finished' using errcode = '55000';
  end if;
  if jsonb_typeof(coalesce(p_images, '[]')) <> 'array'
     or jsonb_array_length(coalesce(p_images, '[]')) > 200 then
    raise exception 'invalid_items' using errcode = '22023';
  end if;
  select generic_images into generic from private.news_sources
    where id = p_source for update;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
  for item in select * from jsonb_array_elements(coalesce(p_images, '[]')) loop
    pic := private.news_picture(item->>'image');
    continue when pic is null or pic = any(generic);
    -- The same picture on two different stories is the site's default
    -- banner: it is dropped from both and not used again.
    if exists (select 1 from private.news_articles where source_id = p_source
               and image_url = pic and url <> item->>'url') then
      generic := (array[pic] || generic)[1:20];
      update private.news_articles set image_url = null
        where source_id = p_source and image_url = pic;
      get diagnostics n_row = row_count;
      n_set := n_set - n_row;
      continue;
    end if;
    update private.news_articles set image_url = pic
      where source_id = p_source and url = item->>'url' and image_url is null;
    get diagnostics n_row = row_count;
    n_set := n_set + n_row;
  end loop;
  update private.news_sources set generic_images = generic where id = p_source;
  if private.news_picture(p_logo) is not null then
    update private.news_sources set logo_url = private.news_picture(p_logo)
      where id = p_source;
  end if;
  return n_set;
end $$;

create function public.news_finish(p_job_token text, p_run uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare secret text;
begin
  select decrypted_secret into secret from vault.decrypted_secrets
    where name = 'news_collect_job_token';
  if secret is null or p_job_token is distinct from secret then
    raise exception 'invalid_job_token' using errcode = '42501';
  end if;
  update private.news_runs set finished_at = now() where id = p_run and finished_at is null;
  -- Runs that never reported back are closed after an hour.
  update private.news_runs set finished_at = now()
    where finished_at is null and started_at < now() - interval '1 hour';
end $$;

revoke all on function
  private.news_reader(text), private.news_admin(text),
  private.news_json(private.news_articles, bigint, boolean),
  private.news_picture(text),
  private.news_dispatch_url(), private.news_dispatch(uuid), private.news_scheduled()
  from public, anon, authenticated;
revoke all on function
  public.news_list(text,text,text,text,boolean,boolean,timestamptz,bigint,integer,text),
  public.news_highlights(text), public.news_bookmark(text,bigint,boolean),
  public.news_sources(text),
  public.news_source_save(text,bigint,text,text,text,text,text[],boolean,text),
  public.news_article_update(text,bigint,boolean,boolean,text,text[],text,date),
  public.news_collect_now(text,bigint),
  public.news_claim(text,uuid), public.news_store(text,uuid,bigint,jsonb,text),
  public.news_media(text,uuid,bigint,jsonb,text), public.news_finish(text,uuid)
  from public;
grant execute on function
  public.news_list(text,text,text,text,boolean,boolean,timestamptz,bigint,integer,text),
  public.news_highlights(text), public.news_bookmark(text,bigint,boolean),
  public.news_sources(text),
  public.news_source_save(text,bigint,text,text,text,text,text[],boolean,text),
  public.news_article_update(text,bigint,boolean,boolean,text,text[],text,date),
  public.news_collect_now(text,bigint)
  to anon, authenticated;
-- Supabase grants new public functions to anon and authenticated by
-- default; the collector's functions are for the service role only.
revoke all on function
  public.news_claim(text,uuid), public.news_store(text,uuid,bigint,jsonb,text),
  public.news_media(text,uuid,bigint,jsonb,text), public.news_finish(text,uuid)
  from anon, authenticated;
grant execute on function
  public.news_claim(text,uuid), public.news_store(text,uuid,bigint,jsonb,text),
  public.news_media(text,uuid,bigint,jsonb,text), public.news_finish(text,uuid)
  to service_role;

-- Accounts limited to some pages can be given the News page too (the
-- same function as before, with 'news' added to the pages it accepts).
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
                  'history', 'staff', 'reports', 'settings', 'todo', 'news');
  end if;
  update private.app_users
    set pages = v, updated_at = now()
    where id = p_user_id;
  return private.user_json(p_user_id);
end $$;

select cron.schedule('news-collector', '17 * * * *', 'select private.news_scheduled()');
