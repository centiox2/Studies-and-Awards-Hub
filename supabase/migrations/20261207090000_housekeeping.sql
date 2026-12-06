-- Nightly clean-up, so the database doesn't grow for nothing:
--   * error reports not seen for 30 days,
--   * the scheduler's run history after 14 days,
--   * news collection runs after 60 days.
-- The audit log is kept (it's the record of who changed what).

create or replace function private.housekeeping()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_errors int;
  v_runs int;
  v_news int;
begin
  delete from private.error_reports where last_seen < now() - interval '30 days';
  get diagnostics v_errors = row_count;
  delete from cron.job_run_details where start_time < now() - interval '14 days';
  get diagnostics v_runs = row_count;
  delete from private.news_runs where started_at < now() - interval '60 days';
  get diagnostics v_news = row_count;
  return jsonb_build_object('errors', v_errors, 'scheduler_runs', v_runs, 'news_runs', v_news);
end $$;

revoke all on function private.housekeeping() from public, anon, authenticated;

-- 3:30 am Nairobi.
select cron.schedule('housekeeping', '30 0 * * *', $$select private.housekeeping()$$);
