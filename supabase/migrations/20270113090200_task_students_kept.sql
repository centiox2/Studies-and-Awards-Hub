-- The students on a task given by someone else stay as that person set
-- them when whoever does it saves it, as the app already shows them
-- (locked). Kept rather than refused, so every app version still saves.
do $$
begin
  if position('v_reference := before.reference' in
       pg_get_functiondef('public.report_save(text,jsonb)'::regprocedure)) = 0 then
    perform private.patch_function('public.report_save(text,jsonb)', array[
      array[$o$if not v_has_reviewers then v_more := before.more_reviewers; end if;$o$,
            $n$if not v_has_reviewers then v_more := before.more_reviewers; end if;
    if v_role = 'doer' then v_reference := before.reference; end if;$n$]
    ]);
  end if;
end $$;
