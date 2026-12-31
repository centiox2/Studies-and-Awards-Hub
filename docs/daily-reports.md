# Daily reports

Daily reports is the page where staff log their work as tasks and managers
review it. Unlike client counts, it lives only online: every read and write
goes through Supabase functions that check who is signed in, so it needs
accounts to be switched on.

## Every entry is a task

- **Each task belongs to one person** and has:
  - a title and optional details;
  - an urgency: low, normal, high or urgent;
  - a due date;
  - a status: **To do**, **Doing**, **Blocked** (with a reason) or **Done**;
  - optionally, counts for the person's department, like
    "Visa lodgements: 3".
- **Marking a task done submits it for review.** The server sets the date it
  was submitted for; nobody picks it.
- **A reviewer then approves it, or returns it with a comment.** A returned
  task goes back on the person's list and no longer counts as submitted until
  it's sent again.
- **A submission can be withdrawn** (Undo) until someone reviews it.
- **Comments make up the task's timeline.** Every change is also kept in an
  audit trail.

## The two boards

1. **My board** (everyone): your tasks in three columns.
   - **To do:** everything on your list, whatever its status (To do, Doing
     or Blocked, changed on the card). Returned work comes first, then
     blocked and overdue work.
   - **In review:** what you've sent and is waiting for a reviewer.
   - **Approved:** what was approved in the last 7 days.

   Tap the circle on a card (or drag it onto In review) to mark it done
   and send it. Drag it back to take it back before anyone reviews it.
   Above the board:
   - **The add box:** type something like "Lodged visas 3 done" or "Call
     embassy tomorrow urgent". The app reads the count, "done", the due date
     and the urgency from the end of the line.
   - **Wrap up my day:** ticks your open tasks (those you were working on are
     ticked already) and submits them all at once.
2. **Team board** (people who review or oversee others): the team's work
   in four columns.
   - **To do:** everyone's open work, returned work and what people are
     doing first.
   - **Blocked:** with the reason.
   - **Needs review:** oldest first. Approve or Return it on the card, or
     drag it onto Approved, or back onto To do (which asks for a comment).
     **Approve all** approves everything waiting for you, after asking.
   - **Approved:** the last 7 days.

   Filters narrow it to a department, a person, an urgency, overdue work or
   work you assigned; **Assign a task** is beside them. Below, for those
   who oversee departments: who has reported (with a reminder to copy),
   the figures and department totals for a period, and PDF/Excel exports.

On a phone the columns sit one above the other, with Needs review first
on the Team board.

## Who sees and reviews what

| Role | Sees |
|---|---|
| Employee | Their own tasks |
| Department head | Their department's tasks |
| Manager (Operations Manager) | Every department |
| Admin and Director | Everything |

- **Reviewing:** you can never approve your own task. The person who assigned
  it, a department head for their department, or anyone who sees every
  department can review it.
- **Assigning:** directors, managers and heads can assign tasks to anyone.
  The person who assigned a task can see it even if it's outside their
  department.

## Departments

An admin manages departments in Settings → People → Departments:

- **Add your own.** A new department opens straight on to choosing who is
  in it. Each department card lists its people, marks its head, and shows
  the counts it records.
- **People:** tick who belongs to a department and mark one head. Ticking
  someone from another department moves them; unticking someone leaves
  them without a department. Managers already see every department, so
  they can't be made head.
- **Not in a department** lists every account without one. Tap a name to
  place it.
- **Order, rename, switch off or delete** from a card's menu. A department
  with recorded tasks or to-do items can't be deleted, only switched off,
  so its history stays. Deleting an unused one leaves its people without a
  department.
- Only people with accounts (Settings → People → Users) can be placed. A person's
  department and access can also still be set from their account.

## Notifications and reminders

- **You're notified** when something needs you: a task is assigned to you,
  submitted to you, approved, returned, commented on or blocked.
- **Reminders are created when the app checks the badge,** which happens
  about once a minute:
  - a task due today, or overdue (once per task);
  - for the person who assigned a task, once when it goes overdue;
  - from 4 pm Kenya time on a weekday, if you've submitted nothing today:
    "You haven't submitted anything for today yet".
- **The menu item and the bell show counts** of unread notifications and work
  waiting for your review.

## Offline and speed

- **The page opens at once** from a copy saved on the device, then refreshes
  quietly in the background.
- **Tasks added, changed or submitted while offline** are kept on the device
  and sent when you're back online. They keep the day the work was actually
  done, up to 7 days back.

## Where it feeds in

The daily AI summary at 17:05 reads these tasks, alongside the applications
updates and staff activity, to write the day's report.

## Starts after, copies and handing over (3.48)

- **Starts after:** a task can wait for another one (`report_start_after`,
  `after_id`). Until that one is finished it isn't late, isn't in the morning's
  numbers and isn't on Home; then whoever does it is told. Never in a ring.
- **Duplicate:** New task, filled in as a copy (`task_copy.dart`): without its
  dates, files, counts or ticks.
- **Every month** keeps the day it began on: the 31st stays the 31st after
  February (`repeat_day`).
- **Hand over work** (admins, Settings › People): someone's clients, open tasks,
  what they gave out or look over, groups and calls go to a colleague
  (`hand_over`, `hand_over_do`). Finished work and private chats stay.
