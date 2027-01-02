# Starting and quitting: how long, and what happens when

Measured on 2 January 2027 with the real Windows app: its own `main()`, its own encrypted
database on the disk with a big office's pretend data, the person kept signed in
(`tool/weight/start.ps1`, `perf.yml` with `test=start`). The server's address was one nothing
answers at, so these are starts without internet; what is asked online never holds the
first screen. The machine has **no graphics card**: a computer with one gains less from
4.0.0 to now.

"Cold" is with Windows' file cache emptied, as after turning the computer on, and the first
start of the day. "Warm" is with the app opened not long before. Cold times move by half a
second and more from one start to the next.

## 4.0.0 against the work before the start was looked at

Same machine, averages of 6 cold and 8 warm starts:

| | 4.0.0 | 0d43a9d9 |
|---|---|---|
| Warm: Home is drawn | 1.73 s | 0.23 s |
| Warm: the window shows | 1.81 s | 0.38 s |
| Cold: Home is drawn | 3.8 s | 2.1 s |
| Cold: the window shows | 4.7 s | 3.0 s |
| Quitting: the program has ended | 115 ms | 83 ms |

Nearly all of it is Windows drawing with Skia instead of Impeller ([memory.md](memory.md)).
Home is the first thing drawn: there is no screen to wait through before it.

## The start and quit work

0d43a9d9 against d3a1c0a8, on another (faster) machine:

| | Before | Now |
|---|---|---|
| Cold: longest pause after Home is drawn | 605–747 ms | 264–316 ms |
| Cold: answers every click without a pause, after Home | 0.9–1.1 s | 0.6–0.8 s |
| Cold: the window shows | 2.3–3.5 s | 2.2–2.9 s |
| Warm, first start of the day: the window shows | 355–446 ms | 260–307 ms (one 398) |
| Warm, any other start: the window shows | 253–445 ms | 273–335 ms (no change) |
| Quitting: the window is gone | 9–23 ms | 8–22 ms (no change) |
| Quitting: the program has ended | 49–129 ms | 49–92 ms (no clear change) |
| Quitting in the middle of starting | 169–235 ms | 176–225 ms (no change) |

No program was left running and no half-written file was left behind by any quit with the
new version.

## The order of the start

Warm, on the slower machine, from the app's own clock:

1. Settings put right if damaged, then read; the log; whether the last run ended well: 6 ms.
2. The database's key, the database, its checks: 25 ms (cold 30–195 ms).
3. Who is signed in: 3 ms.
4. **Home is drawn**: 70 ms.
5. Then, without holding it: the connection, what Home shows from the server,
   notifications, links.
6. Four seconds later, on background threads: the safety copy of the database, the day's
   backup, the copy of the key.

Opening the app asks the server 25 things, each once (`test/start_calls_test.dart` fails if
one is asked twice).

## What changed, and why

| Change | Why |
|---|---|
| The day's backup is read and encrypted on a background thread | It held the drawing thread, more with more data |
| Backups wait four seconds after Home | The first clicks have the computer to themselves |
| The database key is asked of Windows or Android once, not twice, and early | Secure storage can be slow on some phones (not measured on one) |
| The old data folder is only looked for when there is no new one | One question less to Windows |
| Quitting (`lib/services/closing.dart`): the window goes, timers and the live connection stop, the database is closed, the log is kept; two seconds at most for a step | So it always happens in a safe order. It isn't faster: Windows and the database already cleaned up after it |
| The log says how long each step of a start took | To see what is slow on a real computer |

**Quit within four seconds** and that start makes no backup; the next one does.
**Quit in the middle of the backups** and it is over in 85 to 258 ms. The unfinished copy is left
behind, encrypted like the database, and the next backup removes it.

## Tried and not kept

Showing the logo before Flutter is loaded, and reading the app's files ahead from the disk:
the same times within the noise (cold: Home drawn after 2.0 s without, 2.1 s with).

## What is left

- A cold start is the disk: Windows loads some 50 MB of program. Only a smaller app or
  staying by the clock helps.
- Starting with a slow connection or on a phone was not timed.
