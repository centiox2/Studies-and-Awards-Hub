-- Departments, managed by the admin: who is in each one (and who heads
-- it) set from the department itself, departments put in order, and ones
-- that were never used deleted outright.

-- Removes a department. Only one nothing was ever recorded under (no
-- daily-report tasks, no shared to-do items), so totals and history never
-- lose their department; anyone in it is left without one. A department
-- with history is switched off instead (admin_save_department, active
-- false).
create or replace function public.admin_delete_department(p_token text, p_id bigint)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  if not exists (select 1 from public.departments where id = p_id) then
    raise exception 'unknown_department' using errcode = '22023';
  end if;
  if exists (select 1 from public.activity_reports where department_id = p_id)
     or exists (select 1 from public.todo_team_items where department_id = p_id) then
    raise exception 'department_in_use' using errcode = '23503';
  end if;
  -- A head with no department left heads nothing.
  update private.app_users
     set report_access = 'employee', updated_at = now()
   where department_id = p_id and report_access = 'head';
  update private.app_users
     set department_id = null, updated_at = now()
   where department_id = p_id;
  delete from public.departments where id = p_id;
end $$;

-- Sets exactly who is in a department: p_members is
-- [{"id": user id, "head": true|false}, ...]. Those listed move into it
-- (from wherever they were); anyone in it who isn't listed is left
-- without a department. "head" makes them its head (managers stay
-- managers, who already see every department); a head no longer marked,
-- or moved out, goes back to employee.
create or replace function public.admin_set_department_members(
  p_token text, p_department bigint, p_members jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  ids bigint[];
  heads bigint[];
begin
  perform private.check_token(p_token);
  if not exists (select 1 from public.departments where id = p_department) then
    raise exception 'unknown_department' using errcode = '22023';
  end if;
  if jsonb_typeof(coalesce(p_members, '[]'::jsonb)) <> 'array' then
    raise exception 'bad_members' using errcode = '22023';
  end if;
  select coalesce(array_agg((m->>'id')::bigint), '{}'),
         coalesce(array_agg((m->>'id')::bigint)
                    filter (where coalesce((m->>'head')::boolean, false)), '{}')
    into ids, heads
    from jsonb_array_elements(coalesce(p_members, '[]'::jsonb)) m;
  if exists (select 1 from unnest(ids) i
             where not exists (select 1 from private.app_users u where u.id = i)) then
    raise exception 'unknown_user' using errcode = '22023';
  end if;

  -- Out of it: no department; a head of it is an employee again.
  update private.app_users set
      department_id = null,
      report_access = case when report_access = 'head' then 'employee'
                           else report_access end,
      updated_at = now()
    where department_id = p_department and not (id = any(ids));

  -- In it: moved here; heads as marked.
  update private.app_users u set
      department_id = p_department,
      report_access = case
        when u.report_access = 'manager' then 'manager'
        when u.id = any(heads) then 'head'
        when u.report_access = 'head' then 'employee'
        else u.report_access end,
      updated_at = now()
    where u.id = any(ids);
end $$;

-- Puts the departments in this order (ids first to last); any not listed
-- keep their place after them.
create or replace function public.admin_order_departments(p_token text, p_ids bigint[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform private.check_token(p_token);
  update public.departments d
     set position = o.n
    from unnest(p_ids) with ordinality as o(id, n)
   where d.id = o.id;
  update public.departments d
     set position = coalesce(array_length(p_ids, 1), 0) + d.position
   where not (d.id = any(coalesce(p_ids, '{}')));
end $$;

revoke all on function
  public.admin_delete_department(text, bigint),
  public.admin_set_department_members(text, bigint, jsonb),
  public.admin_order_departments(text, bigint[]) from public;
grant execute on function
  public.admin_delete_department(text, bigint),
  public.admin_set_department_members(text, bigint, jsonb),
  public.admin_order_departments(text, bigint[]) to anon, authenticated;
