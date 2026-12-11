-- A note sent with Return (or Approve) can @mention people, like a
-- comment: each person named who can see the task is told. The doer is
-- already told about the decision, and the reviewer doesn't tell themself.
select private.patch_function('public.report_review(text,bigint,text,text)', array[
  array[$o$  v_note text := left(trim(coalesce(p_comment, '')), 1000);
$o$,
        $n$  v_note text := left(trim(coalesce(p_comment, '')), 1000);
  m record;
$n$],
  array[$o$    case when v_note = '' then saved.description else v_note end);
$o$,
        $n$    case when v_note = '' then saved.description else v_note end);
  for m in
    select distinct au.id
      from regexp_matches(v_note, '@([A-Za-z0-9][A-Za-z0-9._-]*[A-Za-z0-9])', 'g') x(g)
      join private.app_users au on au.username = lower(x.g[1]) and au.active
     where au.id is distinct from saved.user_id
       and au.id <> me
  loop
    if private.can_see_task(m.id, saved) then
      perform private.notify(m.id, 'mention', saved.id, me, v_note);
    end if;
  end loop;
$n$]
]);
