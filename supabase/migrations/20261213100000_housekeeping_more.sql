-- Database upkeep (2.9.7): the nightly housekeeping also clears what only
-- grows, and the one foreign key without an index gets one.

create index if not exists student_contacts_user_id_idx
  on private.student_contacts (user_id);

create or replace function private.housekeeping()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_errors int;
  v_runs int;
  v_news int;
  v_notes int;
  v_tokens int;
  v_jobs int;
  v_audit int;
begin
  delete from private.error_reports where last_seen < now() - interval '30 days';
  get diagnostics v_errors = row_count;
  delete from cron.job_run_details where start_time < now() - interval '14 days';
  get diagnostics v_runs = row_count;
  delete from private.news_runs where started_at < now() - interval '60 days';
  get diagnostics v_news = row_count;
  -- Notifications someone has read, after 90 days (unread ones stay).
  delete from public.report_notifications
   where read_at is not null and created_at < now() - interval '90 days';
  get diagnostics v_notes = row_count;
  -- Sign-ins that ran out a week ago.
  delete from private.admin_tokens where expires_at < now() - interval '7 days';
  get diagnostics v_tokens = row_count;
  -- The figures an AI report was written from: the report itself is kept,
  -- the input copy only for 30 days.
  update private.ai_summary_jobs set input_snapshot = null
   where input_snapshot is not null
     and status not in ('queued', 'running')
     and created_at < now() - interval '30 days';
  get diagnostics v_jobs = row_count;
  -- Who changed what: one year.
  delete from private.audit_log where at < now() - interval '1 year';
  get diagnostics v_audit = row_count;
  return jsonb_build_object(
    'errors', v_errors, 'scheduler_runs', v_runs, 'news_runs', v_news,
    'read_notifications', v_notes, 'expired_sign_ins', v_tokens,
    'ai_inputs', v_jobs, 'audit', v_audit);
end $$;

revoke all on function private.housekeeping() from public;
