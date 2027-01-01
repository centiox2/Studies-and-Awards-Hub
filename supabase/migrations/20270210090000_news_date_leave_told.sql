-- Two small gaps.
-- * An article's effective date can be taken off again: '-infinity' says so.
--   (Nothing still leaves it as it is, as older apps send.)
-- * A leave request taken back before anyone answered it: those who were
--   asked hear of it, as the one who approved does when approved leave is
--   cancelled.
-- Safe to run again; changes no data.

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
    effective_date = case when p_effective_date = '-infinity' then null
                          else coalesce(p_effective_date, effective_date) end
  where id = p_id;
  if not found then raise exception 'not_found' using errcode = 'P0002'; end if;
end $$;

create or replace function public.leave_cancel(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_today date := (now() at time zone 'Africa/Nairobi')::date;
  v_uid bigint;
  v_body text;
  r private.leave_requests;
  saved private.leave_requests;
begin
  select * into r from private.leave_requests where id = p_id for update;
  if r.id is null or r.user_id <> me then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if not (r.status = 'pending' or (r.status = 'approved' and r.start_date > v_today)) then
    raise exception 'cannot_cancel' using errcode = '22023';
  end if;
  update private.leave_requests
     set status = 'cancelled', updated_at = now()
   where id = p_id
   returning * into saved;
  v_body := 'Cancelled: ' || private.leave_type_name(r.type) || ', '
    || private.leave_dates_text(r.start_date, r.end_date) || '.';
  if r.status = 'pending' then
    -- Those who were asked: there's nothing left to answer.
    for v_uid in select * from private.leave_approvers(me) loop
      perform private.notify(v_uid, 'leave_request', null, me, v_body,
        'leave_cancel:' || r.id || ':' || v_uid);
    end loop;
  elsif r.decided_by is not null then
    -- Approved leave taken back: the one who approved it hears.
    perform private.notify(r.decided_by, 'leave_request', null, me, v_body,
      'leave_cancel:' || r.id);
  end if;
  return private.leave_json(saved);
end $$;

revoke all on function public.news_article_update(text, bigint, boolean, boolean, text, text[], text, date) from public;
revoke all on function public.leave_cancel(text, bigint) from public;
grant execute on function public.news_article_update(text, bigint, boolean, boolean, text, text[], text, date)
  to anon, authenticated;
grant execute on function public.leave_cancel(text, bigint) to anon, authenticated;
