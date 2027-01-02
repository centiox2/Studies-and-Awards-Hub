-- Three functions nothing asks for any more: not the app, not another
-- function, not a job, and no version of the app since 6 December 2026.
-- None of them holds or changes any data by going.
--   sync_snapshot()          only ever answers "sign in" since November 2026
--   students_list(text)      the first Student tracker, for one day; students_read since
--   todo_save(text, jsonb)   the first To-do page, for one day; todo_sync since
-- To take one back: its text is in 20261112150000_security_pages_backup.sql,
-- 20261206150000_student_tracker.sql and 20261120090000_review_fixes.sql.
-- (Seven more that the app no longer calls itself stay: two are used by other
-- functions, five by versions of the app from December.)
drop function if exists public.sync_snapshot();
drop function if exists public.students_list(text);
drop function if exists public.todo_save(text, jsonb);
