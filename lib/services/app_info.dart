import 'dart:io' show Platform;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// The app's version and what changed in each release. [version] must match
/// pubspec.yaml (a test checks), so Settings, the "What's new" window and
/// the installers all say the same.
abstract final class AppInfo {
  static const version = '4.0.0';

  /// Who designed and built the app (Settings › Updates).
  static const developer = 'Mikiyas Welela';

  /// Show "What's new" after an update (the real app only; tests leave it
  /// off so it never covers the screen under test).
  static bool showWhatsNew = false;

  /// "Windows PC · OFFICE-PC": the kind of device and its name, so people
  /// can tell their sessions apart.
  static String get device {
    final kind = kIsWeb
        ? 'Web browser'
        : switch (defaultTargetPlatform) {
            TargetPlatform.windows => 'Windows PC',
            TargetPlatform.android => 'Android phone',
            TargetPlatform.iOS => 'iPhone',
            TargetPlatform.macOS => 'Mac',
            TargetPlatform.linux => 'Linux PC',
            TargetPlatform.fuchsia => 'Device',
          };
    if (kIsWeb) return kind;
    try {
      final name = Platform.localHostname.trim();
      return name.isEmpty || name == 'localhost' ? kind : '$kind · $name';
    } catch (_) {
      return kind;
    }
  }

  static String get platform => kIsWeb ? 'web' : defaultTargetPlatform.name;

