-- Downloads only when something changed (2.9.7).
--
-- Every synced table bumps public.sync_ping.at (private.bump_ping), so a
-- device that remembers the mark of its last full download can ask "anything
-- new?" first. The mark also covers what the token may read (role and
-- pages), so a change to someone's access always brings a full download.
-- Older apps keep calling sync_read.

create or replace function public.sync_read_if_changed(p_token text, p_mark text)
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
begin
  -- Read the mark before the data: a change landing in between makes the
  -- next check download again, never miss it.
  select s.at into at from public.sync_ping s where s.id = 1;
  mark := coalesce(extract(epoch from at)::text, '0') || ':' ||
    md5(coalesce(r, '') || '|' || coalesce(array_to_string(pg, ','), '*'));
  if r is not null and p_mark is not null and p_mark = mark then
    return jsonb_build_object('unchanged', true, 'mark', mark);
  end if;
  return jsonb_build_object('data', public.sync_read(p_token), 'mark', mark);
end $$;

revoke all on function public.sync_read_if_changed(text, text) from public;
grant execute on function public.sync_read_if_changed(text, text) to anon, authenticated;
