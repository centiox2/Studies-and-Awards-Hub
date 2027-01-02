-- Downloads only the rows that changed. Since sync_read_changed a device
-- gets only the groups of tables that changed, but each of those whole: one
-- application edited is the applications and their whole history again
-- (about 1.7 MB and 4,500 rows, for every device).
--
-- Here each table's rows are in blocks by their key, and the answer carries
-- a print of every block. The device sends back the prints it holds, and
-- only the blocks that aren't the same come. Nothing is stored for it and
-- nothing that was there changes: devices on an older version go on with
-- sync_read_changed. To take it back:
--   drop function public.sync_read_rows(text, text, jsonb);
-- (the app then asks by the group again, by itself).
--
-- What a sign-in may see is the same as in sync_read.

create or replace function public.sync_read_rows(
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
  money boolean := private.token_sees_money(p_token);
  history boolean := r in ('admin', 'director') and private.may_sync(pg, 'revenue_entries');
  tracker boolean := private.may_sync(pg, 'client_counts');
  apps boolean := private.may_sync(pg, 'applications');
  at timestamptz;
  mark text;
  t record;
  block text;
  prints jsonb;
  held jsonb;
  fresh text[];
  rows jsonb;
  tables jsonb := '{}'::jsonb;
  any_rows boolean := false;
begin
  -- The same mark as sync_read_changed gives, read before the data: a
  -- change landing in between makes the next check look again, never miss it.
  select s.at into at from public.sync_ping s where s.id = 1;
  mark := coalesce(extract(epoch from at)::text, '0') || ':' ||
    md5(coalesce(r, '') || '|' || coalesce(array_to_string(pg, ','), '*') ||
        '|' || money::text);
  if r is not null and p_mark is not null and p_mark = mark then
    return jsonb_build_object('unchanged', true, 'mark', mark);
  end if;

  for t in
    select * from (values
      ('staff', 'id', 1, tracker),
      ('weeks', 'id', 1, tracker),
      ('work_days', 'id', 16, tracker),
      ('client_counts', 'id', 256, tracker),
      ('staff_day_off', 'id', 64, tracker),
      ('day_notes', 'day_id', 16, tracker),
      ('app_settings', 'key', 1, true),
      ('count_changes', 'id', 64, tracker),
      ('revenue_entries', 'id', 64, money),
      ('revenue_changes', 'id', 64, history),
      ('applications', 'id', 256, apps),
      ('application_imports', 'id', 16, apps),
      ('application_changes', 'id', 256, apps)
    ) as x(name, pk, n, allowed)
  loop
    prints := '{}'::jsonb;
    -- (A key of words, the settings', is all in one block.)
    block := case when t.n = 1 then '''0''' else format('(x.%I %% %s)::text', t.pk, t.n) end;
    if t.allowed then
      execute format(
        'select coalesce(jsonb_object_agg(b, h), ''{}''::jsonb) from (
           select %1$s as b, left(md5(string_agg(x::text, e''\n'' order by x.%2$I)), 12) as h
             from public.%3$I x group by 1) q', block, t.pk, t.name)
        into prints;
    end if;
    any_rows := any_rows or prints <> '{}'::jsonb;
    held := p_have -> t.name;
    if held ->> 'n' is distinct from t.n::text or jsonb_typeof(held -> 'h') is distinct from 'object' then
      held := null;
    end if;
    -- Exactly as the device has it: not mentioned.
    continue when held -> 'h' = prints;
    fresh := array(select e.key from jsonb_each_text(prints) e
                    where held -> 'h' ->> e.key is distinct from e.value);
    rows := '[]'::jsonb;
    if cardinality(fresh) > 0 then
      execute format(
        'select coalesce(jsonb_agg(to_jsonb(x) order by x.%2$I), ''[]''::jsonb)
           from public.%3$I x where %1$s = any($1)', block, t.pk, t.name)
        into rows using fresh;
    end if;
    tables := tables || jsonb_build_object(t.name,
      jsonb_build_object('n', t.n, 'h', prints, 'rows', rows));
  end loop;
  return jsonb_build_object('tables', tables, 'mark', mark, 'empty', not any_rows);
end $$;

revoke all on function public.sync_read_rows(text, text, jsonb) from public;
grant execute on function public.sync_read_rows(text, text, jsonb)
  to anon, authenticated;