  /// Newest first.
  static const releases = <Release>[
    Release('4.0.0', 'January 2027', [
      'Clients: everything about someone on one page. Their path from enquiry to visa is on top, with the day of each step, and below it what every table says about them.',
      'Names spelt in two ways are found by themselves. Where it isn’t certain, whoever looks after the client is asked once, and an answer can be taken back.',
      'Home follows your job: what waits in your department’s tables, and how many of your clients are at each step.',
      'The Inbox and the conversations on tasks are drawn anew in the app’s own design: the list and the chat side by side, with Unread, People, Groups and Tasks above them.',
      'Windows: notifications keep coming after you quit the app, from a tiny program of its own. Switch it on or off in Settings › Notifications.',
      'A message on a task pops up on phones and computers, each task shows how many are new, and the number goes when you read them.',
      'Phones: the keyboard comes up smoothly, without the page jumping.',
      'Signing in is safer: each sign-in works only on its own device, and what can’t be undone asks for your password again.',
      'Admins: a code from your phone when you sign in, rules for new devices, office hours and the oldest version allowed, all in Settings.',
      'Admins: App insights is now Insights and security, with charts of how the app is used, the devices it runs on, a safety check-up, unusual activity, who opened what, and a step by step for someone who leaves.',
      'Settings › You › Theme has “Lighter on this device” for slow computers and phones.',
      'The drawings behind the sign-in page also float on Home, Updates and a new task, and come to rest by themselves.',
    ]),
    Release('3.55.1', 'January 2027', [
      'Updates come from a new address of their own. Nothing else changes: the app still finds and installs them by itself.',
    ]),
    Release('3.55.0', 'January 2027', [
      '“What could be better?” in your account menu: tell the admins what is slow, confusing or missing.',
      'Problems in the app are reported by themselves more completely, also those from before you signed in or without internet.',
      'Admins: a new page, App insights, with the problems people met, each once and marked as fixed when it is, and what people wrote.',
      'App insights can also count which pages and buttons are used, by role and never by name, and nothing anyone types. It is off until an admin switches it on; Settings › About says what is counted.',
    ]),
    Release('3.54.0', 'January 2027', [
      'Every page follows one design: the same sizes of letters, corners, bars and shadows, and each field’s name stands above it where it stays readable.',
      'Phones: students per contact person fit the screen, dates aren’t cut off, cards side by side are equally tall, and Revenue’s download sits beside the month.',
      'Every search works the same: a cross or Esc clears it, Enter picks the only one left, and one that fails can be tried again.',
      'Buttons say they’re working while they save, and on a phone you feel a small tick when you tick something off or swipe far enough.',
      'What you save is finished also when you leave the page or close the window before it’s done, and a mistake is still told.',
      'Inbox: what you type while a message for later is being saved stays in the box.',
      'To-do: “Friday later” keeps Friday, and a to-do’s time goes with it when you send it to Tasks.',
      'Tools: costs that are all in shillings need no exchange rate, and a form that was replaced is the one you send.',
      'More of the app is in Swahili.',
    ]),
    Release('3.53.0', 'January 2027', [
      'Signing in: the drawings behind the logo float and the stars twinkle. On a phone the page is filled from top to bottom, with the form on a sheet of its own.',
      'Inbox: votes in a poll move as they’re given, and small faces show who chose what. A poll can end by itself, keep votes secret and let others add answers, and it says who hasn’t voted yet.',
      'Tools: forms show a picture of their first page. Choose List for the short cards.',
      'Tools: Links keeps the pages everyone looks for, like visa portals and where biometrics are booked. Anyone can add one, and Ctrl+K finds them.',
      'Tasks: each level of urgency has its icon wherever it’s chosen and on the board. Urgent has one of its own, so it isn’t told by colour alone.',
      'The gold line in the logo follows its curves as it’s drawn, while something loads and while an update downloads.',
    ]),
    Release('3.52.1', 'January 2027', [
      'Much less of the computer’s memory is used for a moment when a page, a tool or a window opens, most of all on sharp screens. Big parts slide in without fading.',
      'Windows: after the computer goes off suddenly, the app opens again and your settings and drafts are kept. Opening it twice at once no longer shows an error.',
      'Leave: when someone takes back a request nobody has answered yet, those who were asked are told.',
      'Work saved offline that couldn’t be sent says so on every page, not only on Tasks. A to-do whose task was discarded is an ordinary to-do again.',
      'Revenue: a search counts every payment it finds, however many, and a press beside the Edit transaction window no longer closes it.',
      'News: admins can take the effective date off an article again.',
    ]),
    Release('3.52.0', 'January 2027', [
      'A new look for signing in, choosing who you are and the lock screen. Every password box can show what you typed, and says when Caps Lock is on.',
      'Search (Ctrl K) finds colleagues, groups and settings too, marks the letters you typed, and says so when nothing matches.',
      'Settings: choose the theme from small pictures of it. Going from one view of a page to another slides the mark along, and every such switch looks the same.',
      'Clients: open a payment from the student’s page with its receipt, work out their costs, and find their records in Tables. A payment or an application leads back to its client.',
      'Costs kept for a client come back whole: the rate you agreed, how long the course is and the bank’s figures.',
      'Tasks: giving out work says who is on leave. Someone else’s change shows while the task is open, and work you made offline isn’t lost or doubled when it goes up.',
      'Inbox: show only unread chats, open a colleague’s profile from a chat, and see who is away.',
      'News and Home read themselves again while they’re left open. A finished article can go to a colleague, a to-do or a task.',
      'When something can’t be read, the page says so in plain words with Try again, and all alerts above a page can be opened at once.',
    ]),
    Release('3.51.0', 'January 2027', [
      'Photos, voice messages, files and forms can be kept in the office’s own file storage, so the online database doesn’t fill up. Each file is locked before it leaves, and opens as it always has. Nothing changes until an admin sets the storage up.',
      'Admins: Settings › Data shows how much is in the file storage, and says when files can’t get there.',
    ]),
    Release('3.50.0', 'January 2027', [
      'Tools is a new page with the file converter, course costs, templates, forms and currencies together.',
      'Tools: Costs works out what a course costs a client. Choose the course, tick what counts, change any amount and see the total at once, with the money they need to show in the bank. Send the client a clean copy on WhatsApp, as a picture or a PDF.',
      'Tools: Templates keeps the messages you send clients, in groups. Copy one with a press or fill it in first, and paste many at once from a document. They’re no longer in the message box of a chat.',
      'Tools: Forms keeps the office’s forms, as files or links, ready to send to a client on WhatsApp.',
      'Home: the time in Sydney, Perth, London, Berlin, Toronto, New York and Auckland, and whether it’s a good time to call. Customise can hide it.',
      'Inbox and task conversations move more: chats light up as messages come, opening one is smoother, and going to an answered message shows the way there.',
    ]),
    Release('3.49.0', 'January 2027', [
      'Revenue: Currencies has its own tab. Convert one currency into another, typing in either box, and see how the rate moved over a month, three months, a year or five years. The same amount in every currency is under it.',
      'Clients: Message them (the speech bubble on a client’s page) writes a WhatsApp message or an email from a template, with their name and details filled in. You read it over and send it yourself.',
      'Messages: type / in an empty message box to use a template. Keep your own; admins and department heads can make ones for the whole office.',
    ]),
    Release('3.48.0', 'December 2026', [
      'Ticks: one while the person is offline, two once it’s with them, and two in colour when they’ve opened it. Someone who is online gets two ticks at once.',
      'Inbox: polls, messages sent later, stars, pinned messages, and choosing several messages to forward, copy or delete.',
      'Inbox: set a status, see when someone was last here (you can hide yours), give a group a picture and a description, and read announcements for the whole office.',
      'Clients: Call again keeps the day to call someone, and it shows on your Home page that day.',
      'Tasks: duplicate a task, or let one start after another. It isn’t late until then, and whoever does it is told when it can start.',
      'Revenue: choose the student a payment is for, compare the same days of two periods, and convert between shillings, pounds, euros, Australian, New Zealand and Canadian dollars. Rates are updated once a day.',
      'Leave: public holidays are in the calendar and don’t use up days, and half a day can be asked for.',
      'Swahili: choose it in Settings › Appearance. Dates, reports and less used pages are still in English.',
      'Android: share photos, files and text from other apps into S&A Hub, and hold the app’s icon for shortcuts.',
      'Admins: hand over someone’s clients, tasks and groups to a colleague, see how each night’s online backup went, and free up room used by old chat files.',
    ]),
    Release('3.47.0', 'December 2026', [
      'Inbox: who is typing shows in the list too, also for the conversations of your tasks. What you began to write stays there as a draft, and an @ marks a chat where you were named.',
      'Inbox: search inside one chat, and see all its photos, files and links in one place.',
      'Messages: react with any emoji, see who has seen a message, and listen to voice messages faster. Press Up in an empty box to change your last message; on a phone, swipe a message to answer it.',
      'Ticks: one means sent, two that it reached their app, three (in colour) that they opened it. In a group they count once that’s so for everyone, and “Who has seen it” names each person.',
      'Messages: when you’re reading further up, new ones no longer move the page. A button says how many there are.',
      'Inbox and task conversations move: messages, reactions and ticks appear smoothly, and three dots show that someone is typing.',
      'On phones: a small window opened from a chat or a task is in the middle of the screen again.',
      'Tables (admins): a table can be moved from Airtable to the app once it’s ready. A copy is kept, changes still go to Airtable for a month, and it can be moved back.',
    ]),
    Release('3.46.0', 'December 2026', [
      'Applications and Students are filled from the app’s own tables: what someone changes on Tables shows there within a minute. A student’s window opens their record here instead of Airtable.',
      'Inbox: a payment can be shared again.',
      'Tasks: the + in a conversation has the same menu as the Inbox, so you can share a task, a record, revenue or news there too.',
      'File converter: after you add a file, it shows once, with one row of things to do. The other choices are folded away.',
      'Windows: the window has its own title bar, in the app’s colours and with rounded corners on Windows 11.',
      'Notifications on your computer or phone start with where they’re from, such as “Inbox: Ellis” or “Tasks: Ellis returned your task”.',
    ]),
    Release('3.45.0', 'December 2026', [
      'Inbox: one Share window for tasks, Airtable, revenue, news and pages, with a search that finds as you type. A single payment can be shared too.',
      'Inbox: a message makes the app’s sound also when its chat is open. Under a name in the list you see who is typing, and typing @ offers everyone in the office.',
      'Inbox: conversations of your tasks show among your chats. The dot goes as soon as a chat is opened, and a notification opens the message it’s about.',
      'Notifications: a new card with who it’s from, and buttons to reply, open it or mark it as read.',
      'Tasks: New task and Assign a task have a new look. Something from Airtable, a payment or a file can be put on a checklist step, also while you type it. Records is now called Airtable there.',
      'Menu: a starred page shows once, under Starred. To-do comes after Team.',
      'On phones: the keyboard opens and closes smoothly in chats, and the panel on Home and this page have more room.',
      'Updates: checking no longer says you’re offline when GitHub is only busy. The opening window on Windows moves smoothly.',
    ]),
    Release('3.44.0', 'December 2026', [
      'Tasks: on a phone each task is a slip of its own. The coloured band on top says how it stands and when it’s due, so you can see where one ends and the next begins.',
      'Menu: closed, rest the mouse on it to see the names over the page. Ctrl+B opens and closes it.',
      'Menu: drag its edge to make it wider, fold the headings you don’t use, and drag what you starred into your own order. Starred pages and tables also show when it’s closed.',
      'Menu: icons stay in place when it opens, a gold line marks the page you’re on, and pointing at an icon says what’s waiting there.',
      'Menu: light or dark and signing out are under your name. In Settings › Appearance you can also show what you opened last.',
    ]),
    Release('3.43.0', 'December 2026', [
      'Inbox: a new page to write to a colleague or a group you make yourself. Only the people in a chat can open it, admins included, and what is written is stored encrypted. The conversations of your tasks are there too.',
      'Inbox: share a task, a record, a student, news or revenue in a chat. Each person sees only what they may open.',
      'Home: what to do first is in a panel at the top, and what waits for you is in groups with clear buttons.',
      'File converter: numbered steps, the most used tools first, and names you know, such as Compress a file and Merge or split PDFs.',
      'Updates: this page is new in Settings, with every version and who makes the app.',
      'Security: turn on “Ask who it is when the app opens” in Settings to use your fingerprint, face, PIN or Windows Hello.',
      'Passwords: a new one shows how strong it is, and one from a known leak is refused. You are told when your account is used on a new device.',
      'Lists and reports saved as Excel or PDF say who made them and when.',
      'Windows: a small opening window while the app starts, and a compact layout in Settings › Appearance.',
      'Phones: typing in a conversation is quick again, and Android has a new opening screen.',
      'A page that can’t be read has a Try again button, and the company’s logo shows while something loads.',
    ]),
    Release('3.42.0', 'December 2026', [
      'Tables: see who else is in a table and which cell they are changing, with their name and colour on it.',
      'Tables: type a tag that isn’t there yet in a cell’s list and choose Create.',
      'Reports: hold a card to move it, on every tab. On Applications and Revenue you can also choose which cards show.',
      'Voice messages, photos and files in conversations open and play again.',
      'Notifications use your device’s own sound and play it in full. You can still pick one of ours in Settings.',
      'Android: a new version keeps downloading while you use other apps.',
      'Pages no longer jump when you change tabs, and task columns have lines between them.',
      'A client’s Timeline also shows the tasks linked to their record.',
      'A new typeface, Geist, on every page, receipt and report, and one look for everything that is loading.',
    ]),
    Release('3.41.1', 'December 2026', [
      'Fixed: the app no longer offers the update you already have.',
    ]),
    Release('3.41.0', 'December 2026', [
      'A new look for the whole app: one set of colours, text sizes, buttons and lists on every page, in light and dark.',
      'Phones: records, forms and larger windows open as full pages with one way back, lists run edge to edge, and buttons are easier to press.',
      'Tables on a phone: search, views, filters and sorting sit on one line, and Add record is always in the corner.',
      'Tablets held upright: Students, Applications and Reports have shorter toolbars, with the rest under ⋯.',
      'Tasks: link a record from your tables instead of typing a student’s name. Students already on a task stay until you take them off, and visa tasks still name their client.',
      'Fixed: on a phone, messages no longer cover the back arrow.',
    ]),
    Release('3.40.0', 'December 2026', [
      'Tasks: link records from your tables to a task. Their status, dates and other main fields show in the task, and what you change there changes the table.',
      'Tables: a record shows the tasks about it, and New task makes one with the record linked.',
      'Fixed on Android: Scan opens again, and text in photos is read again.',
      'Fixed: on computers and tablets, messages such as “Approved” and Undo were hidden behind the task window.',
    ]),
    Release('3.39.0', 'December 2026', [
      'File converter: Scan papers with an Android phone or tablet. It finds the edges, cleans up the page, puts both sides of an ID on one page, and saves, shares or sends the PDF to a client’s folder or a task. On a computer, it cleans up photos of papers.',
      'File converter: make one PDF out of pictures, Word files, sheets and PDFs, and turn Excel and CSV files into PDF.',
      'File converter: sign a PDF, fill in a form, add page numbers or a stamp, put a password on or take it off, and black out details for good.',
      'File converter: copy the text from a photo or scan, and turn a PDF into a Word file you can edit.',
    ]),
    Release('3.38.0', 'December 2026', [
      'Android 12 and newer: updates go in by themselves while you’re not using the app, or with one tap on “Update now”. After this one, the phone no longer asks each time.',
    ]),
    Release('3.37.1', 'December 2026', [
      'Conversations have a wallpaper of our own: caps, passports, planes and our logo behind the messages, in light and dark.',
    ]),
    Release('3.37.0', 'December 2026', [
      'Tasks now open in a window in the middle of the screen instead of a panel at the side, with more room for the details and the conversation. On a phone they still fill the screen.',
      'Long details above a conversation have Show less, which leaves the messages more room. Your choice is remembered on the device.',
      'Tasks: web addresses in the details open with a tap, long file names are easier to read, and many small things look tidier.',
    ]),
    Release('3.36.0', 'December 2026', [
      'Tasks: a new task panel. Its details are on the left and its conversation on the right; on a phone each has its tab, with the number of new messages.',
      'Conversations now work like a chat: photos, files and link previews in a message, answers that quote it, and edit, delete or forward from its menu.',
      'Voice messages: press the microphone, talk, and send.',
      'See who has read a message (gold ticks; its menu says who) and who is typing.',
    ]),
    Release('3.35.1', 'December 2026', [
      'Tables: in the list of all tables, a tap on a computer with a touch screen no longer hides a table by accident.',
      'Tables: hiding, showing or moving tables quickly one after the other always ends as you left it.',
    ]),
    Release('3.35.0', 'December 2026', [
      'Tables: the tabs along the top work as in Airtable. Round arrows go through them, the list of all tables says which are hidden, and Add table lets you start from scratch, from rows or from another table.',
      'Tables: what a table is for shows behind the ⓘ on its tab; Airtable’s own descriptions come over by themselves.',
      'Tables: the arrow on the open tab, or a right click on any, has its menu: copy a link, its fields, who has access and more. Share and sync, and Tools, have their own buttons.',
      'Admins: hide tables from the tabs, or drag them into another order, in the list of all tables. It counts for everyone; hidden tables still open from the list.',
    ]),
    Release('3.34.0', 'December 2026', [
      'A shorter menu. Pages that belong together are now tabs of one page, and nothing was removed: To-do is in Tasks, History is Past weeks in the Tracker, the Overview and AI summary are in Reports, and Staff is in Settings.',
      'The menu is in groups: Work, Clients, Numbers and Tools. On a phone, More has the same groups.',
      'Star a table (its ⋯ menu, or the list of all tables) and it opens straight from the menu, under Starred.',
      'Shorter names: Tasks and reports is now Tasks, Weekly tracker is Tracker, and Student tracker is Students. Search still finds them by their old names.',
    ]),
    Release('3.33.0', 'December 2026', [
      'The app now opens on Home: what needs you, your day and every page you have, in one place. Tick, approve or open things straight from it, and use Customise to choose its parts. The Overview is still there, as its own page.',
      'New page, File converter: Word files to PDF, photos and scans to one PDF, merge and split PDFs, get a file under a portal’s size limit, and passport photo sizes. It all happens on your device; no file is sent to a website.',
      'Notifications have a sound of their own, and you can choose which one. Tapping one opens what it is about, and problems with some not showing or not going away are fixed.',
      'You can make a table yourself with New table: blank, from pasted, Excel or CSV rows, or with the fields of another table. Make it in Airtable too, or only in the app.',
      'Search every table at once with Ctrl+Shift+F, go from match to match with Enter, and see only the records that are yours with My records.',
      'Comment on a record and name someone with @, follow a record to hear when it changes, and see a dot on records others changed since you last looked.',
      'Board view shows a table’s records as cards in columns; drag a card to change its choice.',
      'Print a table or one record, or save it as a PDF.',
      'Pick several number cells to see their total and average, rest the mouse on a cut-off cell to read all of it, copy a link to a record, and open a record in Airtable.',
      'On Android, take a photo with the camera straight into a record.',
      'Admins: Settings › People has Tables staff can use, to give many tables to staff at once.',
      'Lighter on memory: a PDF you look at only takes memory for the pages on the screen, and fewer pictures are kept.',
    ]),
    Release('3.32.0', 'December 2026', [
      'On Android, new versions now come inside the app. It downloads one by itself on Wi-Fi, then tap Install; Android asks you to confirm. This version needs installing by hand one last time. The app is about a quarter of its former download size and needs a 64-bit phone or tablet.',
      'Tables: Undo and Redo buttons under the sheet (Ctrl+Z, Ctrl+Y; on a phone, in the ⋯ menu). They cover new and deleted records too, and are kept when you open another table.',
      'Tick several records and choose Change a field to give them all the same value.',
      'On a phone or tablet, press and hold a cell or record for its menu: copy, paste, clear, duplicate and more. It is the right click on a computer.',
      'Call, WhatsApp, email or open a link straight from a record. Dates open a small calendar with Today and Clear, and you can type 22/12/26, today or tomorrow.',
      'Ctrl+F searches the table and marks what matches; it also says when a match is in a hidden field. The buttons name the field a table is filtered, grouped or sorted by, and Clear all removes the filters or the sorting.',
      'An open record can be duplicated or copied as text, and one you just added has Add another. A link field can add a record that isn’t in the other table yet.',
      'Double-click the edge of a heading to fit the field to what it holds, collapse or expand all groups together, and find a table by name in the list of all tables or with Ctrl+K.',
      'If you manage a table that is in Airtable too, + after the last field adds a new one, and it is added in Airtable as well.',
      'Click a cell with options or linked records and an arrow shows that a list opens from it.',
      'More keys in tables: Home, End, Page Up and Down, Ctrl+A, Ctrl+X, Ctrl+D to fill down, Shift+Space to tick and Shift+Enter to add. They are listed in the ⋯ menu, under Keyboard shortcuts.',
      'Letters typed on a picked cell no longer open a to-do or the search, and Ctrl+Z in a table no longer undoes something on another page.',
      'Big tables open and scroll more smoothly, picking a cell takes about half the work, and the app does less in the background.',
      'Changes made while offline always go out under the name of whoever made them, once, and wait when the server is busy.',
      'Tasks: quick changes one after another are all kept, an unsent reply or return note is still there when you open the task again, and files keep uploading after you close it.',
      'Many smaller fixes: receipts print with the paper and payer you chose, a new staff photo shows on every device, and saving a to-do or the Business settings keeps what someone else changed.',
    ]),
    Release('3.31.1', 'December 2026', [
      'Tables with few columns start at the left, with the scrollbar at the edge of the page and an Add record line of normal height.',
      'Cells show whole tags and then how many more there are. The headings stay when a search finds nothing, and a very wide first column leaves room for the others.',
      'A long paste goes on if you open another table, and Undo stops it and puts everything back. When Airtable is busy, your change waits on this device and is sent later.',
      'If records move while several cells are picked, only the first cell stays picked, so Delete and Paste don’t reach the wrong records.',
      'In a list where you can pick several options, a click beside it keeps what you picked; Escape doesn’t. Start typing on a choice, date or long text to change it.',
      'Several lines pasted into a long text ask whether they belong in one record or one each.',
      'A view you haven’t changed shows what others save in it, and you are asked before saving over a newer one.',
    ]),
    Release('3.31.0', 'December 2026', [
      'Tables open the way they do in Airtable: its views are here, with their filter, groups, sorting, row height, colors and calendars. They are in the menu with the table’s views, and All records shows everything.',
      'Color the records by one of a table’s choice fields, with Color beside Sort. Groups can also run from last to first.',
      'Records come in the order they have in Airtable.',
      'Tables can be changed here now. A change goes to Airtable straight away, and one made there shows here within minutes while the table is open. If someone changed the same cell in Airtable first, you choose which to keep. Deleting records, files, fields and options stay in Airtable for now.',
      'On a computer, tables work like Airtable’s: drag over cells to pick several, copy, paste, empty and undo them together, and drag the small square at their corner to fill down. A tick box takes one click.',
      'Tick records by their number to copy or delete them together, and right-click a record to duplicate, expand or delete it. An open record has arrows to go to the next one.',
      'Hide fields, Filter, Group and Sort open under their button and change the table as you use them. Drag a heading to move a field, and pick a sum, average or count under any field.',
      'The menu button beside a view’s name lists all the views down the side. In a calendar, weeks start on Sunday and records can be dragged to another day.',
      'On Windows, new versions now download by themselves. When one is ready, choose Restart: the app closes, updates and opens again. Settings › Help › About has Check for updates. This version needs installing by hand one last time.',
      'Tables say what went wrong in plain words, such as a record that was deleted meanwhile.',
    ]),
    Release('3.30.0', 'December 2026', [
      'Tables: linked records show by name. Open a record to go to the ones it is linked to, or to link and unlink them. The record at the other end changes too.',
      'Files on a record open inside the app. Where records can be changed, add files from this device or from the office Google Drive, or take them off; a record’s History can put them back.',
      'Any table with a date can be shown as a calendar, from the menu with its views. Search and filters still apply, and it can be saved as a view. Tap a day to see its records or add one.',
      'Once an admin connects Google Drive in Settings › Connections, the files still in Airtable are copied there, into one folder per table.',
    ]),
    Release('3.29.0', 'December 2026', [
      'Tables: admins choose who has each table, by person, role, department or everyone, and whether they can view, edit or manage it. It is in the table’s ⋯ menu, under Who has access.',
      'In tables the app is in charge of (practice copies for now), managers add, rename, order and delete fields from a heading or from Fields in the ⋯ menu. A deleted field can be put back with what was in it.',
      'Change a field’s options and their colours, put them in order, or add a missing one while picking. Records keep an option that is taken away.',
      'A field can be kept to managers only, also in tables still copied from Airtable. Nobody else is sent it.',
    ]),
    Release('3.28.0', 'December 2026', [
      'Tables can be changed: click a cell and type, pick from its choices or a calendar, move with the arrows and Tab, and copy, paste and undo with the keyboard. On a phone or tablet, open a record and change it there.',
      'Add records from the end of a table or of a group, and delete them from the record. Recently deleted puts them back, and a record’s history can put back what a cell was.',
      'If someone else changed the same cell first, you see both and choose. Changes made offline in a table you have open are sent when the connection is back.',
      'For now this works in practice copies: an admin makes one from a table’s ⋯ menu to try everything safely. The real tables are still changed in Airtable.',
    ]),
    Release('3.27.0', 'December 2026', [
      'Tables now looks like Airtable: the tables as tabs along the top, then Hide fields, Filter, Group, Sort and row height, with the same tag colours and dates in words.',
      'Press a column’s heading to sort, filter, group or hide by it. With a mouse, drag the heading’s right edge to make the column wider or narrower.',
      'Empty cells come first when sorting, as in Airtable, so the order is the same in both.',
    ]),
    Release('3.26.0', 'December 2026', [
      'Tables: a new page that shows Airtable tables inside the app, for admins and whoever is given a table. Applications comes first. It is view only for now: keep making changes in Airtable, and they are copied over every night.',
      'Search, filter, sort and group a table, choose its columns, and save it as a view for yourself or for everyone. Open a record for all its details and history.',
      'Copy the records you see, or download them as Excel (for those who may export).',
      'Admins can see how the nightly copy from Airtable is doing, and ask for it again at any time.',
    ]),
    Release('3.25.0', 'December 2026', [
      'Task templates: start a task from a saved template. Keep your own, or share them with the team.',
      'Tasks has a Month view: a calendar of the month, and tap a day to see its tasks.',
      'Comments on tasks can get replies and emoji reactions.',
      'Drafts: a task or to-do you were writing is kept on this device until you save it or throw it away.',
      'Recent changes (account menu, or Ctrl+Z): see the payments, to-dos and client status or step dates you changed, and undo any of them. Nothing is undone if someone changed it again since.',
      'Favourites: star clients, applications, pages and reports. They show at the top of the menu, in search and on a Starred card on the Overview.',
      'Student tracker and Applications: choose which columns show, and copy the rows you see as a table to paste into Excel or Sheets.',
      'Student tracker: select several clients and change their status, a step date or contact person in one go, with progress as each is saved.',
    ]),
    Release('3.24.0', 'December 2026', [
      'Leave: ask for annual, sick or other leave and see who’s away on a calendar. Your department head approves it (an admin when there isn’t one), and you see the days you have left each year.',
      'Approved leave shows in the Weekly tracker as On leave, on the Overview (Who’s away) and on profiles. Nobody on leave gets due-time alerts or the morning summary.',
      'Profiles: everyone has a photo, job title, work phone and email, and you can see their open and latest tasks (only those you may see). Edit yours in Settings › Your account.',
      'New people get a short welcome checklist after choosing their password: photo and phone, notifications, a tour and who’s who. Admins see how far each person got in Settings › Users.',
      'Roles can take single actions away: making receipts, exporting revenue, giving or approving tasks, deleting tasks, changing students, client documents, Drive folders, approving leave and more. Admins keep every action.',
      'Admins can preview the app as any role (Settings › Users › Roles) to check what its people see.',
      'The activity log can be searched and narrowed by area, person, kind of change and days, and shows every field before and after. Roles, receipts, client documents, profiles and leave are noted in it too.',
    ]),
    Release('3.23.0', 'December 2026', [
      'Files already in the office Google Drive can be linked to a task (From Drive): nothing is uploaded, and whoever can see the task opens the file. Search the whole Drive, paste a Drive link, or go through its folders; files inside client folders stay with the people who may see that client.',
      'Every Drive file on a task has Open in Google Drive beside opening it here.',
      'Student tracker: each client has a Timeline (notes, steps, tasks, payments, Drive files and application changes, by month) beside their details.',
      'Document expiry: keep each client’s passport, visa, offer letter or COE expiry date. Reminders come 30, 14 and 7 days before and on the day, and an Expiring soon tile lists them (switch them off in Settings › Notifications).',
      'Drag files onto a client’s Drive folder (Windows) to upload them there, each with its progress.',
      'Visa checklists: one board (from Team) with every open visa task, steps done, what’s missing, Drive check problems and due dates, with search, filters and sorting.',
      'Receipts: a branded PDF receipt for any payment (⋯ › Receipt) to print, share or save. Each payment keeps its receipt number; set the business details in Settings › Business › Receipts.',
      'The Morning summary notification works again.',
    ]),
    Release('3.22.0', 'December 2026', [
      'A full check of the whole app: dozens of fixes across every page.',
      'Sync: a change typed while others were going up is no longer overwritten, and the regular full refresh happens again.',
      'Security: wrong passwords from elsewhere can’t lock you out of your account; risky files with hidden endings are refused; Drive folders and visa checks stay with the clients you may see.',
      'Payment photos: reference words aren’t taken as transaction codes (so payments no longer look already added), reversals count as money out, and one bad amount no longer stops the rest.',
      'Reports and Overview: fairer month comparisons, refunds left out of payment counts, averages without numbers typed ahead, and money changes shown as money.',
      'Tasks: closing with an unsaved edit asks first, file problems stay on screen, Kenya’s date is used throughout, and Approve all and Send say how many.',
      'To-dos and tracker: typing never triggers page shortcuts, cells show the right week after switching, and undo puts back only what changed.',
      'Settings: departments keep switched-off members, roles keep “See all transactions”, and restoring a backup shows any problem.',
      'Student notes, CSV uploads (unreadable dates, accented names) and Drive uploads are more careful.',
    ]),
    Release('3.21.0', 'December 2026', [
      'Lighter in the background: after two minutes in the tray (or minimised) the app lets go of the pages you aren’t on, pictures and drawing memory. Notifications keep coming.',
      'While you work, the last six pages stay open, and pages you can’t see no longer reload for every change.',
      'Syncing downloads only what changed: a colleague’s edit to the tracker or revenue now brings a few kilobytes instead of the whole workspace, so the app no longer stalls when others save.',
      'Payment photos and file previews use far less memory (thumbnails are no longer read at full camera size), and a preview frees its pictures when closed.',
    ]),
    Release('3.20.0', 'December 2026', [
      'Phones have a new look: each page opens with its name in large type, which tucks into the top bar as you scroll; search, the bell and your account (initials, top right) are always there.',
      'Your account is a sheet from the bottom: your record, Settings, password, sessions, text size, light or dark, and sign out.',
      'On a phone, records and forms (a client, a student, a task, Assign a task and more) open as a full page with a back arrow, instead of a box in the middle.',
      'Tasks on a phone: New task is the round gold button in the corner (Assign a task on Team), and Select several and Wrap up my day are under ⋯.',
      'Student tracker on a phone: filters and the page’s tools (Workload, Check data, Select, Download Excel) sit beside search.',
      'Counts on Student tracker, Applications, Reports and Revenue are one tidy card on a phone, and the bottom bar marks the open page with a soft pill.',
    ]),
    Release('3.19.0', 'December 2026', [
      'Security: Google Drive folders open only for the clients you look after (managers see all), and program files (like .exe or macro documents) can’t be attached or opened from the app.',
      'Security: too many wrong passwords from one network pauses sign-in there for 15 minutes.',
      'Security: signing in without internet allows 5 wrong passwords, then a 15-minute wait; after 10 the device needs internet to sign you in.',
      'Security: a device that hasn’t been online for 14 days asks you to sign in with internet, even with Remember me.',
      'Airtable Sync now has the time it needs to finish.',
    ]),
    Release('3.18.0', 'December 2026', [
      'Assign a task has a Visa tab: choose the client from Student tracker and the country, and their Google Drive folder is found (or paste its link).',
      'Each country has a saved list of documents to check, filled in when the country is chosen; change it for one client, or save it for everyone.',
      'Documents are found by words in the file’s name: the client’s Drive folder is checked every hour (8am–7pm, Monday to Saturday) and found ones are ticked; open a visa task to see the folder, Copy link or Check now.',
      'Connecting Google Drive from another browser: Copy the link and paste it there.',
    ]),
    Release('3.17.1', 'December 2026', [
      'Notices have the app’s design: a coloured icon for the kind of notice, the title with its detail under it, and View as a soft button.',
    ]),
    Release('3.17.0', 'December 2026', [
      'Google Drive: an admin connects the office account and picks the clients folder (Settings › Connections › Google Drive).',
      'Each client’s page shows their Drive folder: open files, go into folders and upload. A folder named like them is found, or one is made in a destination.',
      'Search Google Drive from Student tracker; a task’s new files go to its client’s Drive folder.',
      'My week at the weekend: overdue work and work due that weekend show on Monday instead of disappearing.',
    ]),
    Release('3.16.0', 'December 2026', [
      'Notices are a card that slides in at the top left, with ✕ to close it, in place of the bar at the bottom.',
      'New and assigned tasks take payments: tap Payments in the new task form.',
      'Checklist steps take students and payments: the link button beside a step.',
      'Assign a task no longer asks for helpers; add them later in the task’s side panel. The notifications panel is tighter at the top.',
    ]),
    Release('3.15.0', 'December 2026', [
      'Tablets have the icon rail down the side instead of the phone bars; the full menu opens over the page and closes when you pick one. Pages are laid out for the tablet’s width.',
      'Settings › Users: “See all transactions” lets chosen staff open Revenue’s All transactions (read only).',
      'Link payments to tasks: “Link to a task” on a payment, or the Payments field in a task. Linked tasks show under each payment.',
      'Tasks and reports: My week and Team share the same header, buttons and filters.',
    ]),
    Release('3.14.3', 'December 2026', [
      'Fixed an error at every start, behind the sign-in page; the cursor still waits in Username, or in Password when your username is filled in.',
    ]),
    Release('3.14.2', 'December 2026', [
      'A returned task shows who returned it and their note at the top, in the same style as the other banners.',
      'The note sent with a returned task shows as a message in the conversation.',
      'Type @ in a Return note to tell someone; they’re notified if they can see the task.',
      'Team opens on Tasks, and My week on Board.',
    ]),
    Release('3.14.1', 'December 2026', [
      'On a tablet held upright, Tasks and reports fits: the buttons move above the tabs when there isn’t room beside them, and every tab shows in full.',
      'Board cards in narrow columns keep their titles readable, with Approve and Return one above the other.',
      'The week view puts the days on rows so Thursday and Friday aren’t cut off, and the team’s week scrolls sideways with every time in full.',
      'The Student tracker counts sit on two even rows when they don’t fit on one.',
      'A new task with helpers saves again.',
    ]),
    Release('3.14.0', 'December 2026', [
      'Daily reports is now called Tasks and reports.',
      'A task can have several reviewers; any of them can approve it or return it. Their names open under the box, so the ones chosen stay in view.',
      'After sending a task you have two hours to take it back (a countdown shows how long is left). After that, Ask to take it back tells the reviewers.',
      'The task title has a pencil to edit it, and Confirm changes only works when something changed.',
      'Tag people with @ in checklist steps; they’re told unless they’re already on the task.',
      'Staff who see only their own work now see just the tasks they gave someone or review on the Team tab.',
      'A day counts as missed only when a task was due and wasn’t sent.',
      'Pasting a task link into a search box opens the task.',
      'New task: ✕ closes Students and Helpers, arrows move the week, and Assign searches right in the Choose a person box.',
      'A tidier notifications panel, Any urgency works again, and the ⋯ button no longer stays highlighted.',
      'A task’s conversation and files show at once; the sidebar opens and closes without the page jumping; Applications’ Quick view opens and switches much faster.',
      'To-dos sent as tasks tick and untick with their task.',
    ]),
    Release('3.13.0', 'December 2026', [
      'A more detailed diagnostic log: it notes which buttons were pressed and which dialogs, menus and pages opened (by name only, never what’s on screen or typed), slow or failed requests, and stretches where the app stuttered.',
      'Routine background checks are summed up every few minutes instead of filling the log.',
      'Errors you’re shown are noted too, and unexpected ones are reported automatically so they can be fixed.',
      'Settings › Problems shows whether something was a crash or an error message, plus what led to it: the page, window, system and the last steps taken.',
      'Settings › Diagnostics has new filters (problems & warnings, taps & screens), a search box and a summary line.',
    ]),
    Release('3.12.1', 'December 2026', [
      'Task panel: Confirm changes saves what you’ve typed and closes the panel. Delete moved up beside the copy-link button and asks first.',
      'The conversation on a task now shows changes as they’re made (and other people’s within seconds), without waiting for someone to comment.',
      'In the task panel, Students sits under Due and Repeats moved down where Students was.',
      'Edit user: the first field’s label is no longer cut off, and the page note says “level” to match the role editor.',
      'Crash reports say more about what went wrong (types and where, never what was typed), so problems can be fixed faster.',
    ]),
    Release('3.12.0', 'December 2026', [
      'Daily reports: tasks can say which countries they’re about (Australia, Germany, New Zealand, the UK, Canada or Ireland). Pick them from the Countries menu beside Helpers when adding a task, or in the task’s panel.',
      'Each task’s flags show on its card on the board; point at them for the names.',
    ]),
    Release('3.11.0', 'December 2026', [
      'Roles: give someone a named role in one go. A role sets their access level, report access, pages and Overview cards. Three to start: Operations manager, Department head and Data entry.',
      'Make your own roles, change them or delete them from Settings › Users › Roles. Changing a role changes everyone who has it; deleting one leaves its people’s settings as they are.',
      'The Users list shows each person’s role by name.',
    ]),
    Release('3.10.1', 'December 2026', [
      'Smoother: changing pages no longer fades the whole page in, and the weekly tracker’s faded future days draw much faster, so opening and scrolling the tracker stutters about half as much.',
      'The helpers and students lists open right against their field instead of floating over the task’s Status. The Assign menu matches the other name lists.',
    ]),
    Release('3.10.0', 'December 2026', [
      'My day on your Android home screen: your overdue tasks and today’s, then the next ones. Tap one to open it, or add a task or to-do straight from there.',
      'Changes made without internet wait on your device: comments, checklist ticks, snoozes, pins and student updates are sent once you’re back online. Anything the server refuses is shown so you can retry or discard it.',
      'Daily reports dialogs match the page’s look, and Wrap up shows each count’s full name.',
      'An approved task says who approved it (or management), and its locked details say why. Helpers can’t be changed once a task is sent.',
      'On a phone: a file’s name reads across its preview, the task’s label isn’t cut short, and Select puts its actions in a tidy row.',
      'Narrow week columns keep words whole, and Team has room for Remind on today’s column.',
    ]),
    Release('3.9.0', 'December 2026', [
      'Every task is reviewed: by its reviewer, or by management (any director or admin) when nobody is set. You can’t make yourself the reviewer.',
      'Assign a task, for everyone: beside New task on My week, and the main button on Team. The For me button is gone.',
      'Helpers: ask others to help on a task. They see it on their week, tick its steps, join the conversation, and can stop helping.',
      'Several students per task, with suggestions from Student tracker and Applications as you type, in New task and in the task panel.',
      'The task panel: its link and close buttons sit at the right edge, and giving a task to someone else is its own confirmed step.',
      'Changing a due date, snoozing and adding helpers show in the task’s conversation.',
      'Spelling: misspelled words get a red underline in task, comment, note and to-do fields; right-click one for corrections.',
      'Clearer @mentions in light and dark mode; the list of names opens upwards near the bottom of the screen.',
      'Cards show their description; a card no longer stays grey after its ⋯ menu closes. My week opens on the board.',
      'Insights shows what it had straight away and refreshes quietly; All departments can be chosen again.',
      'sahub:// links to tasks, students, applications and pages; Copy link on each. Recently viewed in search.',
      'Tablets: records open beside the list in landscape, with bigger buttons. Hold a bottom-bar button for that page’s quick actions.',
    ]),
    Release('3.8.0', 'December 2026', [
      'A fuller notification centre: All, Unread, Mentions, Tasks and Students, grouped into Today, Yesterday and Earlier. Mark one read with its dot, or all at once.',
      'Settings › Notifications: for each kind, whether it goes under the bell and whether it pops up on your phone or computer.',
      'Quiet hours: pick a time each day (and weekends if you like) when nothing pops up; it waits under the bell.',
      'Morning summary: on working days at the time you choose, one line with what’s due, overdue, waiting for your review and unread.',
    ]),
    Release('3.7.1', 'December 2026', [
      'Daily reports now look like the new designs: a dark main button, yellow New task (press N), coloured tags and a small icon on every task for where it stands.',
      'My week: big day numbers, today outlined with its report time, Not scheduled in a dashed column and an empty weekend folded to a slim strip at the end.',
      'The task panel shows your part in a coloured pill, the details in their own box, the conversation as chat bubbles and the comment box always at the bottom. Locked fields show a lock and who sets them.',
      'New task: the due day in its own box, bigger chips, and Add to <day> in yellow.',
      'Team › People: avatars, today’s column highlighted, and a bell beside anyone who hasn’t reported to remind just them.',
      'Insights: each figure explained under it, days shaded green by how many reported, and departments in green, grey or orange by how many sent on time.',
    ]),
    Release('3.7.0', 'December 2026', [
      'Daily reports, redesigned: My week, Team and Insights.',
      'My week shows your week by day: what isn’t scheduled, then Monday to Friday with today outlined. Drag a card to another day to change when it’s due. Switch to Board for the columns by status; the choice is kept on this device.',
      'Today’s report sits under the week: when it’s due, who it goes to, what’s done, in progress and blocked, and Review and send.',
      'New task: pick the day from tiles that say how busy each day is, set the status, urgency, who it’s for and the student from chips, and keep the window open with Create another.',
      'The task opens as a panel that saves as you type. Each person sees what they may do: whoever gave the task sets its title, due date and urgency; whoever does it sets the status and ticks the steps, and can ask for more time; the reviewer approves or returns it.',
      'Each task has a reviewer: whoever gave it, else the head of the department. With nobody to review it, marking it done finishes it.',
      'Sent for review, a task is locked; you can take it back until the reviewer opens it. Approved is final, and only the reviewer can reopen it.',
      'Team › People: who has reported today (remind those who haven’t in one tap), how yesterday went, and each person’s week. Team › Tasks is the team board.',
      'Insights: the month or week at a glance, with reports sent, on time, approved, returned and missed days, a calendar of who reported each day (click a day for the names) and on time by department. The figures and exports are below it.',
      'On a phone, My week is a strip of days with the chosen day’s tasks, what’s overdue and what isn’t scheduled.',
    ]),
    Release('3.6.0', 'December 2026', [
      'Overview: choose which cards show and put them in your order (Customise). The headline numbers at the top can be hidden too.',
      'A new My day card: your tasks due today with their times, what’s overdue, and your to-dos.',
      'A new Team activity card: what changed across the team today (tasks, client numbers, applications, students and, for managers, payments). Filter by kind, look back up to a week, and tap a line to open it.',
      'Reports › Compare: put any two periods side by side (this month and last, this year and last, or your own dates), with the change for each figure and per person. Download it to Excel.',
      'Revenue › Insights: a forecast from the open applications. Each one’s chance of a COE and the usual wait come from your last two years, and the money per COE from the last twelve months (or set your own).',
      'Download the applications table to Excel with the sort and filters you have on; the filters are written at the top of the sheet.',
      'On phones and tablets, tap a bar or a cell on a chart to see its exact numbers; tap again to open it.',
      'Ask AI answers questions about people too (“Who saw the most new clients this month?”), with suggestions to start from. The figures go to the AI with codes in place of people’s names.',
    ]),
    Release('3.5.0', 'December 2026', [
      'Student tracker: change a student from the app and it’s saved in Airtable. Add a dated note (today’s date and your name go in front, at the top of their notes), change the status, or set and clear a step’s date. Managers also change the contact person. (The app’s Airtable token needs write access.)',
      'A student’s steps show as a timeline: each date in order, how long after the one before, and the next step marked.',
      'Follow-ups go by the newest date anywhere in a student’s notes, not only the first line. Each morning, contact people get one notification about their students with no dated note in 30 days (Settings → Notifications to switch it off).',
      'Save the filters you use as a view, and get them back with one tap.',
      'Managers: choose several students (Select) to give them a new contact person at once, or download just those.',
      'Quick view: steps by month or by quarter, split by step or by contact person; tap a bar for its numbers.',
      'Check data also finds steps out of order, granted visas with no lodge date, and notes whose newest line has no date.',
      'Applications: link an application to the right student when the names differ, or mark a same-name student as not theirs. A new Conversion card shows how many applications got an offer, a COE and a visa, overall and per person.',
    ]),
    Release('3.4.0', 'December 2026', [
      'Tasks: add a checklist to any task, from the start or later. Tick items off, drag them into order, and paste several lines to add several at once. Cards show how many are done.',
      'Waiting on someone: a new status beside Blocked, with who or what you’re waiting for. Waiting work gets no due reminders.',
      'Snooze a task until tomorrow, next Monday, in a week or a day you pick. It leaves the board until then; Snoozed at the bottom lists what’s resting, with Wake to bring it back.',
      'Drag cards up and down within a column to put them in your own order.',
      'Choose several cards at once (Select above the board) to send, change status, pin, snooze or delete them together. On the Team board, approve, reassign, pin or delete several at once.',
      'Type @ in a task’s details or a comment for a list of people to tell; @names are highlighted everywhere in the app.',
      'Preview pictures, PDFs and text files attached to a task without leaving the app, and drop files onto a task to attach them (Windows).',
      'Reporting: a week summary for managers, per person: tasks given, sent, sent on time, approved, returned and late, with the late ones listed.',
      'Ctrl K also runs commands: new task, assign a task, my board, team board, week summary, add a to-do, switch theme. Type > to see only commands.',
    ]),
    Release('3.3.2', 'December 2026', [
      'Student tracker: on tablets the list lines up again, each student a full-width row.',
      'Reports: in Clients by staff, a share of 10% or more stays on one line.',
      'Choose your bottom bar is clearer: a preview of the bar, the pages in it with move and remove buttons, and the rest under More with Add.',
    ]),
    Release('3.3.1', 'December 2026', [
      'Student tracker: Quick view opens straight away instead of freezing for a few seconds first.',
    ]),
    Release('3.3.0', 'December 2026', [
      'Daily reports: work sent for review is locked for everyone, including whoever gave it, heads and admins. They can approve, return or comment; its owner takes it back to change it.',
      'Due times: give a task a time as well as a date (5 pm if you don’t). If it isn’t sent for review by then, its owner and whoever gave it get one notification, on phones too. This replaces the “due today” and 4 pm reminders.',
      'Attach files to a task (up to 10 MB each). Open one and it opens in your computer’s usual app; on a phone or in a browser you save a copy.',
      'Boards: a task given to you shows under New until you open it. Pin tasks to the top, and delete from a card’s ⋯ menu where you’re allowed. Cards in review no longer have an empty top row.',
      'The “What are you working on?” box is gone: use New task (or press N) and Wrap up my day above the board.',
      'Task timeline: comments, sends, approvals and returns stand out, with what was written in full. Add a comment with the + button.',
      'Student tracker: Quick view is its own tab. A new Updates card lists dated notes and steps from the last 30 days, newest first; View all opens the full list with search.',
      'Applications: archived applications no longer get offer letter reminders. Long lists in Today and Offer letter reminders open in a window instead of stretching the card.',
      'The sidebar opens and closes smoothly, without pausing first on long pages.',
    ]),
    Release('3.2.0', 'December 2026', [
      'Daily reports: the boards have three columns, To do, In review and Approved. Started, blocked and returned work stays under To do (started work says Started; blocked and returned are in red and come first). The columns reach to the bottom of the page, and the panel beside My board is narrower.',
      'Reporting has its own tab: who has reported, the figures, department totals and the exports, with the department and person pickers. Tapping a name or department shows their work on the Team board.',
      'Once you send work for review you can’t change or delete it until you take it back, admins too, and the task says so. A task someone gave you keeps the title, due date, urgency and repeat they set, admin or not.',
      'Type @ in a task’s details to tell someone, as in comments: they’re notified once.',
      'Assign a task: choose people from a list (with a search box when there are many) instead of seeing everyone’s name at once.',
      'Student tracker: a Quick view with charts: where students are by stage and status, steps by month, notes by week, who needs a follow-up and who looks after how many. Tap a status or a name for the list.',
      'Applications and Student tracker are read from Airtable every 5 minutes, 8 am to 7 pm, Monday to Saturday (was every 30 minutes, and three times a day for Student tracker), now that the workspace is on Airtable’s Team plan of 100,000 calls a month.',
    ]),
    Release('3.1.0', 'December 2026', [
      'Daily reports: both boards now have the same four columns, To do, Doing, In review and Approved. The column is the status: drag a card between To do and Doing, or use its menu. Blocked work stays in Doing, in red with the reason, and the Team board has a Blocked filter.',
      'Cards are simpler: a clear tick to mark work done and send it for review, urgency only when it’s High or Urgent, and no task numbers.',
      'A task someone gave you keeps the title, due date and urgency they set; ask in a comment to change them. Heads and managers can change and move their team’s work (for example while someone is away), and the person is told.',
      'Heads and managers can remind people who haven’t reported today, one at a time or all at once. The reminder arrives as a notification, on phones too, once a day at most.',
      'People off today in the Tracker show as Off today, aren’t counted as missing, and get no 4 pm reminder.',
      'Work waiting for review can’t be deleted (take it back first). Notifications are under the bell, which shows how many are new.',
    ]),
    Release('3.0.4', 'December 2026', [
      'Android: notifications now arrive within seconds of a task being given to you or returned, or an @mention, even with the app closed.',
    ]),
    Release('3.0.3', 'December 2026', [
      'Windows: closing the window leaves S&A Hub running in the tray, by the clock, so notifications keep coming. It can also start with Windows. Both are in Settings › Notifications; right-click the tray icon to quit.',
      'Windows: notifications arrive on time while the window is minimised or in the tray, and clicking one brings the window up.',
      'Android: notifications on the phone, also with the app closed: new tasks given to you or returned and @mentions (checked about every 15 minutes while you stay signed in), and to-dos at their time.',
    ]),
    Release('3.0.2', 'December 2026', [
      'Signing in is quicker: the form shows at once, and the screen no longer freezes for a moment after the password is accepted.',
      'Opening and closing the sidebar is smoother.',
      'Daily reports: a task has two reference boxes, Application and Student tracker, each suggesting names from its page.',
      'The Team board stays as it was when you come back from My board (and updates quietly), and is easier to read: whose task it is at the top of each card, and fewer labels.',
      'Who has reported and the department totals sit side by side, and several pages lost lines of explanation they didn’t need.',
    ]),
    Release('3.0.1', 'December 2026', [
      'Every list to choose from (the Student tracker and Applications filters and all the others) opens the same menu as the rest of the app.',
      'Staff › Rename and the backup password box no longer show an error when closed.',
      'Offline, the AI summary and the Overview, Daily reports and Airtable cards say straight away that they couldn’t load, instead of loading for half a minute.',
      'Every button on every page was checked, on phone and desktop, with and without data.',
    ]),
    Release('3.0.0', 'December 2026', [
      'S&A Hub 3.0: a short tour of what changed opens once after the update.',
      'A new version is announced in one line above the page, with its download.',
      'Offline? One line says your changes are kept and will sync when you are back. The same line warns when sync, Airtable or the automatic backup needs attention.',
      'Windows: notifications in the corner of the screen for tasks given to you or returned, @mentions, to-dos whose time has come and overdue offer letters, even while S&A Hub is minimised (switch off in Settings › Your account › Notifications).',
      'Search (Ctrl K) also finds students in Student tracker and Daily reports tasks.',
      'Settings › Help › How-tos: a few lines on how each page works.',
      'Pages show the shape of what is loading instead of a spinner.',
      'Clearer keyboard focus on buttons.',
      'The Android download is smaller again.',
    ]),
    Release('2.9.7', 'December 2026', [
      'Phones: the first time you sign in, choose the four pages of your bottom bar (suggested for your role). Change them later in Settings › Navigation.',
      'Phones: pull down on any page for the latest, even when it is empty.',
      'Daily reports on a phone: swipe a card right to approve it (or mark your own done), left to return it with a comment.',
      'Faster: the app downloads the shared data only when something has changed online, instead of every row each time.',
      'While the window is minimised the app no longer keeps reconnecting; changes you made are still sent.',
      'The Android download is smaller: it no longer includes code for emulators.',
      'Old read notifications and expired sign-ins are cleared automatically; the device log notes how long start-up took.',
      'News reads well at the largest text size.',
    ]),
    Release('2.9.6', 'December 2026', [
      'Reports has a Students tab: students by stage, how the stages change from day to day (counted from now on, as Airtable keeps only today’s status), and students per contact person.',
      'Reports: choose your own dates with Custom, as well as Day, Week, Month and Year.',
      'Charts show their numbers when you hover (or press and hold on a phone), everywhere in the app.',
      'News: Featured stands out from the status tags, the tabs fit on a phone, and an article can be added to your to-do or a Daily reports task with its link.',
      'AI summary: Daily reports and Student tracker are in the report for admins and managers.',
      'AI summary: admins and managers can ask questions about the numbers (“Which stage has the most students?”). The answer comes from totals only, never names.',
      'Settings › Your account › Notifications: choose which Daily reports notifications you get, and switch to-do reminders off on a device.',
      'Settings › Users: see where an account is signed in and its recent sign-ins (wrong passwords too), and sign it out everywhere (admin).',
      'Settings › Airtable shows Applications and Student tracker together: when each last read Airtable, any problem, and the calls they share this month.',
    ]),
    Release('2.9.5', 'December 2026', [
      'Applications and Student tracker know it’s the same person: an application shows the student in Student tracker, and a student’s page shows their applications. Tap either to open it.',
      'Applications › Quick view: a new card shows how many days each institution takes to send the offer letter, and the COE after it.',
      'Applications: Quick view, the list and the table now look alike. An overdue offer reads “Offer: N days” everywhere (amber after a week, red after three), and the table has the same filters as the list.',
      'Applications: save filters under a name and use them again in one tap, in the list or the table. “My overdue offers” is there for you when applications are assigned to you.',
      'Student tracker: students with no note in 30 days are marked, with a count on My students. Tap it to list them.',
      'Student tracker: Open in Airtable on a student, to change their record there.',
      'Student tracker: download the list as you see it to Excel, or switch to a table with every column.',
      'Student tracker: Workload shows how many students each contact person looks after, by stage (for those who see all students).',
      'Student tracker: Check data lists likely typos and repeats to fix in Airtable, like two spellings of one name, extra spaces, or a student listed twice (admin).',
    ]),
    Release('2.9.4', 'December 2026', [
      'Revenue on a computer: the day is one card, with the total, what the payments were for and the week together.',
      'Download a month or any period as Excel or PDF, from All transactions and from Insights.',
      'All transactions opens faster in a busy month: rows load as you scroll.',
      'All transactions tells you when the same M-Pesa code was entered twice, and shows those payments side by side.',
      'A staff member’s profile in Weekly tracker now shows their open tasks and their students, and on your own profile, your to-dos.',
      'Settings › Users suggests linking accounts to Weekly tracker names with the same first name. Nothing is linked until the admin ticks and saves.',
      'A student’s page shows the payments with their name, and, set apart, payments from someone with the same surname (perhaps a parent).',
      'PDF downloads are more reliable.',
    ]),
    Release('2.9.3', 'December 2026', [
      'To-do on a computer: click a to-do and its details open beside the list, so you can change one after another without a window opening each time. What you changed is saved when you open the next one.',
      'To-dos with a time now remind you when that time comes, while S&A Hub is open (if the window is minimised, you see it when you come back). Open takes you straight to it.',
      'Add to my to-do from a student in Student tracker now links the to-do to that student: tap the student’s name on the to-do to open them, and the student shows your to-dos about them.',
      'Weekly tracker: hover over a number to see who entered it and when (for numbers entered from now on).',
      'Weekly tracker: today’s column is marked along the top, and anyone with nothing entered yet today is shown in yellow, with a count beside Today.',
    ]),
    Release('2.9.2', 'December 2026', [
      'Daily reports: a task can repeat every week or every month. When it’s done, the next one appears by itself, due a week or a month later.',
      'Type @ in a comment to mention someone. They get a notification, as long as they can see the task.',
      'Team board › This week: each person’s row has a PDF button for their week’s report in one tap.',
      'Wrap up now sits inside the add box on a computer, and Add task no longer looks greyed out when the line is empty (tapping it takes you to the line).',
      'Daily reports stops checking for changes while the window is minimised, and catches up when you come back.',
      'Exporting reports as a PDF is more reliable.',
    ]),
    Release('2.9.1', 'December 2026', [
      'Overview: choose which cards show with the new Cards button (next to Share summary). Hidden cards come back with Show all, or Settings › Reset card order.',
      'New Students card: how many of your students (or everyone’s, if you see every student) are in progress, on hold, granted or stopped, and who has had no note in 30 days.',
      'New My day and Department cards, which the admin gives to people in Settings › Users: your tasks due, students to follow up and to-dos for today; or your department’s reports, open and overdue tasks and students.',
      'Money in always shows the whole week, Monday to Sunday.',
      'Fixed: limiting someone’s pages in Settings › Users always took away Student tracker.',
    ]),
    Release('2.9.0', 'December 2026', [
      'History groups each week under the month most of its days are in, and each week’s day strip shows new and existing clients stacked, with the day under each bar.',
      'Staff, History and Revenue rows keep their actions in one ⋯ menu instead of a row of icons with a red bin. Tapping a row still opens it.',
      'A thin line appears under a page’s title once you scroll, so the title no longer looks cut off. The AI summary’s title and section headings now look like the rest of the app.',
      'Empty cards say so the same way everywhere, with a short hint and a link where there’s something to do.',
      'The “Last update” name on Overview is the same on every device. Problems the app recovered from are now noted in the device log, and reported problems and old background records are cleared automatically after 30 days.',
    ]),
    Release('2.8.0', 'December 2026', [
      'Student tracker is redone to work like Applications: My students and All students tabs, four counts (In progress, On hold, Visa granted, Stopped) that list those students when tapped, and the filters and sort together in one box.',
      'Students are grouped by status, with their status, department and contact person in the same colours as Airtable, the latest step they reached and the newest notes entry. Open one for their progress, checklist and whole notes, or add a follow-up to your to-do.',
      'Faster: the page opens straight away when you come back to it and only checks whether anything changed, finished students load only when you ask for them, and the online read is about five times quicker.',
      'Phones: the filters fold under Filters and sort so the students come first, and the More menu shows every page at once, with the open one highlighted and the same badges as the sidebar.',
    ]),
    Release('2.7.0', 'December 2026', [
      'New: Student tracker. The students from Airtable’s STUDENT TRACKER, easier to see: search, filter by department, contact person and status, and open a student for their progress dates, checklist and notes.',
      'My students: everyone sees the students they’re the contact person for, with all their details. Others’ students show their name, status, department and contact person.',
      'Admins and managers choose which columns everyone sees, who sees every student in full, and which account each Airtable contact name belongs to (Who sees what).',
      'Read from Airtable at 9 am, 1 pm and 5 pm on weekdays and in full every Monday night, stopping at 650 of the month’s 1000 Airtable calls so Applications always has room.',
    ]),
    Release('2.6.0', 'December 2026', [
      'Settings is regrouped: Your account and Appearance; People, Business, Connections and Data for admins; and Help. On a computer the list stays beside you as you scroll; on a phone it opens as a menu with a way back.',
      'Search settings: type a word like password, backup or target to jump straight to it.',
      'People: tap someone to edit them, filter to who hasn’t signed in yet or who is switched off, and give everyone who hasn’t signed in their first password in one go, all shown together to pass on.',
      'Business: the daily target, currency and payment purposes save together with one button, and purposes are added and removed one at a time.',
      'Smaller fixes: a head must have a department, AI summary access is a compact list with readable roles, and Excel import and export sit together in Data.',
    ]),
    Release('2.5.0', 'December 2026', [
      'Departments are yours to set up: add your own in Settings, Team, then choose who is in each one and who heads it, from the department itself.',
      'Each department lists its people; anyone not in one is listed apart, one tap to place them.',
      'Put departments in order, switch them off, or delete ones nothing was ever recorded under.',
    ]),
    Release('2.4.1', 'December 2026', [
      'Brings the Daily reports boards from 2.4.0 to Windows.',
    ]),
    Release('2.4.0', 'December 2026', [
      'Daily reports is all boards now. My board: To do, In review and Approved; tap the circle on a card to mark it done, or drag it.',
      'Team board, for whoever reviews: To do, Blocked, Needs review and Approved, with each card saying whose it is. Approve or Return on the card, drag it, or Approve all.',
      'Sent for review and To review are gone; their work is on the boards. Filters stay while you switch tabs, and the top says who has reported today.',
      'Long columns show 15 cards with Show more; on a phone the columns stack, Needs review first and Approved folded.',
    ]),
    Release('2.3.0', 'December 2026', [
      'Smoother motion everywhere: dialogs, pages, cards and menus ease in, dragged cards lift, and loading shows a soft placeholder instead of a spinner.',
      'Faster: a year’s report opens in about a tenth of the time, and History, Revenue and the Overview load quicker.',
      'Overview: picking a week in the header now moves every card to it — the summary, who’s seeing clients, latest updates, Money in and the client trend.',
    ]),
    Release('2.2.0', 'December 2026', [
      'A cleaner, calmer look: neutral greys, smaller corners, compact buttons, and each page on a panel framed by the sidebar.',
      'Menus are compact, with icons and keyboard shortcuts; the open page in the sidebar is marked in grey, not gold.',
      'Daily reports: a board with three columns (To do, In review, Approved). Change status on the card, drag back from In review to take work back, and keep an edited task as a to-do.',
      'In the list, the status tag is the menu to change it.',
      'Fixes: the board’s + button, to-do rows lining up, “Everyone, N each” on Staff, and shorter due dates.',
    ]),
    Release('2.1.0', 'December 2026', [
      'Daily reports: Your day as a board on wide screens, with To do, Doing, Blocked, In review and Approved columns. Drag a card to move it, or use its ⋯ menu.',
      'Every task shows its urgency as signal bars: one for low up to red for urgent.',
      'Reports: Revenue and Applications now count Saturday and Sunday in the week, and Overview shows weekend payments.',
    ]),
    Release('2.0.4', 'December 2026', [
      'If the scheduled AI summary doesn’t arrive by 5:45 pm, Overview and the AI summary page say so, and Admin can generate it.',
    ]),
    Release('2.0.3', 'December 2026', [
      'Opening and closing the sidebar is smooth: the page moves with it, and the menu fades into the strip of icons.',
    ]),
    Release('2.0.2', 'December 2026', [
      'While the window is minimised the app stops checking for updates, and catches up as soon as it’s back.',
      'Fewer background checks, and a calmer retry when the connection drops.',
      'When the server is busy with another News job, the message says to try again in a minute.',
    ]),
    Release('2.0.1', 'December 2026', [
      'Signing in is quicker: each part of the app loads once instead of two to four times.',
      'A new notification is fetched once for the pop-up, the side panel and the list.',
    ]),
    Release('2.0.0', 'December 2026', [
      'Daily reports is rebuilt: Your day, Sent for review, To review and Team, with each task opening in a side panel.',
      'Reviewers approve in one tap or return work with a comment; returned work comes back with Send again.',
      'On wide screens a side panel shows what needs you, what is due, your week and the newest notifications.',
      'The Overview gains staff, destination, workload and news cards, and the Quick view now lives there.',
      'A News tab with an in-app reader, breaking-news highlights and a daily AI brief.',
      'The database and backups on this device are encrypted, and visited pages stay open for instant switching.',
    ]),
    Release('1.9.20', 'November 2026', [
      'Navigation, headers and tabs share a clearer look in light and dark mode.',
      'Overview metrics use the same colours as their charts and support keyboard activation.',
      'AI report figures use a simpler layout that fits tablets and large text.',
      'The applications table uses quieter row separators and more room at larger text sizes.',
    ]),
    Release('1.9.19', 'November 2026', [
      'Sync respects records cleared online after a device has joined.',
      'Overview checks for new AI reports and the reader keeps its open report if a refresh fails.',
      'Task controls, staff profiles and the week dialog adapt better to large text.',
      'Quick Search scrolls to the highlighted result when you use the arrow keys.',
    ]),
    Release('1.9.18', 'November 2026', [
      'New installs start with staff from the workspace or staff added on the device.',
      'Cloud diagnostics and archived AI reports return less private information.',
    ]),
    Release('1.9.17', 'November 2026', [
      'Settings opens a live diagnostic log with a Copy log button.',
      'Diagnostics records cloud request times, sync results, and recent server jobs for Admin.',
    ]),
    Release('1.9.16', 'November 2026', [
      'The Quick view staff activity card aligns the bars and gives names more room on small screens.',
    ]),
    Release('1.9.15', 'November 2026', [
      'Quick View and Detailed report share the earlier report toolbar layout.',
      'Open reports stay in place while you read. Use Refresh reports to check for new reports.',
    ]),
    Release('1.9.14', 'November 2026', [
      'AI Summary keeps the report controls in place when you switch dates or views.',
      'Generating a report keeps your selected archive date open.',
    ]),
    Release('1.9.13', 'November 2026', [
      'AI reports have a section index, a pipeline chart and a shorter daily report.',
      'Settings includes a diagnostic log for recent device events and errors.',
    ]),
    Release('1.9.12', 'November 2026', [
      'Improves saved sign-in protection, access checks, and local backup storage.',
    ]),
    Release('1.9.11', 'November 2026', [
      'Overview and Applications show activity from the full day, even after many uploads.',
      'History, Staff and the report summary are easier to read with larger text.',
      'Pages use the same names and icons in search and navigation.',
    ]),
    Release('1.9.10', 'November 2026', [
      'Detailed reports list every status change recorded for the Nairobi report day, with the client and the editor when Airtable provides one.',
      'AI summary access loads after the saved account session is restored.',
    ]),
    Release('1.9.9', 'November 2026', [
      'AI reports use the S&A Hub Quick View and Detailed Daily Report templates, with verified figures, application assignees and a Nairobi snapshot time.',
    ]),
    Release('1.9.8', 'November 2026', [
      'Fixes overflowing controls, clipped application statuses and crowded '
          'tracker, staff and revenue rows on small screens with larger text.',
      'Daily reports tabs wrap on phones so all sections stay reachable.',
      'Report dates, action labels and navigation icons are easier to scan.',
    ]),
    Release('1.9.7', 'November 2026', [
      'AI settings confirm when the server has a saved Gemini key and offer a separate replacement action.',
      'Overview cards, Settings navigation and the AI report layout adapt more consistently to smaller screens.',
    ]),
    Release('1.9.6', 'November 2026', [
      'Overview adds four weeks of client trends, seven days of revenue '
          'after refunds, and today’s application updates.',
    ]),
    Release('1.9.5', 'November 2026', [
      'Detailed reports show individual staff activity for the report day, '
          'including client counts, work items and submitted outputs.',
    ]),
    Release('1.9.4', 'November 2026', [
      'AI reports focus on business activity and summarize application updates for the report day.',
      'Page assignments apply to navigation and shortcuts, and refund amounts keep the correct cents.',
    ]),
    Release('1.9.3', 'November 2026', [
      'AI reports have Summary and Detailed report views in one readable panel, '
          'with key figures, findings and follow-up actions.',
      'Report money values match the Revenue page’s currency and units.',
      'AI reports use a verified available Gemini model and retry temporary service failures.',
      'Failed reports explain whether Gemini is busy, a request timed out, or API access needs attention.',
    ]),
    Release('1.9.2', 'November 2026', [
      'Admin can generate a fresh AI report at any time from Overview or AI summary, '
          'including before 5 pm or with the daily schedule off.',
      'Reports show progress and update automatically. Failed refreshes keep the '
          'last successful report available.',
    ]),
    Release('1.9.1', 'November 2026', [
      'Overview restores the client graphs, daily numbers and week comparisons, '
          'alongside revenue, applications and the AI summary.',
      'One staff count card and one to-do card showing your open items and shared team list. '
          'Extra page summaries have been removed.',
    ]),
    Release('1.9.0', 'November 2026', [
      'Overview now shows a concise snapshot and link for each available page.',
      'Company-wide Gemini summaries: an Overview card, a dedicated history and details page, '
          'and Admin controls for the API key and assigned viewers in Settings > Team.',
      'Summaries run after 5 pm Nairobi time, even when the app is closed. '
          'Admin must add a key and enable the schedule first.',
    ]),
    Release('1.8.5', 'November 2026', [
      'Clearing reported problems handles connection or database errors '
          'without losing the displayed reports. Repeated clicks are disabled '
          'while clearing.',
    ]),
    Release('1.8.4', 'November 2026', [
      'Cleaner page headers, aligned card actions and less toolbar clutter.',
      'Improved phone and tablet layouts for Staff, To-do, Daily reports, '
          'Applications and Settings, including larger text and landscape screens.',
      'Choose and reorder up to four bottom-bar pages in Settings › You. '
          'Other pages stay in More; your choices are saved on this device.',
    ]),
    Release('1.8.3', 'November 2026', [
      'Passwords need at least 8 characters, and are stored with stronger '
          'protection (older ones are upgraded the next time you sign in).',
      'Too many wrong admin or profile passwords, or recovery codes, lock '
          'that sign-in for 15 minutes; kept sign-ins end after 90 days.',
      'Sync: one change the online database refuses no longer holds up the '
          'rest. It is set aside in Settings to save, retry or discard.',
      'An account given no pages now really gets none.',
      'Imports: a short CSV row keeps the values it doesn\'t include, two-'
          'digit years are read, and a failed Excel import changes nothing '
          '(with warnings for repeated rows and fractions).',
      'Fixes: the week number around New Year, refund totals in Scan '
          'photo, averages that counted numbers typed ahead, "Offers this '
          'month", and the dashboard\'s week list now opens the week.',
      'Undo, backups and assigning a task to several people are safer when '
          'something goes wrong part-way.',
    ]),
    Release('1.8.2', 'November 2026', [
      'Safer sign-in: a temporary password only lets you set a new one, and '
          'each account only reads and changes the pages it may open.',
      'Sync: offline changes from two devices no longer overwrite newer '
          'ones online, and the same week or day made on two devices is '
          'joined instead of doubled.',
      'Download fresh copy and the first join keep your unsent changes as '
          'a copy you can save (Settings › Backup), instead of losing them.',
      'Daily reports: a task the server refuses stays on your device with '
          'the reason, to fix or discard; a task is never saved twice after '
          'a dropped connection; exports include every matching task.',
      'Approved tasks that are changed go back for review.',
      'Applications upload: a damaged or cut-off file is refused, and you '
          'are asked before many applications are removed.',
      'Backups hold everyone\'s to-do lists, and backup files on this '
          'device no longer keep saved sign-ins.',
      'Team to-dos stay with their team if you move departments; a damaged '
          'to-do no longer stops the list loading.',
      'Excel import: numbers for a day marked off clear the off mark.',
      'Android: saving files works on newer phones, and sharing very large '
          'photos no longer freezes the app.',
    ]),
    Release('1.8.1', 'November 2026', [
      'To-do: what you don\'t finish moves to the next day, under '
          '"Yesterday’s unfinished" at the top, until you bring it to today '
          'or move it to later.',
      'To-do: click the box and the choices show straight away (day, '
          'deadline, repeat, star, notes), so you set them before adding. '
          'More… opens the whole form for a new to-do.',
    ]),
    Release('1.8.0', 'November 2026', [
      'To-do: anything not finished yesterday waits at the top, ready to '
          'bring to today or move to later. Overdue items come first.',
      'To-do: plan items for today, a day, or later, give them a deadline '
          'with a time, star the important ones and drag to reorder.',
      'To-do: type naturally: "Call the embassy tomorrow 3pm !" sets the '
          'day, the deadline and a star for you.',
      'To-do: notes, small steps, counts and a linked client on each item; '
          'repeating items (every day, weekdays, weekly, monthly).',
      'To-do: add one from any page with the new button at the top or the '
          'T key, or from a client’s card ("Add to my to-do").',
      'To-do: select many to tick, move, send or delete together; swipe '
          'right to tick and left to delete on phones; keyboard keys too.',
      'To-do: see where sent items are (awaiting review, approved, '
          'returned) and open the task; items finished in Daily reports '
          'tick themselves.',
      'To-do: a reminder at the end of the day to send what you finished '
          '(choose the time in To-do settings), a progress bar, and a '
          'History of what you got done.',
      'To-do: give an item to a colleague, and share a team list with '
          'your department.',
    ]),
    Release('1.7.0', 'November 2026', [
      'New To-do page for everyone: a personal list for your day. It is '
          'saved with your account, so it is the same on all your devices, '
          'and it still works offline. Send items to Daily reports when you '
          'want them there: done ones go for review, the rest go on your '
          'list.',
      'Daily reports: a task is either Done or To do, picked with two '
          'buttons instead of a drop-down.',
      'Search in Daily reports is a button until you need it (or press /).',
      'Resubmitting returned work: what you sent before is filled in, and '
          'you can change any of it (the title too, for your own tasks).',
      'Returned work no longer counts as submitted in Team figures until '
          'it is resubmitted.',
      'Review updates by itself when your team submits work; no need to '
          'switch tabs.',
      'Tidier task cards and phone layouts, with less repeated text.',
    ]),
    Release('1.6.0', 'November 2026', [
      'Daily reports: My tasks opens with Today’s list. Type each thing '
          'you did or plan to do and press Enter; it waits on the list '
          'until you submit, so you can add several and check them first.',
      'Each item’s status is a drop-down (Done today, Doing now or To do), '
          'with its urgency and due day beside it. Done items go for review '
          'with their counts; the rest go on your list. One button saves '
          'them all, with Undo.',
      'Today’s list is kept on this device until you submit it, even if '
          'you close the app.',
      'Add with details has a Status drop-down instead of three buttons.',
      'A "Submitted today" section shows what you have sent today and how '
          'many are approved.',
    ]),
    Release('1.5.0', 'November 2026', [
      'Daily reports, quicker: tick a task to submit it. The submit window '
          'only opens when your department records counts, or with '
          '"Submit with details".',
      'The quick line understands what you type: "Lodged visas 3 done" '
          'submits finished work with its count; "Call embassy tomorrow '
          'urgent" sets the due day and urgency. It shows what it '
          'understood before you press Enter.',
      'Paste a list into the quick line: each line becomes a task.',
      'No internet? What you add or submit is kept on this device, marked '
          '"Waiting to send", and sent when you are back online, for the '
          'day you did it.',
      'Add activity is shorter: urgency, due date, notes and the reference '
          'are under "More details". It remembers whether you last chose '
          'Done today or To do, and the urgency.',
      'No more "Are you sure?": deleting, closing without saving, changing '
          'the status and submitting all offer Undo instead.',
      'Wrap up my day: tick everything you finished and submit it '
          'together.',
      'The reference box suggests student names from Applications.',
      'Tapping a notification opens its task at once; the 4 pm reminder '
          'opens the quick line, ready to type.',
      'Keys: N for the quick line, / to search, Enter adds, Ctrl+Enter adds '
          'it as done, Esc leaves the box, the arrow keys move between tasks '
          'and Space ticks one.',
      'The separate Start button is gone: use the status label.',
    ]),
    Release('1.4.0', 'November 2026', [
      'Daily reports rebuilt around tasks. Tabs: My tasks, My submissions, '
          'Review (for whoever reviews work) and Team.',
      'My tasks: a to-do list. Add what you are going to do or are doing, '
          'set Doing or Blocked in one tap, and Submit each task when it is '
          'done. Managers see the status.',
      'Add activity: choose Done today, Doing now or To do; set urgency, a '
          'due date in one tap, counts with − and + buttons, and use '
          '"Save & add another" for several in a row.',
      'Directors, managers and department heads assign tasks to anyone, to '
          'several people at once, with a colour for urgency: grey Low, blue '
          'Normal, orange High, red Urgent.',
      'Review: approve submitted work, or return it with a comment. The '
          'person sees why, fixes it and resubmits; the timeline keeps every '
          'step and comment.',
      'Every task has a number (#123), and the day and time it was '
          'submitted is filled in automatically.',
      'Search tasks by words, a person, a department or #number, from the '
          'box at the top. On phones and tablets search is in the top bar.',
      'Notifications (the bell): new tasks, returned or approved work, '
          'comments, blocked tasks, things due today or overdue, and a 4 pm '
          'reminder if you have not submitted anything.',
      'Daily reports opens straight away: what you saw last is kept on '
          'this device and updated in the background.',
      'Older versions of the app can no longer use Daily reports. Install '
          'this version on every computer and phone.',
    ]),
    Release('1.3.2', 'November 2026', [
      'Applications: "Needs attention" is now "No change in 14+ days". Any '
          'change in Airtable counts as work (status, notes, follow-up, '
          'assignee), and dates anywhere in the notes count too. Each one '
          'says what was last done and when.',
      'Reports › Quick view: every card can be moved (press and hold).',
      'Reports on a phone: the tabs no longer jump when switching.',
    ]),
    Release('1.3.1', 'November 2026', [
      'Moving cards: press and hold, then drag. A click just opens the card, '
          'and a lifted card has a white outline.',
      'Revenue charts are green, like money.',
      'Two smaller text sizes (Settings › Text size).',
      'Faster page changes, sidebar and light/dark switching.',
      'Pages arrive more smoothly: figures count up and cards come in one '
          'after another.',
      'Fixed a crash in the weekly tracker when leaving a cell.',
      'Settings › About: copy a reported problem, or all of them, to paste '
          'into a message.',
    ]),
    Release('1.3.0', 'November 2026', [
      'Search everything from any page (Ctrl K or /): clients, staff, weeks '
          'and payments. Commas, full stops and apostrophes don’t matter, '
          'and a client opens straight to their card.',
      'Settings is for everyone, grouped into You, Workspace, Team, Data and '
          'About, and your choices follow you to every device.',
      'Admins choose which pages each account can open, and see which staff '
          'record an account is linked to.',
      'Overview: tap any figure to open its page; the Client mix card is '
          'back; cards can be dragged anywhere.',
      'Weekly tracker: a warning before changing a past week; Change history '
          'covers every week.',
      'Daily reports open in one step and are tidier; today’s reports also '
          'show on Overview and Reports.',
      'Revenue: paste a payment screenshot or message with Ctrl V.',
      'Backups now also save what lives only online (accounts without '
          'their passwords, departments, daily reports). Restoring puts '
          'back any departments and daily reports that are missing.',
      'Smoother page changes, sharper layouts on 1080p screens and phones. '
          'TV mode has been removed.',
    ]),
    Release('1.2.2', 'November 2026', [
      'Phones and tablets: no more text cut short (Airtable sync time, '
          'names, notes, card captions, search hints).',
      'All applications: each group of applications is a whole card again.',
      'Reports › Details: switching Day, Week, Month and Year no longer '
          'moves the buttons beside them.',
      'Reports › Month: the Staff by day table fits (it was a little too '
          'narrow on every screen).',
    ]),
    Release('1.2.1', 'November 2026', [
      'Tidier phone and tablet layouts: the weekly tracker is one clear '
          'table, cards are more compact, filters sit two to a row, and '
          'tables fit without words breaking.',
      'Applications is in the phone bottom bar; Daily reports moved under '
          'More.',
      'Drag the summary cards into any order (press and hold on a phone or '
          'tablet). Reset in Settings › Appearance.',
    ]),
    Release('1.2.0', 'November 2026', [
      'A new look: the Clarity design, in the Studies and Awards colours, '
          'with light and dark modes.',
      'Applications come straight from Airtable, with Sync now.',
      'Offer letter reminders after 7 days, and sorting and filtering in '
          'All applications.',
      'The sidebar can close to a strip of icons.',
      'See where you’re signed in and sign out of other devices '
          '(Settings › Your sessions).',
      'An activity log of who changed what (admins).',
      'Undo after deleting a payment, a week or a staff member.',
      'Text size setting, keyboard shortcuts (press ? to see them), and '
          'printable PDFs of a week, a report and a student.',
      'Clearer empty pages that say what to do next.',
      'Unexpected errors are reported automatically, so they can be fixed '
          'sooner.',
      'Pages remember their last tab and sort.',
      'Show zeros no longer starts a sync.',
    ]),
    Release('1.1.0', 'November 2026', [
      'Personal accounts with Remember me.',
      'Daily reports, assigned tasks, comments and My week.',
      'Signed Windows installer and Android app.',
    ]),
  ];
}

class Release {
  const Release(this.version, this.date, this.items);
  final String version;
  final String date;
  final List<String> items;
}
