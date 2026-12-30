-- A client's Timeline also shows the tasks linked to them through a record
-- of the Tables page (tasks no longer name students themselves).
--
-- A task counts as the client's when one of its records is:
--   * their own Student tracker record (an imported record keeps its id);
--   * one that links to that record, in a column open to the person;
--   * one called by their name, when no other client has the same name.
-- The last two only in tables open to the person, so the Timeline never
-- says anything about a record they can't see. Safe to run again.

create or replace function private.student_record_tasks(p_user bigint, p_rec text, p_name text)
returns setof bigint language sql stable security definer set search_path = '' as $$
  with l as materialized (
    select t.report_id, t.table_id, t.rec, r.cells,
           private.grid_told_level(p_user, t.table_id) as level
      from private.task_records t
      join private.grid_rows r on r.table_id = t.table_id and r.rec = t.rec
                              and r.deleted_at is null
      join private.grid_tables g on g.id = t.table_id and g.archived_at is null
  )
  select l.report_id from l where l.rec = p_rec
  union
  select l.report_id from l
    join private.grid_fields f on f.table_id = l.table_id and f.type = 'links'
                              and f.deleted_at is null
   where l.level > 0 and (l.level = 3 or not f.sensitive)
     and l.cells->(f.id::text) ? p_rec
  union
  -- (A record's name is cut at 60 letters: longer ones can't be compared.)
  select l.report_id from l
   where l.level > 0 and length(p_name) between 1 and 59
     and lower(private.grid_rec_name(l.table_id, l.rec, l.level))
         = regexp_replace(p_name, '\s+', ' ', 'g');
$$;
revoke all on function private.student_record_tasks(bigint, text, text)
  from public, anon, authenticated;

-- The tasks about a client (a record of theirs, their name in an older
-- task's reference, or a visa task for them)
-- that the caller may see, newest first. Empty without Daily reports.
create or replace function public.student_tasks(p_token text, p_rec text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  me bigint := private.student_documents_caller(p_token, p_rec);
  v_name text;
begin
  if exists (select 1 from private.app_users
              where id = me and pages is not null
                and not ('dailyReports' = any (pages))) then
    return '[]'::jsonb;
  end if;
  select lower(btrim(coalesce(name, ''))) into v_name
    from private.students where rec_id = p_rec;
  -- By name only when no other client has the same name: otherwise only
  -- the visa tasks made for this record.
  if v_name = '' or (select count(*) from private.students
                      where lower(btrim(coalesce(name, ''))) = v_name) <> 1 then
    v_name := '';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'id', t.id, 'description', t.description, 'status', t.status,
        'report_date', t.report_date, 'due_date', t.due_date,
        'created_at', t.created_at, 'updated_at', t.updated_at,
        'user_name', (select full_name from private.app_users where id = t.user_id),
        'visa', t.visa is not null)
        order by t.created_at desc, t.id desc)
      from (
        select r.* from public.activity_reports r
         where (r.visa->>'rec' = p_rec
                or r.id in (select private.student_record_tasks(me, p_rec, v_name))
                or (v_name <> ''
                    and strpos(lower(r.reference), v_name) > 0
                    and exists (
                      select 1 from unnest(string_to_array(r.reference, ' · ')) x(part)
                       where lower(btrim(regexp_replace(
                               x.part, '^(Applications:|Student tracker:)\s*', ''))) = v_name)))
           and private.can_see_task(me, r)
         order by r.created_at desc, r.id desc
         limit 50) t), '[]'::jsonb);
end $$;
