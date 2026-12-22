-- Favourites ("starred"): clients, applications, pages and reports a
-- person stars to keep them first. Each person's own, so they follow them
-- to every device; nobody else sees them.
--
-- * private.favourites: one row per starred thing. kind is what it is
--   (client: a Student tracker record id; application: an application's
--   key; page: a menu page's name; report: a saved report's name), ref
--   which one. Up to 500 per person.
-- * public.favourites_list: the signed-in person's, oldest first.
-- * public.favourite_set: stars (p_on true) or unstars one. Starring
--   something already starred, or unstarring something that isn't, is
--   fine (nothing changes).

create table if not exists private.favourites (
  user_id bigint not null
    references private.app_users (id) on delete cascade,
  kind text not null
    check (kind in ('client', 'application', 'page', 'report')),
  ref text not null check (length(ref) between 1 and 256),
  created_at timestamptz not null default now(),
  primary key (user_id, kind, ref)
);
alter table private.favourites enable row level security;
revoke all on private.favourites from public, anon, authenticated;

-- The signed-in person's favourites: [{kind, ref}], oldest first.
create or replace function public.favourites_list(p_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('kind', f.kind, 'ref', f.ref)
                     order by f.created_at, f.kind, f.ref)
      from private.favourites f
     where f.user_id = me), '[]'::jsonb);
end $$;

-- Stars or unstars one thing for the signed-in person. Returns
-- {"on", "count"}: whether it's starred now and how many they have.
create or replace function public.favourite_set(
  p_token text, p_kind text, p_ref text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.token_user(p_token);
  v_ref text := btrim(coalesce(p_ref, ''));
  v_count int;
begin
  if p_kind is null
     or p_kind not in ('client', 'application', 'page', 'report') then
    raise exception 'bad_kind' using errcode = '22023';
  end if;
  if v_ref = '' or length(v_ref) > 256 then
    raise exception 'bad_ref' using errcode = '22023';
  end if;
  if p_on is null then
    raise exception 'bad_value' using errcode = '22023';
  end if;
  -- One change at a time per person, so the limit holds when two devices
  -- star at once.
  perform 1 from private.app_users where id = me for update;
  if p_on then
    if not exists (select 1 from private.favourites
                    where user_id = me and kind = p_kind and ref = v_ref) then
      if (select count(*) from private.favourites where user_id = me) >= 500 then
        raise exception 'too_many' using errcode = '22023';
      end if;
      insert into private.favourites (user_id, kind, ref)
      values (me, p_kind, v_ref)
      on conflict do nothing;
    end if;
  else
    delete from private.favourites
     where user_id = me and kind = p_kind and ref = v_ref;
  end if;
  select count(*) into v_count from private.favourites where user_id = me;
  return jsonb_build_object('on', p_on, 'count', v_count);
end $$;

revoke all on function public.favourites_list(text) from public;
revoke all on function public.favourite_set(text, text, text, boolean) from public;
grant execute on function public.favourites_list(text) to anon, authenticated;
grant execute on function public.favourite_set(text, text, text, boolean) to anon, authenticated;
