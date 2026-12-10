-- Problems (Settings › Problems) come with what led to them: the session,
-- page, window and system, and the last things done in the app (control
-- keys, dialogs, request names and counts; nothing anyone typed). The
-- newest occurrence's context is kept. Also whether it was a crash or a
-- handled fault the person was shown.

alter table private.error_reports
  add column if not exists context text not null default '',
  add column if not exists source text not null default '';

create or replace function public.report_error(p_token text, p_report jsonb)
returns void language plpgsql security definer set search_path to '' as $$
declare
  msg text := left(coalesce(p_report ->> 'message', ''), 2000);
  stk text := left(coalesce(p_report ->> 'stack', ''), 8000);
  ver text := left(coalesce(p_report ->> 'version', ''), 40);
  ctx text := left(coalesce(p_report ->> 'context', ''), 8000);
  src text := left(coalesce(p_report ->> 'source', ''), 40);
  fp text;
  v_who text := '';
begin
  if msg = '' then return; end if;
  begin
    if p_token is not null then
      perform private.token_role(p_token);
      v_who := coalesce(current_setting('app.actor', true), '');
    end if;
  exception when others then v_who := '';
  end;
  -- Accept shared diagnostics only from authenticated sessions.
  if v_who = '' then return; end if;
  perform pg_advisory_xact_lock(157050401);
  fp := encode(extensions.digest(msg || '|' || left(stk, 600) || '|' || ver, 'sha256'), 'hex');
  update private.error_reports
    set count = error_reports.count + 1, last_seen = now(),
        who = coalesce(nullif(v_who, ''), error_reports.who),
        context = case when ctx <> '' then ctx else error_reports.context end
    where fingerprint = fp;
  if found then return; end if;
  if (select count(*) from private.error_reports
      where who <> '' and first_seen > now() - interval '1 day') >= 300 then
    return;
  end if;
  insert into private.error_reports (fingerprint, message, stack, app_version,
                                     platform, who, context, source)
  values (fp, msg, stk, ver,
          left(coalesce(p_report ->> 'platform', ''), 40), v_who, ctx, src);
end $$;
