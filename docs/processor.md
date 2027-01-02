# Processor: what the app works on, and how hard

Measured on 2 January 2027 with the real Windows app (profile build) and a big office's
pretend data, each version twice, taking turns on the same GitHub machine
(`integration_test/cpu_test.dart`, `perf.yml` with `test=cpu`). "Before" is c932e293, which
already had the faster Applications and Tables of the memory work ([memory.md](memory.md)).
Times are of the thread that draws and answers clicks, taken from samples of what it was
running.

## Left alone

| | Before | Now |
|---|---|---|
| Home, after a minute: drawn in ten seconds | 487–508 pictures | 1 |
| Home, after a minute: work in ten seconds | 560–586 ms | 4–5 ms |
| Any other page | 3–6 ms | 4–6 ms |

Every page rests at 0.0–0.4% of one core. The drifting drawings and the clocks on Home
were the only thing that never stopped; they now come to rest (24 seconds for a panel's
drawing, a minute without the mouse or keyboard for the rest) and start again when someone
is there. While the window is hidden only two small things go on: a question to the server
every two minutes, for notifications, and sending changes that still wait to go online.

## When something changes

Ten changes one after the other, for all ten:

| | Before | Now |
|---|---|---|
| Applications open | 1,074–1,171 ms | 157–164 ms |
| Overview open | 274–305 ms | 165–183 ms |
| Revenue, Reports, Tracker, Inbox or Home open | 93–161 ms | 104–170 ms (no change) |
| A download from the server | 128–141 ms | 126–146 ms (no change) |
| 20 messages arriving | 212–223 ms | 213–219 ms (no change) |
| 20 notifications | 43–51 ms | about the same |
| Downloads, messages and notifications together | 179–214 ms | about the same |

So one change costs some 10–18 ms of work wherever the person is, about one picture's
worth, also with a download, messages and notifications at once.

## What changed, and why

| Change | Why |
|---|---|
| A day is made once and used again (`lib/database/fast_dates.dart`) | The biggest one. Windows asks the system for the time zone with every new date, some 0.03 ms each; Applications made thousands for each change |
| Drawings and clocks come to rest (`drifting_drawings.dart`, `app_used.dart`) | Home drew 50 pictures a second for nobody |
| A to-do list that comes back the same isn't drawn again | It was, every two minutes |
| The day's backup is read and encrypted on a background thread (`backup_service.dart`) | It held the drawing thread once a day, just after opening: [start-and-quit.md](start-and-quit.md) |

## Threads, and Rust

On threads of their own already: the converter, passwords, Excel files, the safety copies
of the database and, from now on, backups. What the server sends is unpacked off the drawing
thread too.

**Nothing was moved to Rust.** What is left on the drawing thread is mostly Flutter's own
drawing, and changes of 10–18 ms are too short to gain from being sent to another thread
and back. SQLite, the PDF and picture libraries are native already. Rust would add a
second language to build for Windows and Android and megabytes to the app, with no slow
part left for it.

## What is left

- Opening Staff (58–80 ms) and Revenue (40–54 ms) the first time takes three to five
  pictures' time. Seen only as a slightly late first picture.
- A whole download replaces the tables that changed in one go (about 5 ms here; more with
  years of data). Worth splitting only if the log of a real computer shows pauses.
- These computers have no graphics card. Drawing itself is heavier here than on one that has.
