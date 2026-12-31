# Tables in the app (replacing Airtable)

Status: T1 and T2 are live since 2026-12-22. All 33 tables are copied since
2026-12-23 (4,500 records, 75,365 cells, no differences), view only and for admins
only. Decided 2026-12-22: all of the Airtable base's tables move into the app except
Password Manager (33 of 34). T3 (the Tables tab, view only) is in 3.26.0, and laid out
like Airtable in 3.27.0. T4 (changing records) is in 3.28.0, in practice copies until
a table moves over. T6 (fields, options and access) is in 3.29.0, ahead of T5 so
staff can be given practice copies. T5 (files, links and the calendar) is in 3.30.0.
Airtable's own views, row colours and row order are in 3.31.0, and so is changing
Airtable's tables in the app (asked 2026-12-24: all 33, both stay in use).

## What it has to hold

33 tables, about 390 fields: short and long text, dates (with or without a
time), money, numbers, tick boxes, one or several choices, email, phone,
people, attachments (18 fields) and links to other tables (6). There are no
formulas, lookups or roll-ups. The 6 AI summary fields come over as plain
text and no longer update.

## How it is kept

One general set of tables on the server, not one per Airtable table, so a new
table or column never needs an app release.

| Table | One row per | Holds |
|---|---|---|
| `private.grid_tables` | table | name, group, icon, order, who is in charge (`airtable` or `app`), Airtable table id |
| `private.grid_fields` | column | name, type, choices and colours, order, Airtable field id, whether it is sensitive |
| `private.grid_rows` | record | record id, cells (JSON by field id), who changed it and when, deleted at |
| `private.grid_history` | change | record, who, when, the cells before and after |
| `private.grid_access` | rule | table, person / role / department, level |
| `private.grid_views` | saved view | filters, sorting, grouping, hidden columns; personal or shared |

- **Record ids:** an imported record keeps its Airtable id (`rec…`). Student
  documents, visa tasks, favourites and timelines already point at those ids.
  New records get an id of the same shape.
- **Cells are keyed by field id**, so renaming a column loses nothing.
- **Choices are kept by id** with a name and colour, for the same reason.
- **Links** hold the ids of the records they lead to. Where Airtable has a column at
  both ends, both are kept: `grid_link_back` changes the other end in the same
  transaction, unless Airtable is still in charge of that table. A link column added
  in the app has no other end. A link to a deleted record stays and isn't shown, so
  putting the record back brings the link back. Names come from the other table, so
  only someone who may open that table sees them; others see how many there are and
  can't change them.
- **Deleting** a record, column or table hides it. An admin can put it back.

## Where it is

Its own **Tables** tab in the menu, beside Applications and Student tracker:
laid out as people know it from Airtable (asked 2026-12-22): the tables as tabs
along the top, then the view with Hide fields, Filter, Group, Sort and row height,
then the sheet edge to edge, with Airtable's tag colours, words and sorting (empty
cells first). Phones get a list first, then cards. The tab shows for admins and for anyone given at least one
table, so there is no separate page right to keep in step.

The strip of tabs (`grid_tabs.dart`): round arrows where there are more than fit, then
"3 hidden tables" (every table, to find, hide and order), New table, and Tools. An
admin leaves a table out of the tabs (`grid_tables.hidden`) or changes the order
(`grid_tables_order`) for everyone; that is about tidiness, not rights, so whoever may
open a hidden table still finds it in the list, in search and under Starred. What a
table is for (`description`) shows behind the ⓘ: Airtable's own comes with the nightly
copy, without the reference the app puts there when it makes a table; one that is only
in the app is described by who manages it.

## Who may do what

Nobody sees a table until they are given it; admins see all of them.

| Level | May |
|---|---|
| View | read, search, copy if they may export |
| Edit | also add, change and delete records |
| Manage | also change columns, choices and shared views |

Admins give a table to anyone (`grid_access_set`, or `grid_access_give` for several
at once, from Settings › People). So does the person who made the
table in the app, for that table only, and only View and Edit: giving or changing Manage
stays with admins. Anyone else who manages a table can't pass it on. A director only
views, whatever they are given.

The first column names the records: it can't be deleted, moved or marked sensitive. A
column's kind is fixed once it's added. A choice that is taken away is marked gone and
stays on the records that have it. While Airtable is in charge of a table, only who sees
a column can be changed here (the import leaves that alone).

