-- Costs kept for a client come back as they were left: the exchange rate
-- agreed with them, how long the course is, the bank figures typed in, and
-- whether their copy shows those. A course for everyone keeps only its
-- length: its rate stays the office's.
--
-- Older apps save without these (the last part has a default) and leave
-- what's kept as it is.

alter table private.cost_sheets
  add column if not exists extra jsonb not null default '{}'::jsonb;

-- [p_extra] as it's kept: {"rate": 90, "years": 2, "show": true,
-- "bank": {"living": …, "travel": …, "cover": …, "tuition": …, "paid": …}}.
-- Anything else in it is left out; an amount that can't be one is refused.
create or replace function private.cost_extra(p_extra jsonb, p_office boolean)
returns jsonb language plpgsql immutable security definer set search_path = '' as $$
declare
  kept jsonb := '{}'::jsonb;
  bank jsonb := '{}'::jsonb;
  k text;
  v jsonb;
begin
  if p_extra is null or jsonb_typeof(p_extra) = 'null' then return kept; end if;
  if jsonb_typeof(p_extra) <> 'object' then
    raise exception 'bad_costs' using errcode = '22023';
  end if;
  foreach k in array array['rate', 'years'] loop
    v := p_extra->k;
    if v is null or jsonb_typeof(v) = 'null' then continue; end if;
    if jsonb_typeof(v) <> 'number' or v::text::numeric <= 0 or v::text::numeric > 1000000 then
      raise exception 'bad_costs' using errcode = '22023';
    end if;
    if k = 'years' or not p_office then kept := kept || jsonb_build_object(k, v); end if;
  end loop;
  if p_office then return kept; end if;
  if p_extra->'show' = 'true'::jsonb then kept := kept || '{"show": true}'::jsonb; end if;
  if jsonb_typeof(p_extra->'bank') = 'object' then
    foreach k in array array['living', 'travel', 'cover', 'tuition', 'paid'] loop
      v := p_extra->'bank'->k;
      if v is null or jsonb_typeof(v) = 'null' then continue; end if;
      if jsonb_typeof(v) <> 'number' or v::text::numeric < 0 or v::text::numeric > 1000000000000 then
        raise exception 'bad_costs' using errcode = '22023';
      end if;
      bank := bank || jsonb_build_object(k, v);
    end loop;
    if bank <> '{}'::jsonb then kept := kept || jsonb_build_object('bank', bank); end if;
  end if;
  return kept;
end $$;

create or replace function private.cost_sheets_json(p_me bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'may_share', private.keeps_office(p_me),
    'figures', (select figures from private.cost_figures where id = 1),
    'sheets', coalesce((
      select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', s.id, 'name', s.name, 'place', s.place,
          'client', nullif(s.client, ''), 'money', s.money, 'lines', s.lines, 'office', s.office,
          'extra', nullif(s.extra, '{}'::jsonb),
          'may_edit', s.owner_id is not distinct from p_me or private.keeps_office(p_me)))
          order by lower(s.name), lower(s.place), s.id)
        from private.cost_sheets s
       where s.owner_id = p_me or s.office), '[]'::jsonb));
$$;

-- One function with the new last part, so a call with the older parts is
-- never in doubt about which is meant.
drop function if exists public.cost_sheet_save(text, bigint, text, text, text, text, jsonb, boolean);
create or replace function public.cost_sheet_save(p_token text, p_id bigint, p_name text, p_place text, p_client text,
  p_money text, p_lines jsonb, p_office boolean, p_extra jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_name text := private.tidy_line(p_name);
  v_place text := private.tidy_line(p_place);
  v_client text := private.tidy_line(p_client);
  v_office boolean := coalesce(p_office, false);
  v_lines jsonb := private.cost_lines(p_lines);
  v_extra jsonb := private.cost_extra(p_extra, v_office);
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
    insert into private.cost_sheets (owner_id, name, place, client, money, lines, office, extra)
      values (me, v_name, v_place, v_client, p_money, v_lines, v_office, v_extra)
      returning id into v_id;
  else
    update private.cost_sheets
       set name = v_name, place = v_place, client = v_client, money = p_money, lines = v_lines, office = v_office,
           -- (An older app doesn't say: as it was.)
           extra = case when p_extra is null then old.extra else v_extra end,
           updated_at = now(), owner_id = case when v_office then owner_id else coalesce(owner_id, me) end
     where id = p_id;
  end if;
  return private.cost_sheets_json(me) || jsonb_build_object('saved', v_id);
end $$;

revoke all on function private.cost_extra(jsonb, boolean) from public, anon, authenticated;
revoke all on function private.cost_sheets_json(bigint) from public, anon, authenticated;
revoke all on function public.cost_sheet_save(text, bigint, text, text, text, text, jsonb, boolean, jsonb) from public;
grant execute on function public.cost_sheet_save(text, bigint, text, text, text, text, jsonb, boolean, jsonb)
  to anon, authenticated;
