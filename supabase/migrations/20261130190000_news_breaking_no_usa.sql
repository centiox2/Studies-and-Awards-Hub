-- News: breaking stories in the highlights, and the United States dropped
-- (the agency does not send students there).

-- ---------------------------------------------------------------------
-- The United States: its sources and every story filed under it go. The
-- collector also skips news stories about the US only.
delete from private.news_sources where country = 'usa';
delete from private.news_articles where coalesce(country_override, country) = 'usa';

alter table private.news_sources drop constraint news_sources_country_check;
alter table private.news_sources add constraint news_sources_country_check
  check (country in ('australia','uk','germany','canada','new_zealand','ireland',
                     'kenya','international'));
alter table private.news_articles drop constraint news_articles_country_check;
alter table private.news_articles add constraint news_articles_country_check
  check (country in ('australia','uk','germany','canada','new_zealand','ireland',
                     'kenya','international'));
alter table private.news_articles add constraint news_articles_country_override_check
  check (country_override in ('australia','uk','germany','canada','new_zealand',
                              'ireland','kenya','international'));

create or replace function public.news_article_update(
  p_token text, p_id bigint, p_featured boolean, p_hidden boolean,
  p_country text, p_categories text[], p_status text, p_effective_date date
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.news_admin(p_token);
  if p_country is not null and p_country not in
     ('australia','uk','germany','canada','new_zealand','ireland',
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

-- As before, except that a news story about the United States only is
-- skipped (it is neither stored nor counted).
create or replace function public.news_store(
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
    continue when src.kind = 'news' and item->>'country' = 'usa';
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
                ('australia','uk','germany','canada','new_zealand','ireland')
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

-- ---------------------------------------------------------------------
-- Highlights: featured stories, recent important changes (official), and
-- breaking stories from the last three days, from any source, that are
-- about student visas and rules, fees, money or work, or scholarships.
-- Each item says why it is there ('featured', 'important' or 'breaking').
create or replace function public.news_highlights(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.news_reader(p_token);
  admin boolean := private.token_role(p_token) = 'admin';
begin
  return coalesce((
    select jsonb_agg(private.news_json(x.art, me, admin)
                       || jsonb_build_object('highlight', x.why)
                     order by x.rank, x.published_at desc, x.id desc)
    from (
      select a as art, a.published_at, a.id,
        case when a.featured then 1
             when a.important and a.published_at > now() - interval '45 days' then 2
             else 3 end as rank,
        case when a.featured then 'featured'
             when a.important and a.published_at > now() - interval '45 days' then 'important'
             else 'breaking' end as why
      from private.news_articles a
      where not a.hidden and (
        a.featured
        or (a.important and a.published_at > now() - interval '45 days')
        or (a.published_at > now() - interval '3 days' and (
              (a.student_visa and coalesce(a.categories_override, a.categories)
                 && array['immigration_policy','visa_fees','financial_requirements','work_rights'])
              or coalesce(a.categories_override, a.categories)
                 && array['visa_fees','financial_requirements','scholarships'])))
      order by rank, a.published_at desc, a.id desc
      limit 8
    ) x), '[]');
end $$;
