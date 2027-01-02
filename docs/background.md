# In the background: what runs when nobody is looking

Looked at on 2 January 2027: every timer, live connection, thread, listener and
notification of the app, on Windows and Android, and the small Windows notifier.

## Which program is there

| | What runs | In RAM | Of its own | Processor |
|---|---|---|---|---|
| Closed, "Remember me" on | only the notifier | small | 3.2–3.5 MB | 0–16 ms a minute |
| Minimised, or closed to the clock (not "Remember me", or chosen in Settings) | the app, asleep after 2 minutes; the notifier stands by | 8 MB a while after | 264 MB (3000×2000) | see below |
| Open | the app; the notifier stands by (1.6 MB, no connection) | | | [processor.md](processor.md) |

So for most people nothing of the app itself is kept running for notifications. The
figures are from [memory.md](memory.md) and [windows-agent.md](windows-agent.md).

## What changed now

| | Before | Now |
|---|---|---|
| Hidden: "anything new for me?" | every 2 minutes, 30 an hour | when the server rings; also every 10 minutes, 6 an hour, in case a ring was missed. Without the live connection still every 2 minutes |
| Hidden: someone in the office changes something | a download each time, on every computer | one when the window is shown again, or one each quarter of an hour: 4 an hour at most |
| The live connection was down for a while | what it missed came with the next question | asked for at once when it's back |
| Waiting for an admin to let a new device in, window hidden | a sign-in tried every 10 seconds | none; one at once when the window is shown |
| The app's look at its own memory (Windows) | every 5 seconds | every minute while hidden |

Notifications aren't later than before: the server already rang for each new one
(`report_notifications_ring`), which the two-minute question only repeated.

## Everything that repeats

"Rests" means: does nothing while the window is hidden, and catches up once when it's shown.

| What | How often | Hidden |
|---|---|---|
| The live connection (one, for data, Inbox and who is writing) | told by the server; its own sign of life | stays: it's what makes notifications come at once |
| Number on the bell | each minute | as above |
| Waiting changes are sent, and a lost connection made again | each minute | sends; waits with the rest |
| The day's turn, a to-do's time | each minute | stays: a to-do is said on time. It only looks at what's on this device |
| Changes made offline | each minute, only while some wait | stays until they're sent |
| To-do list, tables, news, Inbox, Daily reports, Visa board | 15 s–5 min, only on the page that shows | rests |
| An open chat | 5 s, and when it rings | rests |
| Who is in a table | while it's open | rests, and the others are told |
| New version | now and then | rests |
| Clocks, drawings, highlights | while someone is there | rests |
| Countdowns (taking a task back, recording) | each second, for as long as they show | short, end by themselves |

Pages kept open behind another one rest too, and all but the last are let go when the app
falls asleep.

**Threads.** Made for one piece of work and ended after it: passwords, backups, Excel files,
PDF and picture work, printing, each conversion. On Windows one thread each plays a sound or
shows the opening picture, and ends. None waits in the background.

**Listeners.** Each is let go by what made it: pages in `dispose`, the rest with their
provider. Signing out ends the live connection's, the bell's and the Inbox's. None was found
twice: of the app and the notifier only one speaks at a time, and they share the number of
the newest notification.

**Android.** With instant notifications (Firebase) nothing of the app runs when it's closed;
the 15-minute check is only planned where those don't work, by Android's own planner and
only with internet. To-dos are given to Android beforehand.

## A Rust program in the background?

There is a small native program already, the C++ notifier. The question is whether Rust
would do better.

| | C++ (there) | Rust |
|---|---|---|
| Memory | 3.2–3.5 MB with everything in it | a bare one 0.7 MB; encryption and notifications are Windows' own libraries in both and bring it to about the same |
| Processor | 0–16 ms a minute | no less: it waits on the same connection |
| Talking to the app | a process handle, a few registry values, a key in Windows Credential Manager | the same would have to be made again |
| Reliability | tried with lost internet, crashes, double starts, updates and uninstalling | all of that again |
| To keep up | the compiler the app needs anyway | another language and its tools |

**Kept as it is.** At most 1–2 MB could be won, for a second language and a rewrite of
something that works. A program that does the syncing too was also weighed: it would need
the database's key and its own copy of the rules for changes, and would save nothing for
those whose app really closes.

## What was left

- **Not "Remember me"**: closing the window leaves the whole app by the clock, because the
  sign-in ends with the app. Giving the notifier a key there would leave a way to read
  someone's notifications on a shared computer.
- **The 264 MB "of its own" while minimised** is mostly set aside, not in RAM (8 MB is).
  Less would mean ending the app; closing it does just that.
- **The sign of life of the live connection**: without it the server lets go.
- **Each chat message rings every open app**, also of people not in that chat: the ring says
  only "something", so that it gives nothing away. It costs a question of a few kilobytes.

## How it's tried

`test/cloud_sync_test.dart` counts the questions and downloads with the window hidden, with
and without the live connection, after a ring, after the connection was lost, and when it's
shown again. The notifier: `tool/notifier/check.ps1` ([windows-agent.md](windows-agent.md)).
