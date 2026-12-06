-- Daily reports' list of people now says which Weekly tracker name each
-- account is linked to, so a staff member's profile can show their tasks,
-- students and to-dos next to their numbers.

create or replace function public.reports_meta(p_token text)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare
  me bigint := private.token_user(p_token);
  scope text := private.report_scope(me);
  my_dept bigint := (select department_id from private.app_users where id = me);
begin
  perform private.require_page(p_token, 'dailyReports');
  return jsonb_build_object(
    'today', private.today(),
    'now', private.kenya_now_text(),
    'me', private.user_json(me) || jsonb_build_object(
      'scope', scope, 'can_assign', private.can_assign(me)),
    'departments', coalesce((
      select jsonb_agg(to_jsonb(d) order by d.position, d.name)
      from public.departments d), '[]'::jsonb),
    'people', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', u.id, 'full_name', u.full_name,
               'department_id', u.department_id, 'active', u.active,
               'staff_id', u.staff_id)
             order by lower(u.full_name))
      from private.app_users u
      where scope <> 'own' or u.id = me), '[]'::jsonb),
    'mentionable', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', u.id, 'full_name', u.full_name, 'username', u.username)
             order by lower(u.full_name))
      from private.app_users u
      where u.active and u.id <> me), '[]'::jsonb)
  );
end $function$;
