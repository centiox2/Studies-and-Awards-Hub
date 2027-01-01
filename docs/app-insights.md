# App insights

How the office uses the app, and what goes wrong in it: the app's own, in our
own database, with no outside service. One page, for admins with an account.

It starts **switched off**. An admin switches it on, on the page itself; it
can be switched off again at any time. Error reports were always sent and
don't depend on the switch.

## What it shows

| Tab | What is in it |
|---|---|
| Overview | People, visits, time and problems, against the days before; each day; the hours of the week; what is worth a look |
| Pages and features | How much each page and button is used and by how many people; the main features nobody used |
| Paths | Where people come from and go to around a page; forms opened but not saved |
| Errors | Every problem, grouped, with the people it reached, the code's place, and "fixed" |
| Visits | One visit played back step by step. **It is not a video** |
| Notes | What people sent with "What could be better?" in the account menu |

## What is recorded, and what never is

Recorded: the page, the button's own name in the code, forms opened and
saved, windows opened, the time in front of the app, the role, Windows or
Android, and the app's version.

Never recorded: what is typed, names of clients or staff, amounts, files, and
anything on the screen.

How that is kept:

- The app only sends names in `lib/services/usage/usage_words.dart`, a list
  made from the code itself (`dart run tool/usage_words.dart`; Checks fails
  when it is out of date). A key with a person's name or number in it is cut
  down to the part from the code, or not sent at all.
- The server accepts only short codes, and refuses anything else.
- Use is shown by role, not by name. A role with fewer than three people is
  shown as "Other", and a visit's start is rounded to the hour.
- Names are kept in two places only: who met an error, and who wrote a note.
- Settings › About tells everyone what is recorded.

In a small office a visit could still be guessed from the time and the role.
Tell the team before switching it on, and check what Kenya's Data Protection
Act asks of the office.

## How long it is kept

Steps of visits: 30 days. Daily totals: two years. People are only a
scrambled number, to count them, and that is removed after 30 days too. `private.usage_tidy()` runs with the nightly housekeeping.

## How it works

- `Usage` (`lib/services/usage/usage.dart`) counts in memory and sends one
  small batch every two minutes, and when the app goes out of sight. Time
  stops after three minutes without a touch. At most 400 steps and 400
  counts wait; nothing is written to the disk. When it is off, each call
  returns at once.
- `usageWatchProvider` asks the server whether it is on (`usage_state`).
- `ErrorReporter` sends errors. With no connection, or before signing in, the
  ten newest wait on the device and are sent later with the time they
  happened. A screen that stood still for 3 seconds, and a run that ended
  without being closed (`RunWatch`), are reported too. "Ended" can also mean
  that the PC was switched off, so these send no alert.
- Admins get a notification for a new problem, or a fixed one that is back:
  ten a day at most.
- Server: `supabase/migrations/20270213090000_app_insights.sql`, tested by
  `tool/app_insights_sql_test.mjs`. Everything is behind functions that check
  the signed-in account; the tables can't be read directly.

## Adding a button or a form

Give it a `ValueKey` as usual: it is counted by itself. For one of the main
features, add it to `mainFeatures` in `feature_names.dart`, so it is listed
when nobody uses it. Wrap a new form in `Usage.form('name', () => show…)` and
add its name to `_forms`.
