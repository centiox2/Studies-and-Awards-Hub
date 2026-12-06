# Daily reports design: changes, round 1

The direction is right. Keep Your day, To review and Team as they are, and
make these changes:

## 1. Task detail panel (the biggest gap)

The panel opened from a task needs:

- **Status:** To do, Doing or Blocked. Choosing Blocked asks for a reason.
- **Urgency:** low, normal, high or urgent.
- **Due date,** with a date picker.
- **Title and details,** editable (details up to 4,000 characters).
- **Department counts,** editable. For Applications that's "Applications
  submitted" and "Offers received". If the department has none, leave the
  section out rather than showing "No department counts".
- **Who it's for and who assigned it,** when someone did.
- **A timeline with real entries:** created, assigned, comments, submitted,
  returned with the reviewer's comment, and approved, each with who and
  when.
- **Actions:**
  - for the owner: Mark done (the main action), Delete (secondary, with a
    confirmation);
  - for a reviewer opening submitted work: Approve (the main action) and
    Return with comment.
- On phone it opens full screen with a back arrow.

## 2. Urgency in lists

Add a small, quiet marker for high and urgent on task rows in Your day,
Team and To review. Show nothing for normal and low.

## 3. The Status button

Show the menu it opens: To do, Doing, Blocked. Blocked asks for a short
reason in the same menu or a small dialog.

## 4. Phone fixes

- **Remove the bottom navigation bar.** The page sits inside the app's
  existing shell, which has its own bottom bar.
- **Replace "Bell · 2"** with a bell icon and an unread count badge.
- **Show the count on the Review tab,** as on desktop.
- **Add "Wrap up my day"** below the open tasks.

## 5. Screens still to design (desktop and phone)

- **Sent for review:** the last 60 days grouped by day, with filters for
  waiting, approved and returned. Show the review comment on returned ones.
- **Notifications panel:**
  - a dropdown on desktop, a sheet on phone;
  - newest first, with unread marked;
  - "Mark all read";
  - tapping one opens its task.
- **More details (add a task):** the full form with title, details, status,
  urgency, due date and department counts. Managers also get "Assign to",
  with a person picker.
- **Wrap up my day:** a sheet listing your open tasks with ticks (Doing ones
  ticked already), optional counts, and "Send N for review".
- **Empty morning:** no tasks yet, with a friendly prompt to add the first
  one.
- **Not sent yet:** a task saved while offline, shown with a small "Not sent
  yet" label until it's sent.
- **Dark mode** of Your day.

## 6. To review

- **Show when each task was sent** ("Sent 10:42" or "Sent yesterday").
- **Tapping a task opens the detail panel** so the reviewer can read
  everything before approving.
- **"Approve selected"** stays as it is.

## Leave out

The "Preview as" and "Online" switches. The real page uses the signed-in
person's role and the actual connection.
