-- An own task is deleted by its owner; a task you gave is cancelled (the
-- history keeps it, and the person doing it is told). Not while it's sent
-- for review: the reviewer approves or returns it first.
create or replace function public.report_delete(p_token text, p_report bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  me bigint := private.token_user(p_token);
  r public.activity_reports;
  v_role text;
begin
  perform private.require_page(p_token, 'dailyReports');
  select * into r from public.activity_reports where id = p_report for update;
  if r.id is null then return; end if;
  v_role := private.task_role(me, r);
  if v_role not in ('own', 'assigner')
     or (v_role = 'own' and r.review in ('submitted', 'approved'))
     or (v_role = 'assigner' and r.review in ('submitted', 'approved')) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  delete from public.activity_reports where id = p_report;
  insert into public.activity_changes (report_id, changed_by, action, before)
    values (p_report, me, case when v_role = 'assigner' then 'cancelled' else 'deleted' end,
            to_jsonb(r));
  if v_role = 'assigner' then
    perform private.notify(r.user_id, 'reassigned', null, me, 'Cancelled: ' || r.description);
  end if;
end $function$;
