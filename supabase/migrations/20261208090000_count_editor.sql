-- Weekly tracker: who entered each number. The name is written here from
-- the sign-in that sent the change (private.note_actor sets app.actor), so
-- a device can't put someone else's name on a number. A row sent again
-- with the same numbers keeps the name it had.

alter table public.client_counts add column if not exists updated_by text;

create or replace function private.stamp_count_editor()
returns trigger language plpgsql set search_path = '' as $$
declare
  actor text := nullif(current_setting('app.actor', true), '');
begin
  if tg_op = 'UPDATE'
     and new.new_clients is not distinct from old.new_clients
     and new.existing_clients is not distinct from old.existing_clients then
    new.updated_by := old.updated_by;
  elsif actor is not null then
    new.updated_by := actor;
  elsif tg_op = 'UPDATE' then
    new.updated_by := old.updated_by;
  else
    new.updated_by := null;
  end if;
  return new;
end $$;

revoke all on function private.stamp_count_editor() from public, anon, authenticated;

drop trigger if exists stamp_count_editor on public.client_counts;
create trigger stamp_count_editor
  before insert or update on public.client_counts
  for each row execute function private.stamp_count_editor();
