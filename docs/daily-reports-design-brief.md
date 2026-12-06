# Design brief: Daily reports redesign (S&A Hub)

## What I need

Redesign the **Daily reports** page of S&A Hub, an internal operations app for
Studies & Awards, a study-abroad agency (admissions, visas, finance,
marketing). Staff log their work here as tasks, and managers review it. The
features stay the same, but people find the current page confusing to look
at, use and navigate. I need a calmer, clearer design that someone can
understand in seconds.

Please design:

1. **Desktop** (1440 × 1000, Windows app) and **phone** (390 × 844, Android)
   versions of each screen below.
2. A clickable prototype of the main flow: add a task → set it to Doing →
   mark it Done → a manager approves or returns it.
3. Light mode first. Dark mode for the main screen only.

The page sits inside the existing app shell. On desktop that's a narrow left
icon rail plus a page header with the title and date. On phone it's a top
bar and a bottom navigation bar. Only design the page content.

## Who uses it

| Role | What they do here |
|---|---|
| Employee (most users) | Keeps their own task list, sends finished work for review, sees how it was reviewed |
| Department head | The same, plus reviews their department's work and assigns tasks |
| Operations Manager | Sees and reviews every department, assigns tasks |
| Director, Admin | See everything, assign, export |

Employees use it several times a day, often on a phone, in short bursts.
Reviewers use it once or twice a day on desktop to clear what's waiting.

## How it works (keep this behaviour)

- **Every entry is a task** owned by one person, with:
  - a title (required) and optional details (up to 4,000 characters);
  - an urgency: low, normal (the default), high or urgent;
  - a due date (optional);
  - a status: **To do**, **Doing**, **Blocked** or **Done**. Blocked needs a
    reason, which the manager sees;
  - optional department counts, like "Visa lodgements: 3" or "Applications
    submitted: 2". Each department has its own set of counts.
- **Marking a task Done sends it for review,** dated today; the server sets
  the date.
- **A reviewer approves it, or returns it with a required comment.** A
  returned task goes back on the owner's list to do again.
- **The owner can undo a submission** until it has been reviewed.
- **Each task has a timeline** of comments, review decisions and changes.
- **Managers can assign a task to someone.** The person gets notified, and
  the task shows who assigned it.
- **Notifications** (bell, with an unread count) cover: assigned to you,
  submitted to you, approved, returned, a comment, blocked, due today, and
  overdue. A reminder at 4 pm on weekdays says if you haven't sent anything
  today.
- **Quick entry:** typing "Lodged visas 3 done" or "Call embassy tomorrow
  urgent" fills in the count, Done, the due date and the urgency from the
  words at the end of the line.
- **"Wrap up my day":** a list of your open tasks with ticks, where you send
  the ticked ones for review in one go. Tasks you were Doing are ticked
  already.
- **Offline:** tasks added or changed offline are kept on the device and sent
  later. Show a small "Not sent yet" state on those tasks.

## What's wrong today (please fix)

1. **Too many competing actions on each task card:** a checkbox, "Unblock",
   and "Submit with details" all sit side by side. It isn't clear which one
   finishes a task.
2. **Three different ways to add work** (a quick line with a Done/To do
   switch, "Add with details", and "Wrap up my day"), and the Done/To do
   switch isn't self-explanatory.
3. **Status is shown only by which section a task is in** (Blocked, Doing,
   Submitted today), and changing it isn't obvious.
4. **Noise:** task numbers like `#2`, a green "1 submitted · 0 approved"
   banner, and scattered search, refresh and bell icons.
5. **On phones the tabs are cut off** ("My tasks…", "My subm…") and cards
   wrap awkwardly.
6. **The Team tab is dense:** period pickers, seven filters, figures,
   compliance and exports all compete with each other.

## Screens

### 1. Your day (default, everyone)
- One add box at the top, with quick entry as described above. Tapping into
  it offers "More details" for the full form.
- A glanceable summary of today: to do, doing, blocked, sent today.
- Your open tasks in one list:
  - sorted by blocked or overdue first, then urgency, then due date;
  - each task shows its status, title, due or overdue, who assigned it (if
    someone did), and the reason if blocked;
  - **one obvious main action per task: Done**. Status changes and editing
    live in a menu or in the task detail.
