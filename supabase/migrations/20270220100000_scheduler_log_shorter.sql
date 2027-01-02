-- The scheduler's own log: the jobs that run every minute write about 10,000
-- lines a day saying "worked", and 14 days of them were a fifth of the whole
-- database (and would be a third). Those that worked are now kept for 3 days;
-- those that didn't, as before, for 14. Nothing of the office's is in it.
-- To take it back: the same with '14 days' for both.
select private.patch_function('private.housekeeping()', array[
  array[$o$  delete from cron.job_run_details where start_time < now() - interval '14 days';$o$,
        $n$  delete from cron.job_run_details
   where start_time < now() - interval '14 days'
      or (status = 'succeeded' and start_time < now() - interval '3 days');$n$]
]);
