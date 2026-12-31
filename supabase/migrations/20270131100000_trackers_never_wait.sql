-- The trackers' minute and the tables' reading of Airtable start at the same
-- second and mark the same two rows, in either order: now and then each
-- waited for the other, and the database stopped one of them until the next
-- minute. The trackers' never waits any more.
-- Safe to run again.

create or replace function private.trackers_refresh()
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_apps private.grid_tables;
  v_students private.grid_tables;
begin
  v_apps := private.tracker_table((select table_id from private.airtable_config
                                    where id = 1 and enabled));
  v_students := private.tracker_table((select table_id from private.student_config where id = 1));
  if extract(isodow from now() at time zone 'UTC') <= 6
     and extract(hour from now() at time zone 'UTC') between 5 and 15 then
    -- "Seen" for one more minute only: that's one read, not three.
    -- One being read this very moment is left alone, and never waited for.
    update private.grid_imports i
       set seen_at = greatest(i.seen_at, now() - interval '50 seconds')
      from (select n.table_id
              from private.grid_imports n join private.grid_tables g on g.id = n.table_id
             where g.source = 'airtable' and g.id in (v_apps.id, v_students.id)
               and (n.changes_tried_at is null
                    or n.changes_tried_at < now() - interval '270 seconds')
             order by n.table_id for update of n skip locked) due
     where i.table_id = due.table_id;
  end if;
  if private.tracker_version(v_students.id) is distinct from
     (select table_version from private.student_state where id = 1)
     or v_students.id is null then
    perform private.students_run(false);
  else
    perform private.students_note(null);
    -- The history of how many are where has every day, changed or not.
    if not exists (select 1 from private.student_stage_days where day = private.today()) then
      perform private.student_stage_snapshot();
    end if;
  end if;
  if exists (select 1 from private.airtable_config where id = 1 and enabled) then
    if private.tracker_version(v_apps.id) is distinct from
       (select table_version from private.airtable_state where id = 1)
       or v_apps.id is null then
      perform private.airtable_run('changes',
        case when v_apps.source = 'app' then 'Applications Tracker' else 'Airtable' end);
    else
      perform private.applications_note(null);
    end if;
  end if;
end $$;
