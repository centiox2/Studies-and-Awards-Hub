# How the database is kept safe

| What | How it is known to hold |
|---|---|
| Nothing is read without a sign-in | `tool/every_function_sql_test.mjs` tries every function without one, with a made-up one, and admin ones as staff |
| Words typed by people never become commands | the same test sends 14 kinds of them to every function; `tool/injection_check.mjs` looks through all the code |
| No one reaches a table directly | the `private` schema is closed to the app, and every table has row level security as a second lock |
| The activity log can't be changed quietly | sealed every hour, checked every night; admins are told (`private.audit_check`) |
| Addresses in messages, news and tables can't open a file or program | `lib/services/open_outside.dart`, the only place that opens one |
| AI reads articles and questions as data | tests in `daily-ai-summary` and `news-ai`; links it gives are checked |
| Parts made by others with a known hole | GitHub's own warnings (Dependabot alerts), on since 2 January 2027 |
| The whole thing can be built again elsewhere | `tool/whole_database.mjs` makes it from nothing in every check |

Both tests find new functions, tables and code by themselves. A function that
takes no sign-in, or code made from words, has to be added to a list with the
reason.

## Put off: scrambling passport numbers and the like once more

The disks and the nightly backup are encrypted, and columns marked as
sensitive only go to full editors. Scrambling those cells again inside the
database would today protect nothing that isn't readable in Airtable, where
the same cells still are, and the copying both ways would stop working for
them. It belongs to the day a table moves off Airtable.

## Kept for now: the shared passwords of before the accounts

Personal accounts replaced them in November 2026, and signing in with one is
refused as long as there are accounts. Their scrambled copies and the
functions that go with them are still there, by the owner's choice
(2 January 2027). Removing them is for good, so it needs its own yes.

## For the owner of the Supabase project

These can't be done from the app, and need your sign-in to Supabase:

1. **Settings › Database › Reset database password**: a new one, kept only in
   your password manager. Nothing in the app uses it; the nightly backup does,
   so change it there too (the secret in the private repository
   `sa-hub-backups`).
2. **Settings › Database › Network restrictions**: direct connections only
   from the addresses you allow. The nightly backup connects from GitHub,
   whose addresses change, so this waits until the backup runs from a fixed
   place; the password is what guards it until then.
3. **Claude's connection**: in Claude's connector settings for Supabase,
   switch on read-only, and off again for the minutes a database update is
   put in.
4. **Account › Security**: two-step sign-in.
