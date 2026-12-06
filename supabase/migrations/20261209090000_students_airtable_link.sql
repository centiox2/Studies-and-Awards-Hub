-- Student tracker: say where the tracker lives in Airtable (base/table/view
-- ids, which are not secret and are useless without an Airtable sign-in),
-- so the app can open a student's record there to edit it.

create or replace function public.students_read(p_token text, p_version text default null::text, p_finished boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  a record;
  s private.student_state;
  v text;
  meta jsonb;
  v_rows jsonb;
  v_done int;
  v_done_mine int;
begin
  select * into a from private.student_access(p_token);
  select * into s from private.student_state where id = 1;
  p_finished := coalesce(p_finished, false);
  v := private.students_version(a.uid, a.sees_all, a.manages, p_finished);
  meta := jsonb_build_object(
    'version', v,
    'me', a.uid,
    'sees_all', a.sees_all,
    'manages', a.manages,
    'with_finished', p_finished,
    'last_ok_at', s.last_ok_at,
    'last_error', case when a.manages then s.last_error end,
    'calls_this_month', case when a.manages then private.airtable_calls_this_month() end,
    'airtable', (select ac.base_id || '/' || c.table_id || '/' || c.view_id
                   from private.student_config c, private.airtable_config ac
                  where ac.id = 1
                  limit 1));
  if p_version is not null and p_version = v then
    return meta || jsonb_build_object('unchanged', true);
  end if;

  with m as (
    select lower(contact) as k, private.student_contact_user(min(contact)) as uid
      from private.students where contact is not null group by lower(contact)
  ), x as (
    select st.*, m.uid,
           a.sees_all or coalesce(m.uid = a.uid, false) as everything
      from private.students st left join m on m.k = lower(st.contact)
  )
  select
    jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', x.rec_id,
      'n', x.name,
      's', x.status,
      'd', x.department,
      'c', x.contact,
      'u', x.uid,
      'v', case when x.visa then 1 end,
      'f', case when x.everything then 1 end,
      'x', case
             when x.everything then x.brief
             when cardinality(s.shared) > 0 then
               (select jsonb_object_agg(e.k, e.val) from jsonb_each(x.brief) e(k, val)
                 where e.k = any (s.shared))
           end))
      order by x.position) filter (where p_finished or not x.done),
    count(*) filter (where x.done),
    count(*) filter (where x.done and x.uid = a.uid)
    into v_rows, v_done, v_done_mine
    from x;

  return meta || jsonb_build_object(
    'columns', s.columns,
    'shared', to_jsonb(s.shared),
    'finished', v_done,
    'finished_mine', v_done_mine,
    'students', coalesce(v_rows, '[]'));
end $function$;
