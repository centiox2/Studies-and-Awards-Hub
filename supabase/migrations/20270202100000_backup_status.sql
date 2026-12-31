-- Whether the nightly copy of the online database was made.
--
-- * The nightly job writes down how it went (private.backup_done). It signs
--   in as the database's owner; the app can't write here.
-- * Admins see the last nights in Settings (backup_status).
-- * Each morning a night without a good copy is told to the admins once
--   (private.backup_check). Only after there has been a first good one.

create table if not exists private.backup_runs (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  ok boolean not null,
  tables int,
  records bigint,
  bytes bigint
);
create index if not exists backup_runs_at on private.backup_runs (at desc);
alter table private.backup_runs enable row level security;
revoke all on private.backup_runs from public, anon, authenticated;

-- (No label: it isn't listed in Settings, where it could be switched off.)
insert into private.notification_kinds (kind, label, hint, pops_up, page, sort) values
  ('backup', '', '', true, null, 31)
on conflict (kind) do update set label = excluded.label, hint = excluded.hint,
  pops_up = excluded.pops_up, page = excluded.page, sort = excluded.sort;

create or replace function private.backup_done(
  p_ok boolean, p_tables int default null, p_records bigint default null,
  p_bytes bigint default null)
returns void language sql security definer set search_path = '' as $$
  insert into private.backup_runs (ok, tables, records, bytes)
  values (coalesce(p_ok, false), p_tables, p_records, p_bytes);
  delete from private.backup_runs where at < now() - interval '400 days';
$$;

create or replace function private.backup_check()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_last timestamptz := (select max(at) from private.backup_runs where ok);
  v_day date := (now() at time zone 'Africa/Nairobi')::date;
  u record;
  n int := 0;
begin
  if v_last is null or v_last > now() - interval '26 hours' then return 0; end if;
  for u in select id from private.app_users where active and role = 'admin' loop
    perform private.notify_open(u.id, 'backup', null,
      'Last night’s online backup wasn’t made',
      'The last good one is from '
        || to_char(v_last at time zone 'Africa/Nairobi', 'FMDD FMMonth, HH24:MI')
        || '. See Settings, Data.',
      'sahub://page/settings', 'backup:' || v_day || ':' || u.id);
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.backup_status(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if private.token_role(p_token) <> 'admin' then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'last_good', (select jsonb_build_object('at', at, 'tables', tables,
                                            'records', records, 'bytes', bytes)
                    from private.backup_runs where ok order by at desc limit 1),
    'late', coalesce((select max(at) < now() - interval '26 hours'
                        from private.backup_runs where ok), false),
    'runs', coalesce((
      select jsonb_agg(jsonb_build_object('at', at, 'ok', ok) order by at desc)
        from (select at, ok from private.backup_runs
               order by at desc limit 14) r), '[]'::jsonb));
end $$;

revoke all on function private.backup_done(boolean, int, bigint, bigint) from public, anon, authenticated;
revoke all on function private.backup_check() from public, anon, authenticated;
revoke all on function public.backup_status(text) from public;
grant execute on function public.backup_status(text) to anon, authenticated;

-- 8 in the morning in Nairobi: well after the job, which can start late.
do $$
begin
  if to_regnamespace('cron') is not null then
    perform cron.schedule('backup-check', '0 5 * * *', 'select private.backup_check()');
  end if;
end $$;
