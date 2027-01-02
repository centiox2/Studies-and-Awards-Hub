-- A tighter database (docs/database-safety.md):
--   every table has row level security on, also those no one can reach
--   (a second lock, should the first ever be left open);
--   the shared passwords of before the personal accounts are gone;
--   the activity log is sealed every hour, so a change to it shows.

-- ---- The second lock -----------------------------------------------------------
do $$
declare t record;
begin
  for t in select c.oid::regclass as name
             from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname in ('private', 'public') and c.relkind in ('r', 'p')
              and not c.relrowsecurity
              and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e')
  loop
    execute format('alter table %s enable row level security', t.name);
  end loop;
end $$;

-- ---- The shared passwords ------------------------------------------------------
-- Personal accounts replaced them in November; the functions have refused
-- since. Their scrambled passwords go too. What an old app still asks at its
-- start keeps its answer.
drop function if exists public.admin_claim(text);
drop function if exists public.admin_login(text);
drop function if exists public.admin_recover(text, text);
drop function if exists public.admin_set_password(text, text);
drop function if exists public.admin_set_profile_password(text, text, text);
drop function if exists public.admin_create_recovery_code(text);
drop function if exists public.admin_has_recovery(text);
drop function if exists public.profile_login(text, text);
create or replace function public.admin_status()
returns text language sql security definer set search_path = '' as $$ select 'claimed'::text $$;
create or replace function public.profile_status()
returns jsonb language sql security definer set search_path = '' as $$ select '{}'::jsonb $$;
create or replace function public.profile_versions()
returns jsonb language sql security definer set search_path = '' as $$ select '{}'::jsonb $$;
drop table if exists private.admin_secret;
drop table if exists private.profile_secret;
delete from private.admin_tokens where user_id is null;

-- ---- The activity log's seals --------------------------------------------------
-- Each seal is a fingerprint of the rows since the one before, and of that
-- seal: one changed or missing row breaks every check after it. The nightly
-- backup takes the seals out of the building.
create table if not exists private.audit_seals (
  id        bigint generated always as identity primary key,
  from_id   bigint not null,           -- after this one
  to_id     bigint not null,           -- up to and with this one
  rows      int not null,
  first_at  timestamptz not null,
  last_at   timestamptz not null,
  hash      text not null,
  made_at   timestamptz not null default now()
);
alter table private.audit_seals enable row level security;
revoke all on private.audit_seals from public, anon, authenticated;

create or replace function private.audit_print(p_from bigint, p_to bigint, p_before text)
returns table (hash text, rows int, first_at timestamptz, last_at timestamptz)
language sql stable security definer set search_path = '' set timezone = 'UTC' as $$
  select encode(extensions.digest(coalesce(p_before, '') || coalesce(string_agg(
           encode(extensions.digest(jsonb_build_array(a.id, a.at, a.actor, a.actor_id, a.action,
             a.table_name, a.record_id, a.changed, a.old_row, a.new_row)::text, 'sha256'), 'hex'),
           '' order by a.id), ''), 'sha256'), 'hex'),
         count(*)::int, min(a.at), max(a.at)
    from private.audit_log a where a.id > p_from and a.id <= p_to
$$;
revoke all on function private.audit_print(bigint, bigint, text) from public, anon, authenticated;

create or replace function private.audit_seal()
returns void language plpgsql security definer set search_path = '' as $$
declare
  b private.audit_seals;
  v_to bigint;
  p record;
begin
  perform pg_advisory_xact_lock(hashtext('audit_seal'));
  select * into b from private.audit_seals order by id desc limit 1;
  -- (Not the last minutes: something may still be on its way in with a
  -- number before them.)
  select max(id) into v_to from private.audit_log
   where id > coalesce(b.to_id, 0) and at < now() - interval '10 minutes'
     and id < coalesce((select min(id) from private.audit_log
                         where id > coalesce(b.to_id, 0) and at >= now() - interval '10 minutes'),
                       9223372036854775807);
  if v_to is null then return; end if;
  select * into p from private.audit_print(coalesce(b.to_id, 0), v_to, b.hash);
  insert into private.audit_seals (from_id, to_id, rows, first_at, last_at, hash)
    values (coalesce(b.to_id, 0), v_to, p.rows, p.first_at, p.last_at, p.hash);
end $$;
revoke all on function private.audit_seal() from public, anon, authenticated;

-- Looks at every seal. {ok, seals, sealed_to, hash, broken: {from, to}}.
-- (Rows are kept for a year: seals of older ones only hold the chain.)
create or replace function private.audit_check()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  s private.audit_seals;
  v_before text;
  v_last bigint := 0;
  p record;
  n int := 0;
begin
  for s in select * from private.audit_seals order by id loop
    n := n + 1;
    if n > 1 and s.from_id <> v_last then
      return jsonb_build_object('ok', false, 'seals', n, 'broken',
        jsonb_build_object('from', v_last, 'to', s.from_id));
    end if;
    if s.first_at > now() - interval '364 days' then
      select * into p from private.audit_print(s.from_id, s.to_id, v_before);
      if p.hash <> s.hash or p.rows <> s.rows then
        return jsonb_build_object('ok', false, 'seals', n, 'broken',
          jsonb_build_object('from', s.first_at, 'to', s.last_at));
      end if;
    end if;
    v_before := s.hash;
    v_last := s.to_id;
  end loop;
  return jsonb_build_object('ok', true, 'seals', n, 'sealed_to', s.last_at, 'hash', v_before);
end $$;
revoke all on function private.audit_check() from public, anon, authenticated;

-- Every night: when it doesn't add up, every admin is told.
create or replace function private.audit_check_run()
returns void language plpgsql security definer set search_path = '' as $$
declare r jsonb := private.audit_check();
begin
  if (r->>'ok')::boolean then return; end if;
  perform private.notify_open(a.id, 'sign_in_change', null,
      'The activity log was changed',
      'Something in it is not as it was written. Look at Insights and security, and change the database’s password.',
      'sahub://page/settings', 'audit-broken-' || to_char(now(), 'YYYYMMDD'))
    from private.app_users a where a.active and a.role = 'admin';
end $$;
revoke all on function private.audit_check_run() from public, anon, authenticated;

do $$
begin
  perform cron.schedule('audit-seal', '20 * * * *', 'select private.audit_seal()');
  perform cron.schedule('audit-check', '50 0 * * *', 'select private.audit_check_run()');
end $$;
