-- Indexes for foreign keys that had none (Supabase's performance check):
-- deleting a user, report or article no longer scans these tables, and
-- lookups by these columns stay quick as they grow.
create index if not exists activity_changes_changed_by_idx
  on public.activity_changes (changed_by);
create index if not exists activity_reports_reviewed_by_idx
  on public.activity_reports (reviewed_by);
create index if not exists app_users_department_id_idx
  on private.app_users (department_id);
create index if not exists news_bookmarks_article_id_idx
  on private.news_bookmarks (article_id);
create index if not exists news_runs_source_id_idx
  on private.news_runs (source_id);
create index if not exists report_comments_user_id_idx
  on public.report_comments (user_id);
create index if not exists report_notifications_actor_id_idx
  on public.report_notifications (actor_id);
create index if not exists report_notifications_report_id_idx
  on public.report_notifications (report_id);
create index if not exists todo_team_items_changed_by_idx
  on public.todo_team_items (changed_by);
