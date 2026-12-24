-- What the Drive function knows of the person also says whether they may
-- link clients' folders, so it can say no before it makes one. An older
-- function ignores it.
create or replace function public.drive_who(p_token text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  u private.app_users;
  v_all boolean;
begin
  select * into u from private.app_users where id = private.token_user(p_token);
  v_all := private.user_sees_all_students(u.id);
  return jsonb_build_object(
    'uid', u.id,
    'admin', u.role = 'admin',
    'students', u.pages is null or 'students' = any (u.pages),
    'reports', u.pages is null or 'dailyReports' = any (u.pages),
    'sees_all', v_all,
    'may_link', private.account_may(u.id, 'drive_folders'),
    'folders', case when v_all then '[]'::jsonb else coalesce((
      select jsonb_agg(f.folder_id)
        from private.drive_folders f
        join private.students s on s.rec_id = f.rec_id
       where private.student_contact_user(s.contact) = u.id), '[]'::jsonb) end);
end $$;
revoke all on function public.drive_who(text) from public, anon, authenticated;
grant execute on function public.drive_who(text) to service_role;
