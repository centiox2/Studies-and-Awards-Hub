# Memory: what the app takes, and why

Measured on 2 January 2027: version 4.0.0 (8cc80ebc) against the same app after the
memory work (4ef1d051). Real release builds with a big office's pretend data and a person
signed in, weighed from outside (`tool/weight/weigh.ps1`) as the app goes through every
page three times. Both on the same GitHub machine, which has **no graphics card**: what
a graphics card would hold counts as the app's own memory here. A computer with its own
card shows smaller figures before and after, and a smaller difference.

Twice each at 3000×2000 (averages below; memory was within some 6% both times, but for
the clock: 100 and 125 MB in RAM now), once each
at 1920×1040.

## 1–3. Before, after, and how much less

"Own" is private memory: what the app keeps from other programs. "In RAM" is the working set.

| 3000×2000 | 4.0.0 | Now | |
|---|---|---|---|
| Just opened, own | 649 MB | 200 MB | −69% |
| Resting after use, own | 778 MB | 278 MB | −64% |
| Resting after use, in RAM | 805 MB | 315 MB | −61% |
| Highest, own | 978 MB | 405 MB | −59% |
| Minimised a while, own | 567 MB | 264 MB | −53% |
| Minimised a while, in RAM | 405 MB | 8 MB | −98% |
| Closed to the clock, in RAM | 215 MB | 113 MB | −47% |

| 1920×1040 | 4.0.0 | Now | |
|---|---|---|---|
| Just opened, own | 362 MB | 137 MB | −62% |
| Resting after use, own | 495 MB | 208 MB | −58% |
| Resting after use, in RAM | 507 MB | 233 MB | −54% |
| Highest, own | 619 MB | 357 MB | −42% |
| Minimised a while, in RAM | 273 MB | 8 MB | −97% |
| Closed to the clock, in RAM | 226 MB | 125 MB | −45% |

"Closed to the clock" is 15 to 30 seconds after the X; it goes lower once the app sleeps.

## 4. What changed, and why

| Change | Why |
|---|---|
| Windows draws with Skia, not Impeller (`windows/runner/main.cpp`) | By far the most. Impeller keeps the whole window several times over while it draws; Skia keeps to the cap the app gives it. It is also faster here |
| Windows' compact memory manager (`runner.exe.manifest`, SegmentHeap) | 10–20 MB less after use, in all three runs |
| Minimised, memory goes back to Windows, as it did in the tray | 405 → 8 MB in RAM |
| What was drawn is let go after a minute in another program, and the database's pages when asleep | Nobody is looking at it |
| Files to send are read one at a time; a backup is written in one piece | Ten attachments were all held at once; a backup was held twice, half as big again |
| Staff photos are made at the size they show | A full photo was held for a small circle |
| Tables makes only the records, headings and summaries in sight, and draws again only those that change | See Timing below |
| Applications: names looked up in an index, hidden rows not made | See Timing below |

## 5. Packages

Removed: `cupertino_icons` (nothing used it). None added, none replaced. The installed
app went from 63.4 to 63.1 MB.

## 6. How it's built

- One table widget for Applications and Student tracker (`lib/widgets/sorted_table.dart`), in place of two.
- Dates written one way (`lib/models/dates.dart`), each format made once.
- Four files and 24 functions nothing used are gone.

## 7. In the background

The notification helper (`docs/windows-agent.md`) stays as it was: 3.2–3.5 MB of its own.
Minimised or by the clock the app uses 0–0.6% of one core.

## 8. Processor, opening and quitting

| | 4.0.0 | Now |
|---|---|---|
| First picture, 3000×2000 | 2.7 s | 0.95 s |
| First picture, 1920×1040 | 2.5 s | 0.97 s |
| Quitting, 3000×2000 | 317 ms | 149 ms |
| Quitting, 1920×1040 | 353 ms | 142 ms |
| At rest on Home, 1920×1040, of a core | 99% | 7% |
| At rest on Home, 3000×2000, of a core | 156% | 85% |

At rest Home's clock strip still moved; since then it stops a minute after the last touch
(`docs/processor.md`).

**Timing** (milliseconds, two runs each; "longest" is the longest the app stood still):

| | 4.0.0 | Now |
|---|---|---|
| Opening Applications, longest | 312–344 | 7–9 |
| Picking a cell in a big table, each picture | 24–26 | 2 |
| Scrolling a big table across, drawing each picture | 61 | 12–13 |
| Scrolling a big table down, late pictures | 114–125 | 0 |
| Opening a big table, longest | 77–130 | 57–77, then halved: 84 → 39 on the machine of that run |

## 9. Tests

All four parts of the test suite, the analyzer, the server's tests, the window, update and
notification checks on Windows and the pictures of Tables and the lists passed on c932e293.

## 10. What is left

- Scrolling a wide table across still has late pictures without a graphics card (40–45 of some 220).
- The libraries themselves (the app's own code 25 MB, Flutter 20 MB, PDF 4.5 MB) are the floor.
- Flutter will take the switch to Skia away one day. Weigh Impeller again at each Flutter
  update (`perf.yml`, `test=weight`).

Tried and not kept: a smaller drawing cache (0–7 MB, not worth slower scrolling). Not
done: keeping converted files on disk (they may hold clients' papers), another framework
or Rust for the whole app (a rewrite; most of what was saved was in how the window is drawn).
