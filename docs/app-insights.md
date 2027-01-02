# Insights and security

How the office uses the app, what goes wrong in it, the devices it runs on,
and how safe things are: the app's own, in our own database, with no outside
service. One page, for admins with an account.

Counting use starts **switched off**. An admin switches it on, on the page
itself; it can be switched off again at any time. Errors, devices, security
and who opened what don't depend on that switch.

## What it shows

| Tab | What is in it |
|---|---|
| Overview | People, times opened, time and forms saved over the days, with the days before as a grey line; what is worth a look; most used; who uses it; the hours of the week; how often people come; last week's summary |
| Pages and features | How much each page and button is used and by how many people; the main features nobody used |
| Paths | Where people come from and go to around a page; forms opened but not saved |
| Visits | One visit played back step by step. **It is not a video** |
| Errors | Every problem, grouped, with the people it reached, the code's place, and "fixed" |
| Devices | What each computer and phone is, how long the app takes to open there, the memory it uses, and which are slow |
| Security | The check-up, unusual activity, who opened what, and "Someone is leaving" |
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
- In the counting, names are kept in two places only: who met an error, and
  who wrote a note. (Security, below, is by name: that is its purpose.)
- Settings › About tells everyone what is recorded.

In a small office a visit could still be guessed from the time and the role.
Tell the team before switching it on, and check what Kenya's Data Protection
Act asks of the office.

## Security

By name, always on, and told to everyone in Settings › About.

- **The check-up** counts eleven things each time the page is opened:
  authenticators, the rules for signing in, given passwords, unused accounts,
  columns that look private, the activity log's seals, and the backup. Each
  line that isn't in order has a button to the place to put it right.
- **Unusual activity**, also sent to the admins as a notification: a sign-in on
  a new device, five wrong passwords within an hour, wrong authenticator codes,
  a new admin, a list of 1,000 lines or more saved as a file, and someone
  reading far more tables or files than usual. Far above that, the server
  refuses for the rest of the hour.
- **Who opened what**: a client's file, a table, or a list saved as a file, one
  line an hour for the same thing. The app says only which one; the server
  looks the name up, and keeps nothing the person may not see. Without a
  connection up to fifty wait on the device, until the app is closed.
- **Someone is leaving** asks for your password, switches the account off, ends
  every sign-in, forgets its devices, and then hands over the work. Nothing is
  deleted. What is outside the app (e-mail, Drive, Airtable, shared
  passwords) is a list to tick; the app can't do that part.

A device says what it is five minutes after the app is opened: the model, the
processor, memory, screen and version, how long the app took to open, its
memory, and how many frames came late. Nothing about other programs or files.

Every Monday at 8:00 in Nairobi the server makes a summary of the week and sends
it to the admins.

## How long it is kept

Who opened what, and alerts: a year. Devices: until the device is removed.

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
  `tool/app_insights_sql_test.mjs`, and
  `20270217090000_insights_and_security.sql`, tested by
  `tool/insights_security_sql_test.mjs`. Everything is behind functions that check
  the signed-in account; the tables can't be read directly.

## Adding a button or a form

Give it a `ValueKey` as usual: it is counted by itself. For one of the main
features, add it to `mainFeatures` in `feature_names.dart`, so it is listed
when nobody uses it. Wrap a new form in `Usage.form('name', () => show…)` and
add its name to `_forms`.
