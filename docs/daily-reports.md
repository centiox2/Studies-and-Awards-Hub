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

## The four tabs

1. **My tasks:** your to-do list, sorted by urgency and then by due date. It
   has two shortcuts:
   - **Quick line:** type something like "Lodged visas 3 done" or "Call
     embassy tomorrow urgent". The app reads the count, "done", the due date
     and the urgency from the end of the line.
   - **Wrap up my day:** ticks your open tasks (those you were working on are
     ticked already) and submits them all at once.
2. **My submissions:** what you've submitted over the last 60 days, by day,
   with how each was reviewed.
3. **Review:** submitted work waiting for your approval.
4. **Team:**
   - everyone's tasks you're allowed to see;
   - who has reported today, and totals by department;
   - tasks that are overdue or blocked;
   - assigning tasks to people, and PDF/Excel exports.

Only people who can review see the Review and Team tabs.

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
