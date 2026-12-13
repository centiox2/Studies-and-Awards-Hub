-- Sync now ran into the 3-second limit the database puts on app requests
-- ("canceling statement due to statement timeout", server code 57014).
-- One sync reads Airtable over the web, a page at a time, and can take
-- several seconds; the app already waits up to 90 seconds for it.
-- PostgREST applies a function's own statement_timeout, so only this
-- function gets the longer limit. 80 seconds stays under the app's wait,
-- so a slow sync ends with a clear error instead of an app-side timeout.
alter function public.airtable_sync_now(text, boolean)
  set statement_timeout = '80s';
