-- A new task with helpers chosen couldn't be saved ("column reference
-- u.id is ambiguous", 42702): report_save has a variable named u (the
-- person saving), and the query adding the helpers called the users table
-- u too. The table is called au there now.
select private.patch_function('public.report_save(text,jsonb)', array[
  array[$o$        select saved.id, u.id, me from private.app_users u
         where u.active and u.id <> saved.user_id
           and u.id in (select (x #>> '{}')::bigint$o$,
        $n$        select saved.id, au.id, me from private.app_users au
         where au.active and au.id <> saved.user_id
           and au.id in (select (x #>> '{}')::bigint$n$]
]);