- **Sent today:** what you sent, with its review state (waiting, approved,
  returned) and Undo while it's still waiting.
- **Returned tasks** need to stand out at the top, with the reviewer's
  comment.
- **Wrap up my day** as a clear end-of-day action.
- **Empty state** for a fresh morning.

### 2. Sent for review (everyone)
Your submissions from the last 60 days, grouped by day, filterable by
waiting, approved and returned.

### 3. To review (reviewers only, with a count)
- A queue of submitted work, grouped by person.
- Approve in one tap; Return opens a comment box, which is required.
- Approve several at once.
- Show the department counts the person entered.

### 4. Team (heads, managers, director, admins)
- A period (today, this week, this month, chosen dates) and a department or
  person filter.
- Key figures: tasks sent, approved, open, blocked, overdue.
- **Who has reported** today or this period, per person, so the missing ones
  are obvious.
- Department totals of their counts.
- A list of tasks with simple filters: open, waiting, approved, blocked,
  overdue, assigned by me.
- **Assign a task** and **Export (PDF, Excel)** as secondary actions.
- Please make this calmer and easier to scan than a wall of filters.

### 5. Task detail (side panel on desktop, full screen on phone)
- Title, details, status, urgency, due date, department counts.
- Who it's for and who assigned it.
- The timeline: comments and review decisions.
- Actions: Done, change status, edit, delete, add a comment. When reviewing:
  Approve and Return.

### 6. Add or assign task (dialog or sheet)
- The full form. "Assign to" appears only for people who can assign.

### 7. Notifications (panel or sheet)
- Newest first, unread marked, "Mark all read", and tapping one opens its
  task.

## Brand and style

Match the existing app: calm, flat, lots of white space, clear hierarchy, no
gradients or heavy shadows.

| Token | Light | Use |
|---|---|---|
| Page background | `#F7F8FA` | Behind content |
| Surface | `#FFFFFF` | Cards, panels |
| Border | `#E3E6EB` (subtle `#ECEEF2`) | Hairlines, card edges |
| Text | `#15191F` / secondary `#3C4350` / muted `#5F6877` | |
| Accent (brand navy) | `#001A45`, hover `#0B2E6B` | Primary buttons, selected tab |
| Brand gold | `#F5B400`, soft `#FFF3CC` | Small highlights, selected nav item |
| Positive | bg `#E6F6EE`, fg `#16794A` | Approved, done |
| Warning | bg `#FFF4D6`, fg `#8A5A00` | Waiting for review, high urgency |
| Negative | `#C42B2B` | Blocked, overdue, returned |
| Neutral chip | bg `#F0F2F5`, fg `#475060` | To do |

- **Font:** Inter (400, 500, 600, 700).
- **Corner radius:** 9 px for buttons and inputs, 12 px for cards and dialogs,
  6 px for tags, and fully rounded for pills.
- **Spacing:** a 4 px scale (4, 8, 12, 16, 20, 24, 32).
- **Icons:** Material outline style.
- **Accessibility:** must stay usable at 200% text size and in dark mode.
  Never rely on colour alone for status; pair it with an icon or word.
  Touch targets at least 44 px on phone.

## Sample content

- **Person:** Amina Wanjiku, Applications department.
- **Blocked, overdue:** "Confirm offer letter with the admissions team",
  urgency high, due Wed 2 Dec, blocked: "Waiting for confirmation".
- **Doing:** "Follow up outstanding university application documents", due
  today.
- **To do:** "Prepare visa checklist for Brian Sample", due Fri 5 Dec,
  assigned by Ellis.
- **Returned:** "Update student file for Grace Otieno", comment "Add the
  passport expiry date".
- **Sent today, waiting for review:** "Submitted student visa application",
  with "Applications submitted: 1".
- **Team:** 14 people across 5 departments: Admissions & Applications, Visa
  Processing & Documentation, Finance & Accounts, Marketing & Business
  Development, and Administration & Operations.

## Wording

Short, plain and friendly. Use sentence case and verb-first buttons ("Mark
done", "Send for review", "Approve", "Return with comment"), and say "you"
and "your". No jargon.
