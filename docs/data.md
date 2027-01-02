# Data: how it is read, kept and kept in step

Measured on 2 January 2027 with the real Windows app (profile build) and a big office's
pretend data (1,500 applications with a history of 19,500 changes, 2,000 payments, half a
year of tracker numbers) in an encrypted file, each version twice, taking turns on the same
GitHub machine (`integration_test/data_test.dart`, `perf.yml` with `test=data`). "Before" is
3cb0273b. Milliseconds are the device's own work; making the answer and the journey over the
internet are not in them.

## Keeping in step with the online database

| | Before | Now |
|---|---|---|
| One application edited somewhere: comes down | 4,819 KB, 19,506 rows | 50 KB, 78 rows |
| … work on every device | 688–720 ms | 14–17 ms |
| … written to disk | 4,921 KB | 50–64 KB |
| One tracker number typed in | 313 KB, 49 ms | 26 KB, 9–10 ms |
| One payment added | 1,005 KB, 66–69 ms | 28 KB, 10 ms |
| The whole check every 6 hours: work | 576–583 ms | 163–182 ms |
| … written to disk | 5,759 KB | 12 KB |

A table's rows are in blocks by their number, and the device keeps a short print of each
block. It sends the prints it holds; only blocks that differ come back
(`public.sync_read_rows`), and of those only the rows that differ are written, all in one
transaction. Prints of rows edited here are dropped before they are sent, and every six
hours everything is read whole, as before. The test ends by comparing every row here with
every row online. Devices on 4.0.0 or older go on with `sync_read_changed`, and this app
does too if the online database has no `sync_read_rows`.

On the server (pretend office, PGlite) the answer to one edit takes 22 ms instead of 102.

## Questions the screens ask

| | Before | Now |
|---|---|---|
| The last change of every application | 24–25 ms | 15 ms |
| The history of 50 applications | 44–46 ms | 4 ms |
| 60 payment codes looked up | 18 ms | 8 ms |
| A day of changes, totals, a half-year report, a search | 0.6–6 ms | the same |
| Opening the file | 19 ms | 19 ms (35 in one of four) |
| Everything for a backup | 81–83 ms | 82–92 ms |

The price is one index: the file is 8.0 MB instead of 6.7 with 19,500 changes.

## Topic by topic

| Looked at | Found | Done |
|---|---|---|
| Indexes and plans, device | One application's history read the whole table; two indexes repeated a UNIQUE | One added, the two repeats dropped (`database.dart`) |
| Indexes and plans, server | Every query timed takes 1–3 ms and uses its index | Left: 27 foreign keys without an index and 53 unused indexes are on tiny tables |
| One question per row (N+1) | Payment codes, one pass over the notes each | One pass for all |
| Too much at once | The sync, above | By the row |
| Whole tables in memory | Applications, payments and a table of the Tables tab are held while used: the biggest real one is about 1.6 MB | Left: paging them would make every search and sum ask the server |
| Paging | News, lists and chats come in pages by the last one seen, not by number | Nothing to do |
| Transactions | A download was written in several | One, so it is there whole or not at all |
| Connections | One open connection on the device; the server's are shared by Supabase | Nothing to do |
| Prepared statements, batches | Rows were put in one statement each time | Prepared once per table, in one transaction |
| Safety of writes | `synchronous` is FULL | Left on purpose: a power cut must not lose work |
| Repeated data, JSON | Table records are JSON because their columns are the office's own; they are read by version, so only changed ones come | Left |
| Locks | No waiting seen; background jobs use under 1% of a core | Nothing to do |
| Asking again and again | Changes are announced; the two-minute question carries a mark and is answered "nothing new" | Nothing to do |
| Local copies | Five rolling copies, 1.9 MB each on a real PC | Left: they are the way back |
| Keeping and cleaning up | The scheduler's log was 12 MB, a fifth of the database | Kept 3 days (14 for what failed) instead of 14 |
| Unused functions | Three that nothing calls | Removed |

## Server changes, and how to take them back

All three are live since 2 January 2027; none touches a stored record.

| Migration | To undo |
|---|---|
| `20270220090000_sync_read_rows` | `drop function public.sync_read_rows(text, text, jsonb);` and the app asks the old way by itself |
| `20270220100000_scheduler_log_shorter` | Set the days back in `private.housekeeping` (log lines already deleted don't come back) |
| `20270220110000_unused_functions` | Create them again from the migrations that made them |
