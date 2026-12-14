-- News is collected from 07:17 to 23:17 Nairobi time (04:17–20:17 UTC)
-- instead of round the clock: nobody reads it overnight, and the first
-- run of the morning picks up what was published (each source gives up
-- to 100 items a run). Saves 8 of the 24 runs a day.
select cron.schedule('news-collector', '17 4-20 * * *',
  'select private.news_scheduled()');