Columns marked sensitive (bank account numbers, balances) are left out of what
the server sends to anyone without Manage, not just hidden on screen. The 14
money tables start with admins only.

## Two people editing at once

A change sends only the cells that changed, each with the value the person
saw. If one of them has changed since, that cell is refused and both values
are shown. Changes to different cells of the same record both go through.
Offline changes wait on the device, as student edits do today: in the same queue
(`edit_queue.dart`), for the tables opened since the app started. One that clashes
when it is sent stays there, and Try again puts it in place of the other.

## Files

Airtable's file links expire after a few hours, so files are copied, not
linked: into one folder per table in the office Google Drive ("S&A Hub tables", which
the app's own Drive pages leave out). `private.grid_files` says which Drive file a
file on a record is; the cell keeps the id, name, size and kind only. Every 5 minutes
`files_job` copies a few of those missing. Until a file is copied, or while Drive
isn't connected, it opens straight from Airtable. A file that fails to copy is listed
for admins and tried again; a table cannot be switched over while any are missing.

Whoever may change the record adds files (20 MB each, 100 in a cell, no programs) or
takes them off. On Android a photo can be taken for a record (`grid_photo.dart`): with
the device's own camera app, so no permission is asked for, made no larger than 2400
pixels a side, shown before it is added, and kept to try again when it can't be sent.
Taking one off leaves it in Drive, so History can put it back. The
server accepts only files that this record has, or had, in that column.

### The sheet, as in Airtable

Asked 2026-12-24: staff should feel no difference. Compared with Airtable's own screen
that day (its data side; the base has no automations or published forms and interfaces):

- **Cells:** dragging or Shift picks several; Ctrl+C, V and Z, Delete and the arrows
  work on them; the small square at their corner fills down or up; a tick box takes one
  click. Up to 200 records change in one go, sent ten at a time, and it stops at the
  first refusal. It goes on when another table is opened meanwhile. Undo puts a whole
  step back (one still being sent is stopped first), but never over what someone else
  changed since. When Airtable or the server is busy, changes wait on the device and go
  later. If records move between the corners of what's picked, only its first cell
  stays picked.
- **Pasting lines into a long text** that end like cells copied down a spreadsheet asks
  whether they go in one record or one each.
- **Records:** ticked by their number to copy or delete together, a right click for the
  rest, and arrows on an open record to go to the next.
- **Columns:** a heading is dragged to another place; each column can say something
  under the sheet and beside its groups (`summary` in the view's settings).
- **Hide fields, Filter, Group and Sort** open under their button and change the sheet
  as they are used. Phones keep a dialog with Apply.
- **Views** are also down the side, behind the menu button. A view changed is only
  changed for that person until they save it; Airtable changes it for everyone. One not
  changed here follows what others save; saving over a newer one asks first.
- **Undo and redo** (`grid_undo.dart`) cover cells, records added and records deleted,
  a list per table that lasts until the app is closed: Ctrl+Z, Ctrl+Y, buttons under the
  sheet, the ··· menu on phones. A record added in Airtable can't be taken back here.
  The page handles these keys and Ctrl+F, so they work wherever the last click was; the
  app's own Ctrl+Z (tracker numbers, recent changes) stays out of this tab.
- **Several records at once:** "Change a field" for the ticked ones. Emptying more than
  20 records asks first.
- **Pressing and holding** is the right click of a phone or tablet.
- **A phone number, email or link** in a cell can be called, written to or opened (web
  pages only). WhatsApp takes a number without a country as Kenya's.
- **Searching** tints what matches and says how many were found by a hidden field.

Left out: groups within groups, conditions within conditions,
dragging records into another order, a week in the calendar, and a
view's description.

## Finding things

- **Every table at once** (`grid_find.dart`, from the tables' tabs or list, Ctrl+Shift+F,
  and as "Table records" in the app's own Ctrl+K search). `grid_search` looks on the
  server, two letters or more: all the words must be in the record; a phone number is
  found however it's spaced, and as 07… or +254 7…. Dates, ticks and links aren't
  searched. Only tables the person may see, no sensitive column without Manage, nothing
  deleted or archived. Five records a table, then up to 50 of one. The one picked opens
  its table at that record (`gridRecordRequestProvider`).
- **Inside a table** (`grid_steps.dart`): Enter or F3 goes to the next cell found, with
  Shift to the one before, round the ends and into groups folded away. A phone goes from
  record to record.
- **My records** (`grid_mine.dart`): on top of the view and never saved in it. The
  server says (`grid_about`) which fields hold whose a record is (people fields, and ones
  called POC, Contact, Assigned to and the like) and which of their values mean the
  signed-in person, matched as the Student tracker's contacts are.
- **Totals** (`grid_totals.dart`): several cells picked show their count and, for numbers
  of one kind, sum, average, least and most in the line under the sheet; a click copies
  one. Shillings and dollars aren't added up.
- **A cell cut off** (`grid_peek.dart`) shows all it says when the mouse rests on it.
- **Open in Airtable** (`grid_airtable.dart`): in a record's menu and the right click,
  for tables that are there. The base and table ids come with `grid_about`.


## Comments, following and what changed

Kept in the app only; nothing of it goes to Airtable
(`supabase/migrations/20270115090000_grid_social.sql`, tested by
`tool/grid_social_sql_test.mjs`; in the app `lib/services/grid_social.dart` and
`lib/screens/tables/grid_talk.dart`).

- **Comments**: a part of the record's window. Whoever may see the table may read and
  write them, readers too. Your own can be changed and deleted; whoever manages the
  table may delete others'. `@name` tells that person, and only those who may see the
  table can be named. The sheet and the cards show how many a record has. They stay with
  a deleted record and are there again when it's put back; the writer's name stays when
  their account goes.
- **Follow** (the bell in the record's window): one notification for all that changed in
  a few minutes, saying who changed which fields, never what is in them. Columns with a
  lock are only named to those who manage the table. Several records at once (a copy from
  Airtable) make one notification with their number. Commenting, or being named, follows
  the record unless you stopped following it. Your own changes don't notify you, and
  nothing is sent to someone who no longer has the table.
- **Dots** mark records others changed since you last opened them (or since the table was
  first opened by you), and tables with such changes. Opening the record clears its dot;
  "Mark all as seen" in the table's menu clears them all. Made from the history, so a
  copy that changed nothing marks nothing, and a change in a column you can't see isn't
  shown. After 30 days, and past 500 records, they aren't marked.
- **Links**: `sahub://table/<table>/<record>`, from "Copy link" in the record's window
  and the right-click menu; with `/comments` it opens on the comments. The notifications
  use the same link.

## Records in tasks

A task can be linked to up to 20 records, from any table the person can open:
"Records" in the task's window, "A record" on a new task, or "New task" on the
record itself, which also lists its tasks (`private.task_records`).

- The task shows each record's name and the six fields that say most: a
  status, deadlines, other choices, dates, money (`grid_main_fields`). Never
  notes, files, links or fields that are hidden from the person.
- A change there goes by the table's own rules, to Airtable as well, and can
  be undone. It doesn't read the whole table, which would stay in memory;
  "Show all fields" does.
- Anyone who sees the task may link a record or take one off. A record of a
  table that isn't open to them is only counted.
- Finishing a task changes nothing in its records.

## Calendar

A view can show any table by one of its date columns (`calendar` in the view's
settings). Search and filters stay; grouping, sorting and columns are the sheet's. A
record takes the colour of its first single-choice column. Weeks start on Sunday, and
with a mouse a record is dragged to another day (one with a time keeps it).

## Board

A view can also show its records as cards in columns, by a single-choice column
(`board`, `boardCards` and `boardHideEmpty` in the view's settings; an app version that
doesn't know them shows the sheet). The columns are the choices in their order and
colour, with Empty first. Search, filters and sorting stay. A card shows the record's
name and the fields picked for it.

Dragging a card to another column changes that choice through the same path as the sheet
(`GridEditing.save`), so clashes, undo, waiting offline and Airtable work as they do
there. A record that can't be changed isn't dragged. The same without dragging: Move to…
on the card's menu, or M. On phones one column shows at a time, and holding a card opens
that menu.

## Printing

`grid_print.dart` lays out what the view shows (its columns, order, filter and groups) or
one record, with the `pdf` package, away from the screen's own thread; the dialog shows
the pages before they are printed, saved or shared. It needs the same right as copying
and exporting. Up to 3,000 records at a time. A calendar or board prints as a list.

## New tables

Everyone who has the Tables page may make a table, except those who only view
(`grid_table_make`): blank, from pasted, Excel or CSV rows, or with the fields of another
table they may see (columns marked sensitive only for those who manage it). Whoever makes
it manages it; admins see it; nobody else until access is given.

- **In Airtable as well** (the usual choice, and the app says that everyone in the
  Airtable base will see it there): made in Airtable first, with the scope
  `schema.bases:write`, then added here. Without that scope the app says so and offers to
  make it only here. What was asked for is kept in `private.grid_tables_expected`, with a
  reference from the app: trying again after no answer looks in Airtable for the table
  before making it, and the import takes it up instead of adding a second one.
- **Only in the app:** the app is in charge from the start. The nightly copy and compare
  leave it alone.
- **Names** are unique whatever their capitals, and some names are not free to use.
- **Limits:** 5 a day and 50 in all for each person (30 a day for admins).
- **Rename and delete:** only for a table that is only in the app, by those who manage
  it. Deleting hides it; an admin puts it back from All tables. A table in Airtable is
  renamed there, and the new name comes here with the next reading. One deleted there
  stays here until whoever manages it puts it away.

A table made only in the app can't be moved into Airtable later.

## Changing a table that is in Airtable too

Until a table is switched over it can be changed in both (`grid_write_back`):

- **From the app:** `grid_save` reads the record from Airtable, refuses a cell that was
  changed there meanwhile (both values are shown), sends the rest, and keeps what
  Airtable answers. `grid_add` makes the record in Airtable, which gives it its id; so
  adding needs the internet, while changes wait on the device as usual.
- **From Airtable:** while someone has the table open, what changed is read about every
  2 minutes (`grid_changes_next`; 10 when the month's calls run high). A record deleted
  in Airtable is found by the nightly copy.
- **Fields** can be added from the app by those who manage the table (`grid_field_add`):
  made in Airtable first, by its rules (a select needs an option; a link makes a field in
  the other table as well, so it takes someone who manages both). The Airtable token needs the scope `schema.bases:write`.
- **Tags** that aren't there yet are made while a cell is filled in
  (`20270125100000_grid_new_choices.sql`), by everyone who may change records: the app
  sends `new:<colour>:<name>` in place of an option's id, Airtable makes it as it takes the
  cell (`typecast`, sent only then), and its options are read again for the id and colour
  it gave. One called that already is taken instead.
- **Only in Airtable:** deleting records, files, renaming and deleting fields, changing options,
  and fields Airtable fills in itself or keeps by its own people (`locked` in the
  field's options). The app has no way to ask Airtable to delete anything.
- **Calls:** 2 for each change, 1 for a record, 1 for each open table every 2 minutes.
  They are counted one line each in `airtable_calls`, so a person saving never waits for
  a copy that holds the month's total.
- When Airtable takes a change but doesn't answer, the app says it can't be sure
  (`airtable_unsure`) and an edit that waits is sent again: the check against what the
  cell holds makes that safe.
- A record sent while a copy is being read is left alone by that copy (`sent_at`).

## Views from Airtable

A table opens on its first shared view until someone shows it another way on their
device. Airtable's API gives a view's name, kind and hidden fields, but not its filter,
sorting, groups, colours or a calendar's date: those were read from Airtable's screen
on 2026-12-24 and put in `grid_views` once, as shared views. They aren't kept in step
after that. Records are coloured by a choice column (`color` in the view's settings).

The order of the records is read every night from the table's first grid view
(`grid_view_order`). Only the order: a view with a filter leaves records out, so which
records there are always comes from the table itself.

## The trackers

Applications and Student tracker are filled from the tables known in
Airtable as `airtable_config.table_id` and `student_config.table_id`
(`supabase/migrations/20270131090000_trackers_from_tables.sql`, tested by
`tool/trackers_sql_test.mjs`). They ask nothing of Airtable themselves:

- `private.trackers_refresh()` runs each minute. When the table's version
  changed, the tracker's own copy is filled in again
  (`students_fetch`, `airtable_fetch`); what didn't change isn't written.
- While a table's `source` is `airtable`, the same function keeps it "seen"
  in working hours, so `grid_changes_next` reads it every five minutes. The
  nightly copy reads all of it.
- A change in Student tracker goes through `private.tracker_save`: to
  Airtable first while it's in charge, else straight into the table.
- An empty or archived table never empties a tracker: the last good list
  stays, and the page says what's wrong.

## Moving a table over

1. **Copy.** Columns, choices, records and files are copied. Airtable stays in
   charge, and the table can be changed in both (above).
2. **Compare.** Every night the two are compared record by record and cell by
   cell. Differences are listed for admins.
3. **Try.** Staff practise on a separate test copy that never reaches Airtable
   (`grid_tables.practice_of`; admins make, renew and remove it from the table's
   ⋯ menu). Admins only until they give it to others (Who has access).
4. **Switch.** After 7 nights with no differences, an admin puts the app in
   charge (below). Changes go back to Airtable for one month, so switching back stays
   possible. Someone still typing in Airtable shows up in the nightly compare.
5. **Finish.** Final export of everything, Airtable made read-only, sync
   removed, plan cancelled.

Order: Applications, Student tracker, visa and compliance, institutions and
onboarding, then the money tables.

The Applications and Student tracker pages stay: they are already filled from
their tables (above), so for them the switch changes nothing on the page.

## How a table is switched

In the table's Airtable window (its ⋯ menu), **Move it to the app**
(`grid_move_dialog.dart`, `20270201100000_grid_move.sql`). Admins only.

- **Ready?** (`grid_move_blocks`) 7 clean nights, a copy that works, no field only
  Airtable can work out, every file in Drive. Tables that link to each other go
  together (`grid_move_group`), so all of them have to be ready.
- **The move** (`grid_move`): Airtable is read one last time (at most 15 minutes
  before), a full copy is kept (`grid_backups`), and `source` becomes `app`.
- **For a month** (`grid_moves.until`) `grid_mirror_next` sends what changed, each
  minute, a record at a time. `grid_mirror` holds what Airtable is known to have, and the
  id it gave a record made here. Nothing is ever deleted there. A new record that got no
  answer isn't sent again until the compare has looked whether it's there.
  The same after a run that was stopped half way: it forgets what it added, so additions
  are counted outside it (`20270209090000_grid_move_added_once.sql`).
- **The compare** (`grid_mirror_check`, at night or when asked for) reads all of it and
  changes nothing on either side.
- **Back** (`grid_move_back`) once nothing waits, nothing differs, and nothing was made
  here that Airtable can't have (fields, files). Records made here take Airtable's id
  everywhere. Records deleted here come back, as they're still in Airtable.
- **The copy put back**, by hand, in the SQL editor; records made since stay:

  ```sql
  select id, name, made_at, records from private.grid_backups order by id desc;
  select private.grid_backup_put_back(<id>);
  ```

Student tracker links to nothing and has no files: it can go first. Applications
Tracker goes with GSR/SOP Tracker, which has files, so Google Drive comes first.

## Before the first switch

- Nightly and off-site backups running, and one restore tested.
- The Airtable forms, automations and interfaces in use, listed by the office:
  the API does not show them.
- The overlapping bank statement and welfare tables reviewed: which to move,
  merge or only archive.

## Building it

| Step | Result |
|---|---|
| T1 | Server tables, rights, history, and SQL tests |
| T2 | Import and nightly compare, with Applications copied read-only |
| T3 | The grid: view, search, filter, sort, saved views; phone layout |
| T4 | Editing, adding, history and restore, offline changes |
| T5 | Files to Drive, links between tables, calendar view |
| T6 | Columns, choices and access managed in the app |
| T7 | Writing back to Airtable, and the switch itself |

## Who else is here

While a table is on the screen the app says which cell its person is in and hears where
the others are (`grid_here`, `lib/services/grid_here.dart`): every 5 seconds with others
there, 12 alone, and at once when someone starts to change a cell. The cell gets a frame
in that person's colour with their name (a pencil: they're changing it), a card the same,
and their faces are along the bottom (at the top on a phone): a click says who is where
and goes there. Another table's tab shows who changed something in it in the last minute.
The answer has the table's version, so what someone here saved shows within seconds.
Someone not heard from for 30 seconds is gone. A column only managers see is never named.
