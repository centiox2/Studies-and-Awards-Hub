# The Windows notifier

Notifications on Windows while S&A Hub is closed. A small program of its own,
`sahub_notifier.exe`, is installed beside the app. It has no window and no icon.

## How it works

1. **The key.** Signing in with "Remember me" has the app ask the online
   database for a key for this computer (`agent_enroll`). Only its fingerprint is
   kept online (`private.notify_agents`). On the computer it's in Windows Credential
   Manager, which ties it to the person's Windows account.
2. **Who speaks.** While the app is open it says what is new itself and the notifier
   stands by: no connection, no questions. It waits on the app's process, so it takes
   over as soon as the app closes, also when it crashed.
3. **Waiting.** It holds one live connection (Supabase Realtime) that only says
   "something is new". Then it asks `agent_news`, and also every 10 minutes, when the
   next to-do is due, when the computer wakes up and when the network changes.
   Without the live connection it asks every 2 minutes.
4. **Showing.** The database decides what pops up, for whom and when, and writes the
   words: the kinds that pop up, each person's choices, quiet hours and what they may
   open. They are the same rules and words as the phones'
   (`tool/notify_agent_sql_test.mjs` compares them with `push-sender`).
5. **Nothing twice, nothing missed.** It remembers the number of the newest
   notification (`HKCU\Software\StudiesAndAwards\SAHub\Notifier`, nothing private).
   After a day offline it asks for what came since that number. More than three are
   shown as one that counts them. The number is written before they're shown, so a
   crash in between leaves them under the app's bell instead of showing them again
   at each start.
6. **A click** opens `sahub://notification/<number>`, which starts the app if needed
   and goes to the right place.

With the notifier ready, closing the window really closes S&A Hub, unless it's set to
stay by the clock. Its settings and how it is are in Settings › Notifications.

## Why C++

Measured with the same work (one connection, one timer) on GitHub's Windows machines:

| | Memory of its own | Installed size | To keep up |
| --- | --- | --- | --- |
| Dart program | 8.4 MB | a runtime of its own | another build; Windows' notifications need C++ anyway |
| Rust program | 0.7 MB | small | a third language and its tools |
| C++ (chosen) | 3.2–3.5 MB with everything in it | part of the app's own Windows build | the same compiler as `windows/runner` |

The Rust figure is the bare connection; encryption and Windows' notifications, which are
Windows' own libraries in every language, bring it to about the same. The app already
has C++ in `windows/runner` (the sounds are shared), so nothing new is needed to build
it. Standing by it holds 1.6 MB. It uses 0–16 ms of processor a minute, and doesn't
grow after 25 questions. The check fails above 15 MB.

## Safety

- The key reads one person's notifications and nothing else. It can't write, and no
  service key is in it or in the app.
- It belongs to the sign-in it was made with. Signing out (here, from another device or
  by an admin), a new password, a switched-off account or a sign-in that ran out ends
  it. The notifier then says so once, takes its old notifications away, forgets the
  key and ends.
- Another person signing in on the same computer replaces it.
- Answers are limited to 256 KB, and words are escaped before Windows shows them.

## When something goes wrong

| | |
| --- | --- |
| No internet, or the online database is down | waits 4 s, 8 s… up to 5 minutes, never the same on every computer; then what came meanwhile |
| The live connection is blocked | asks every 2 minutes |
| It crashes | it starts itself again, unless it had run for less than a minute |
| A damaged key | ends; the app writes a new one |
| Started twice | the second one ends |
| Notifications are off in Windows | keeps its place; they're under the bell |
| The app updates | the installer stops it, replaces it and starts it again |
| The app is uninstalled | it ends, and its key and notes are removed |

## What is tried, and where

`tool/notifier/check.ps1` runs the real program against a made-up online database
(`server.mjs`), on GitHub. **Don't run it on a computer where S&A Hub is used**: it takes
the notifier's place. `windows-update-check.yml` does the same with the installed app.

| | Tried in |
| --- | --- |
| App open and notifier running: one of them speaks | check.ps1 |
| App closed, notifier running | check.ps1 |
| Internet or the live connection lost and back | check.ps1 |
| Signed out, or the sign-in ran out | check.ps1, `notify_agent_sql_test.mjs` |
| The same bell many times over | check.ps1 |
| Several while offline | check.ps1 |
| Switched off, or settings changed | `windows_notifier_test.dart`, check.ps1 |
| A click with the app closed | windows-update-check.yml |
| Started several times at once | check.ps1 |
| It crashes | check.ps1 |
| Installed over, and uninstalled | windows-update-check.yml |
| Windows restarted | by hand: GitHub's machines can't be restarted |

## Limits

- Offers that are overdue are still only said by the app itself.
- A sign-in lasts 30 days without use; after that the notifier asks to sign in again.
- After notifications are switched off in Windows and on again, Windows itself can go
  on saying they are off for a while; nothing shows until it notices.
- A to-do made on a phone can be up to 10 minutes late, when it's due that soon.

## Files

- `windows/notifier/`: the program (`main.cpp` what it does when, `online` the
  connection, `store` the key and its notes, `toast` Windows' notifications,
  `shared.h` the names it shares with the app).
- `windows/runner/notifier_link.*` and `lib/services/windows_notifier.dart`: the app's
  end. `lib/screens/settings/background_notify_tile.dart`: its settings.
- `supabase/migrations/20270214090000_notify_agent.sql`: the online part.
- `installer/client_tracker.iss`: stopping, starting and removing it.

It's built with the app (`flutter build windows`); there's nothing else to install.
