-- Downloads only what changed. Until now every change anywhere made every
-- device download the whole workspace again (about 1.8 MB, most of it
-- the applications' history) and rewrite all of it.
--
-- The tables come in four groups that are replaced together on the
-- device (the tracker's tables refer to each other). Each answer carries
-- a fingerprint of every group as this sign-in sees it; the device sends
-- back the fingerprints it holds, and groups that match are left out.
-- What a sign-in may see is decided by sync_read, exactly as before.

create or replace function private.sync_group_tables()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    'tracker', jsonb_build_array('staff', 'weeks', 'work_days',
      'client_counts', 'staff_day_off', 'day_notes', 'count_changes'),
    'settings', jsonb_build_array('app_settings'),
    'revenue', jsonb_build_array('revenue_entries', 'revenue_changes'),
    'applications', jsonb_build_array('applications', 'application_imports',
      'application_changes')
  )
$$;

create or replace function public.sync_read_changed(
  p_token text, p_mark text, p_have jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  r text := private.token_role(p_token);
  pg text[] := private.token_pages(p_token);
  at timestamptz;
  mark text;
  everything jsonb;
  part jsonb := '{}'::jsonb;
  groups jsonb := '{}'::jsonb;
  g record;
  t text;
  fp text;
  have jsonb := coalesce(p_have, '{}'::jsonb);
begin
  -- Read the mark before the data: a change landing in between makes the
  -- next check download again, never miss it.
  select s.at into at from public.sync_ping s where s.id = 1;
  mark := coalesce(extract(epoch from at)::text, '0') || ':' ||
    md5(coalesce(r, '') || '|' || coalesce(array_to_string(pg, ','), '*') ||
        '|' || private.token_sees_money(p_token)::text);
  if r is not null and p_mark is not null and p_mark = mark then
    return jsonb_build_object('unchanged', true, 'mark', mark);
  end if;
  everything := public.sync_read(p_token);
  for g in select key, value from jsonb_each(private.sync_group_tables()) loop
    fp := md5((
      select jsonb_object_agg(x, coalesce(everything -> x, '[]'::jsonb))
      from jsonb_array_elements_text(g.value) as x
    )::text);
    groups := groups || jsonb_build_object(g.key, fp);
    if have ->> g.key is distinct from fp then
      for t in select jsonb_array_elements_text(g.value) loop
        part := part || jsonb_build_object(t,
          coalesce(everything -> t, '[]'::jsonb));
      end loop;
    end if;
  end loop;
  return jsonb_build_object('data', part, 'groups', groups, 'mark', mark,
    -- Nothing online at all (the device decides what that means; a part
    -- of the tables can't say).
    'empty', not exists (
      select 1 from jsonb_each(everything) e
      where jsonb_typeof(e.value) = 'array' and jsonb_array_length(e.value) > 0),
    'partial', jsonb_typeof(have) = 'object' and have <> '{}'::jsonb
      and (select count(*) from jsonb_object_keys(part)) <
          (select count(*) from jsonb_object_keys(everything)));
end $$;

revoke all on function private.sync_group_tables() from public;
revoke all on function public.sync_read_changed(text, text, jsonb) from public;
grant execute on function public.sync_read_changed(text, text, jsonb)
  to anon, authenticated;
